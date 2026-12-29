/// Dual machine identity (`installId` + `hardwareProfileHash`), cross-app hardware-vs-app
/// fault attribution, local privacy-gated report catalog cache, and multi-forge account
/// resync / cross-reinstall association for DUI slow-load telemetry.
///
/// Pure leaf core module (zero `dui.*` widget or `dew` imports).
module dui.load_catalog;

import dui.load_flight_recorder : currentUnixMs, redactSensitiveText;
import dui.load_metrics;
import std.conv : to;
import std.exception : collectException;
import std.file : exists, mkdirRecurse, readText, remove, rename, write;
import std.json : JSONType, JSONValue, parseJSON;
import std.parallelism : totalCPUs;
import std.path : buildPath, dirName;
import std.process : Config, environment, execute;
import std.random : uniform;
import std.string : indexOf, splitLines, startsWith, strip;

version (Windows)
{
    import core.sys.windows.windows : BOOL, DWORD, DWORDLONG;
    private struct MEMORYSTATUSEX_
    {
        DWORD dwLength;
        DWORD dwMemoryLoad;
        DWORDLONG ullTotalPhys;
        DWORDLONG ullAvailPhys;
        DWORDLONG ullTotalPageFile;
        DWORDLONG ullAvailPageFile;
        DWORDLONG ullTotalVirtual;
        DWORDLONG ullAvailVirtual;
        DWORDLONG ullAvailExtendedVirtual;
    }
    private extern (Windows) nothrow @nogc BOOL GlobalMemoryStatusEx(MEMORYSTATUSEX_* lpBuffer);
}

// ---------------------------------------------------------------------------
// Dual machine identity (`installId` + `hardwareProfileHash`)
// ---------------------------------------------------------------------------

/// Non-identifying hardware profile summary (zero raw serial numbers or MAC addresses).
struct HardwareProfile
{
    string osName;
    string arch;
    uint logicalCpus;
    uint ramGb;
    string cpuModel;
    string gpuModel;
    string gpuDriver;
    string storageModel;
    string profileHash;
}

/// Dual machine identity: `installId` persists across hardware swaps while
/// `hardwareProfileHash` tracks hardware/driver shifts for fault attribution.
struct MachineIdentity
{
    string installId;
    HardwareProfile currentHardware;
    HardwareProfile previousHardware;
    ulong hardwareChangedAtUnix;
    string[] changedFields;
}

/// Compute a deterministic hash over normalized hardware spec fields (zero serial numbers).
string computeHardwareProfileHash(const ref HardwareProfile hw) @safe pure nothrow
{
    const canonical = hw.osName ~ "|" ~ hw.arch ~ "|" ~ toStringU(hw.logicalCpus)
        ~ "|" ~ toStringU(hw.ramGb) ~ "|" ~ hw.cpuModel ~ "|" ~ hw.gpuModel
        ~ "|" ~ hw.gpuDriver ~ "|" ~ hw.storageModel;
    return fnv1a64Hex(canonical);
}

private string toStringU(uint v) @safe pure nothrow
{
    if (v == 0) return "0";
    char[16] buf;
    int pos = 16;
    uint x = v;
    while (x > 0) { pos--; buf[pos] = cast(char)('0' + (x % 10)); x /= 10; }
    return buf[pos .. 16].idup;
}

/// Diff two hardware profiles and return human-readable changed field keys.
string[] diffHardwareProfiles(const ref HardwareProfile prev, const ref HardwareProfile cur) @safe pure nothrow
{
    string[] diffs;
    if (prev.osName != cur.osName) diffs ~= "os_name";
    if (prev.arch != cur.arch) diffs ~= "arch";
    if (prev.logicalCpus != cur.logicalCpus) diffs ~= "logical_cpus";
    if (prev.ramGb != cur.ramGb) diffs ~= "ram_gb";
    if (prev.cpuModel != cur.cpuModel) diffs ~= "cpu_model";
    if (prev.gpuModel != cur.gpuModel) diffs ~= "gpu_model";
    if (prev.gpuDriver != cur.gpuDriver) diffs ~= "gpu_driver";
    if (prev.storageModel != cur.storageModel) diffs ~= "storage_model";
    return diffs;
}

/// Generate a random UUIDv4-formatted install identifier (user-rotatable for privacy).
string generateRandomInstallId() @trusted nothrow
{
    static immutable char[16] hex = "0123456789abcdef";
    try
    {
        ubyte[16] b;
        foreach (i; 0 .. 16)
            b[i] = cast(ubyte) uniform(0, 256);
        b[6] = cast(ubyte)((b[6] & 0x0F) | 0x40); // version 4
        b[8] = cast(ubyte)((b[8] & 0x3F) | 0x80); // RFC 4122 variant
        char[36] o;
        size_t p = 0;
        foreach (i; 0 .. 16)
        {
            if (i == 4 || i == 6 || i == 8 || i == 10)
                o[p++] = '-';
            o[p++] = hex[b[i] >> 4];
            o[p++] = hex[b[i] & 0x0F];
        }
        return o.idup;
    }
    catch (Exception)
    {
        return "inst-00000000-0000-4000-8000-000000000000";
    }
}

/// Fast, non-blocking local hardware profile probe (zero slow WMI/PowerShell subprocesses).
HardwareProfile probeLocalHardwareProfile() @trusted nothrow
{
    HardwareProfile hw;
    version (Windows)
        hw.osName = "windows";
    else version (OSX)
        hw.osName = "macos";
    else version (linux)
        hw.osName = "linux";
    else version (FreeBSD)
        hw.osName = "freebsd";
    else
        hw.osName = "unknown";

    version (X86_64)
        hw.arch = "x64";
    else version (AArch64)
        hw.arch = "arm64";
    else version (X86)
        hw.arch = "x86";
    else
        hw.arch = "unknown";

    try
        hw.logicalCpus = totalCPUs;
    catch (Exception)
    {
    }

    version (Windows)
    {
        try
        {
            MEMORYSTATUSEX_ ms;
            ms.dwLength = MEMORYSTATUSEX_.sizeof;
            if (GlobalMemoryStatusEx(&ms))
                hw.ramGb = cast(uint)((ms.ullTotalPhys + (512UL * 1024 * 1024)) / (1024UL * 1024 * 1024));
        }
        catch (Exception)
        {
        }
        try
            hw.cpuModel = environment.get("PROCESSOR_IDENTIFIER", "").strip;
        catch (Exception)
        {
        }
    }
    hw.profileHash = computeHardwareProfileHash(hw);
    return hw;
}

/// Default path for persisted dual machine identity. Honors `$DUI_MACHINE_IDENTITY_PATH`.
string defaultMachineIdentityPath() @trusted nothrow
{
    try
    {
        auto ov = environment.get("DUI_MACHINE_IDENTITY_PATH", "").strip;
        if (ov.length)
            return ov;
        version (Windows)
        {
            auto base = environment.get("LOCALAPPDATA", "");
            if (!base.length) base = environment.get("USERPROFILE", ".");
            return buildPath(base, "DevCentr", "dui", "machine-identity.kdl");
        }
        else
        {
            auto xdg = environment.get("XDG_DATA_HOME", "");
            if (!xdg.length) xdg = buildPath(environment.get("HOME", "."), ".local", "share");
            return buildPath(xdg, "devcentr", "dui", "machine-identity.kdl");
        }
    }
    catch (Exception)
    {
        return "";
    }
}

private string escKdl(string s) @safe pure nothrow
{
    char[] o;
    o.reserve(s.length + 4);
    foreach (char c; s)
    {
        if (c == '\\') { o ~= '\\'; o ~= '\\'; }
        else if (c == '"') { o ~= '\\'; o ~= '"'; }
        else if (c == '\n') { o ~= '\\'; o ~= 'n'; }
        else if (c == '\r') { o ~= '\\'; o ~= 'r'; }
        else if (c == '\t') { o ~= '\\'; o ~= 't'; }
        else o ~= c;
    }
    return o.idup;
}

private string unescKdl(string raw) @safe pure nothrow
{
    auto s = raw.strip;
    if (s.length >= 2 && s[0] == '"' && s[$ - 1] == '"')
        s = s[1 .. $ - 1];
    char[] o;
    o.reserve(s.length);
    for (size_t i = 0; i < s.length; i++)
    {
        if (s[i] == '\\' && i + 1 < s.length)
        {
            i++;
            switch (s[i])
            {
            case 'n': o ~= '\n'; break;
            case 'r': o ~= '\r'; break;
            case 't': o ~= '\t'; break;
            case '"': o ~= '"'; break;
            case '\\': o ~= '\\'; break;
            default: o ~= s[i]; break;
            }
        }
        else
            o ~= s[i];
    }
    return o.idup;
}

private uint parseU32(string s) @safe pure nothrow
{
    auto t = s.strip;
    ulong v = 0;
    foreach (char c; t)
    {
        if (c < '0' || c > '9') return 0;
        v = v * 10 + (c - '0');
        if (v > uint.max) return uint.max;
    }
    return cast(uint) v;
}

private ulong parseU64(string s) @safe pure nothrow
{
    auto t = s.strip;
    ulong v = 0;
    foreach (char c; t)
    {
        if (c < '0' || c > '9') return 0;
        v = v * 10 + (c - '0');
    }
    return v;
}

private string[] splitCsvQuoted(string s) @safe pure nothrow
{
    string[] res;
    auto t = s.strip;
    if (!t.length) return res;
    bool inQ, esc;
    size_t start = 0;
    for (size_t i = 0; i < t.length; i++)
    {
        const char c = t[i];
        if (esc) { esc = false; continue; }
        if (c == '\\' && inQ) { esc = true; continue; }
        if (c == '"') { inQ = !inQ; continue; }
        if (!inQ && c == ',')
        {
            auto part = unescKdl(t[start .. i]);
            if (part.length) res ~= part;
            start = i + 1;
        }
    }
    if (start < t.length)
    {
        auto part = unescKdl(t[start .. $]);
        if (part.length) res ~= part;
    }
    return res;
}

private string formatHwBlock(string blockName, const ref HardwareProfile hw) @safe pure nothrow
{
    string o = blockName ~ " {\n";
    o ~= "    os-name \"" ~ escKdl(hw.osName) ~ "\"\n";
    o ~= "    arch \"" ~ escKdl(hw.arch) ~ "\"\n";
    o ~= "    logical-cpus " ~ toStringU(hw.logicalCpus) ~ "\n";
    o ~= "    ram-gb " ~ toStringU(hw.ramGb) ~ "\n";
    if (hw.cpuModel.length) o ~= "    cpu-model \"" ~ escKdl(hw.cpuModel) ~ "\"\n";
    if (hw.gpuModel.length) o ~= "    gpu-model \"" ~ escKdl(hw.gpuModel) ~ "\"\n";
    if (hw.gpuDriver.length) o ~= "    gpu-driver \"" ~ escKdl(hw.gpuDriver) ~ "\"\n";
    if (hw.storageModel.length) o ~= "    storage-model \"" ~ escKdl(hw.storageModel) ~ "\"\n";
    o ~= "    profile-hash \"" ~ escKdl(hw.profileHash) ~ "\"\n";
    o ~= "}\n";
    return o;
}

/// Format a `MachineIdentity` as clean KDL.
string formatMachineIdentityKdl(const ref MachineIdentity id) @safe pure nothrow
{
    string o = "// DUI dual machine identity (install-id persists across hardware changes)\n";
    o ~= "install-id \"" ~ escKdl(id.installId) ~ "\"\n";
    o ~= "hardware-changed-at-unix " ~ (id.hardwareChangedAtUnix == 0 ? "0" : to!string(id.hardwareChangedAtUnix)) ~ "\n";
    if (id.changedFields.length)
    {
        o ~= "changed-fields ";
        foreach (i, f; id.changedFields)
        {
            if (i > 0) o ~= ",";
            o ~= "\"" ~ escKdl(f) ~ "\"";
        }
        o ~= "\n";
    }
    o ~= formatHwBlock("current-hardware", id.currentHardware);
    if (id.previousHardware.profileHash.length)
        o ~= formatHwBlock("previous-hardware", id.previousHardware);
    return o;
}

/// Parse a `MachineIdentity` from KDL text.
void parseMachineIdentityKdl(string text, ref MachineIdentity id) @safe pure nothrow
{
    enum Sec : ubyte { root, curHw, prevHw }
    Sec sec = Sec.root;
    foreach (rawLine; text.splitLines)
    {
        auto line = rawLine.strip;
        if (!line.length || line.startsWith("//")) continue;
        if (line == "}") { sec = Sec.root; continue; }
        if (line.startsWith("current-hardware {")) { sec = Sec.curHw; continue; }
        if (line.startsWith("previous-hardware {")) { sec = Sec.prevHw; continue; }
        const sp = line.indexOf(' ');
        if (sp <= 0) continue;
        const key = line[0 .. sp].strip;
        const val = line[sp + 1 .. $].strip;
        if (sec == Sec.root)
        {
            if (key == "install-id") id.installId = unescKdl(val);
            else if (key == "hardware-changed-at-unix") id.hardwareChangedAtUnix = parseU64(val);
            else if (key == "changed-fields") id.changedFields = splitCsvQuoted(val);
        }
        else
        {
            HardwareProfile* hw = (sec == Sec.curHw) ? &id.currentHardware : &id.previousHardware;
            if (key == "os-name") hw.osName = unescKdl(val);
            else if (key == "arch") hw.arch = unescKdl(val);
            else if (key == "logical-cpus") hw.logicalCpus = parseU32(val);
            else if (key == "ram-gb") hw.ramGb = parseU32(val);
            else if (key == "cpu-model") hw.cpuModel = unescKdl(val);
            else if (key == "gpu-model") hw.gpuModel = unescKdl(val);
            else if (key == "gpu-driver") hw.gpuDriver = unescKdl(val);
            else if (key == "storage-model") hw.storageModel = unescKdl(val);
            else if (key == "profile-hash") hw.profileHash = unescKdl(val);
        }
    }
}

private bool shouldSkipDiskPersist(bool explicitPath) @trusted nothrow
{
    if (explicitPath)
        return false;
    try
    {
        const ci = environment.get("CI", "").strip;
        const noTel = environment.get("DUI_NO_TELEMETRY", "").strip;
        return ci == "1" || ci == "true" || noTel == "1" || noTel == "true";
    }
    catch (Exception)
    {
        return false;
    }
}

/// Load or create dual machine identity and detect any hardware/driver changes automatically.
MachineIdentity loadOrCreateMachineIdentity(string path = "",
    const(HardwareProfile)* overrideProbe = null, ulong nowUnixOverride = 0) @trusted nothrow
{
    const bool explicitPath = path.length > 0;
    const p = explicitPath ? path : defaultMachineIdentityPath();
    MachineIdentity id;
    bool loaded = false;

    if (p.length && exists(p))
    {
        try
        {
            parseMachineIdentityKdl(readText(p), id);
            loaded = id.installId.length > 0;
        }
        catch (Exception)
        {
        }
    }

    HardwareProfile probed = overrideProbe !is null ? *overrideProbe : probeLocalHardwareProfile();
    if (!probed.profileHash.length)
        probed.profileHash = computeHardwareProfileHash(probed);

    bool dirty = false;
    if (!loaded)
    {
        id.installId = generateRandomInstallId();
        id.currentHardware = probed;
        dirty = true;
    }
    else if (id.currentHardware.profileHash.length && id.currentHardware.profileHash != probed.profileHash)
    {
        id.previousHardware = id.currentHardware;
        id.changedFields = diffHardwareProfiles(id.previousHardware, probed);
        id.currentHardware = probed;
        id.hardwareChangedAtUnix = nowUnixOverride > 0 ? nowUnixOverride : (currentUnixMs() / 1000);
        dirty = true;
    }
    else if (!id.currentHardware.profileHash.length)
    {
        id.currentHardware = probed;
        dirty = true;
    }

    if (dirty && p.length && !shouldSkipDiskPersist(explicitPath))
    {
        try
        {
            const dir = dirName(p);
            if (dir.length && !exists(dir)) mkdirRecurse(dir);
            const tmp = p ~ ".tmp";
            write(tmp, formatMachineIdentityKdl(id));
            rename(tmp, p);
        }
        catch (Exception)
        {
        }
    }
    return id;
}

/// Rotate the local `installId` for user privacy while keeping hardware profile tracking intact.
string rotateMachineInstallId(ref MachineIdentity id, string path = "") @trusted nothrow
{
    id.installId = generateRandomInstallId();
    const bool explicitPath = path.length > 0;
    const p = explicitPath ? path : defaultMachineIdentityPath();
    if (p.length && !shouldSkipDiskPersist(explicitPath))
    {
        try
        {
            const dir = dirName(p);
            if (dir.length && !exists(dir)) mkdirRecurse(dir);
            const tmp = p ~ ".tmp";
            write(tmp, formatMachineIdentityKdl(id));
            rename(tmp, p);
        }
        catch (Exception)
        {
        }
    }
    return id.installId;
}

// ---------------------------------------------------------------------------
// Cross-app hardware vs. app fault attribution
// ---------------------------------------------------------------------------

/// High-level root-cause attribution across apps and system health signals.
enum FaultAttribution : ubyte
{
    appSpecific,
    likelyHardwareOrDriver,
    systemUnderPressure,
    inconclusive,
}

string faultAttributionName(FaultAttribution a) @safe pure nothrow
{
    final switch (a)
    {
    case FaultAttribution.appSpecific:            return "app-specific";
    case FaultAttribution.likelyHardwareOrDriver: return "likely-hardware-or-driver";
    case FaultAttribution.systemUnderPressure:  return "system-under-pressure";
    case FaultAttribution.inconclusive:           return "inconclusive";
    }
}

FaultAttribution parseFaultAttribution(string s) @safe pure nothrow
{
    switch (s.strip)
    {
    case "likely-hardware-or-driver":
    case "likelyHardwareOrDriver": return FaultAttribution.likelyHardwareOrDriver;
    case "system-under-pressure":
    case "systemUnderPressure":    return FaultAttribution.systemUnderPressure;
    case "inconclusive":           return FaultAttribution.inconclusive;
    default:                       return FaultAttribution.appSpecific;
    }
}

// ---------------------------------------------------------------------------
// Local Report Catalog Cache
// ---------------------------------------------------------------------------

/// One locally cached slow-load/hang/crash report with privacy-gated screenshot state.
struct CachedReportEntry
{
    string reportId;
    string appName;
    string zoneId;
    string title;
    string subtreeHash;
    AnomalyKind anomalyKind = AnomalyKind.none;
    uint totalMs;
    uint baselineMedianMs;
    uint baselineP95Ms;
    ulong timestampUnix;
    string installId;
    string hardwareProfileHash;
    string[] hardwareChangedFields;
    FaultAttribution attribution = FaultAttribution.appSpecific;
    string submissionStatus = "local-only"; /// "local-only" | "submitted" | "augmented" | "failed"
    string forgeProvider = "none";
    string repoUrl;
    string publishedIssueUrl;
    string publishedIssueNumber;
    string augmentToken;
    string linkedAccountHandle;
    string bundlePath;
    /// Local quarantined post-load screenshot PNG path. NEVER uploaded unless `screenshotState == approved`.
    string screenshotPath;
    ScreenshotApprovalState screenshotState = ScreenshotApprovalState.none;
    string[] userNotes;
    string summary;
}

/// Connected VCS forge account used for cross-reinstall report association/resync.
struct ForgeAccountLink
{
    string provider;   /// "github" | "gitlab" | "bitbucket" | "codeberg" | "sourcehut" | ...
    string host;
    string handle;
    string authSource; /// "gh-cli" | "glab-cli" | "manual" | "none"
    bool connected;
}

/// Attribute whether an incident looks like an app regression, ambient OS pressure,
/// or a cross-app hardware/driver shift.
FaultAttribution attributeIncidentFault(
    const ref SlowLoadIncident inc,
    const ref MachineIdentity identity,
    const(CachedReportEntry)[] recentReports,
    bool ambientSystemStress = false) @safe pure nothrow
{
    if (ambientSystemStress)
        return FaultAttribution.systemUnderPressure;

    if (identity.changedFields.length > 0 && inc.timestampUnix >= identity.hardwareChangedAtUnix)
    {
        string[] distinctApps;
        if (inc.appName.length)
            distinctApps ~= inc.appName;
        foreach (ref r; recentReports)
        {
            if (r.hardwareProfileHash == identity.currentHardware.profileHash
                && r.timestampUnix >= identity.hardwareChangedAtUnix
                && r.appName.length)
            {
                bool found = false;
                foreach (a; distinctApps)
                    if (a == r.appName) { found = true; break; }
                if (!found)
                    distinctApps ~= r.appName;
            }
        }
        if (distinctApps.length >= 2)
            return FaultAttribution.likelyHardwareOrDriver;
    }

    return FaultAttribution.appSpecific;
}

/// Persistent local catalog of all reports emitted on this machine across all DUI apps.
struct ReportCatalog
{
    string schemaVersion = "1";
    ForgeAccountLink[] accounts;
    CachedReportEntry[] entries;

    ptrdiff_t findIndex(string reportId) const @safe @nogc pure nothrow
    {
        foreach (i, ref e; entries)
            if (e.reportId == reportId)
                return cast(ptrdiff_t) i;
        return -1;
    }

    void upsert(CachedReportEntry entry) @safe pure nothrow
    {
        const idx = findIndex(entry.reportId);
        if (idx >= 0)
            entries[idx] = entry;
        else
            entries ~= entry;
    }

    bool approveScreenshot(string reportId) @safe pure nothrow
    {
        const idx = findIndex(reportId);
        if (idx < 0 || !entries[idx].screenshotPath.length)
            return false;
        entries[idx].screenshotState = ScreenshotApprovalState.approved;
        return true;
    }

    bool rejectScreenshot(string reportId, bool deleteFile = true) @trusted nothrow
    {
        const idx = findIndex(reportId);
        if (idx < 0)
            return false;
        const oldPath = entries[idx].screenshotPath;
        entries[idx].screenshotState = ScreenshotApprovalState.rejected;
        entries[idx].screenshotPath = "";
        if (deleteFile && oldPath.length && exists(oldPath))
            collectException(remove(oldPath));
        return true;
    }

    bool appendUserNote(string reportId, string note) @safe pure nothrow
    {
        const clean = redactSensitiveText(note.strip);
        if (!clean.length)
            return false;
        const idx = findIndex(reportId);
        if (idx < 0)
            return false;
        entries[idx].userNotes ~= clean;
        if (entries[idx].submissionStatus == "submitted")
            entries[idx].submissionStatus = "augmented";
        return true;
    }

    bool recordPublishedIssue(string reportId, string issueUrl, string issueNumber,
        string augmentToken = "") @safe pure nothrow
    {
        const idx = findIndex(reportId);
        if (idx < 0)
            return false;
        entries[idx].publishedIssueUrl = issueUrl;
        entries[idx].publishedIssueNumber = issueNumber;
        if (augmentToken.length)
            entries[idx].augmentToken = augmentToken;
        entries[idx].submissionStatus = "submitted";
        return true;
    }

    bool associateAccount(string reportId, string provider, string handle) @safe pure nothrow
    {
        const idx = findIndex(reportId);
        if (idx < 0)
            return false;
        if (provider.length)
            entries[idx].forgeProvider = provider;
        entries[idx].linkedAccountHandle = handle;
        return true;
    }

    uint pendingScreenshotCount() const @safe @nogc pure nothrow
    {
        uint n = 0;
        foreach (ref e; entries)
            if (e.screenshotState == ScreenshotApprovalState.pendingApproval)
                n++;
        return n;
    }

    bool hasHardwareRegressionAlert() const @safe @nogc pure nothrow
    {
        foreach (ref e; entries)
            if (e.attribution == FaultAttribution.likelyHardwareOrDriver)
                return true;
        return false;
    }
}

/// Format a `ReportCatalog` into clean KDL.
string formatReportCatalogKdl(const ref ReportCatalog cat) @safe pure nothrow
{
    string o = "// DUI local report catalog cache\n";
    o ~= "schema-version \"" ~ escKdl(cat.schemaVersion) ~ "\"\n";
    foreach (ref acc; cat.accounts)
    {
        o ~= "account \"" ~ escKdl(acc.provider) ~ "\" {\n";
        if (acc.host.length) o ~= "    host \"" ~ escKdl(acc.host) ~ "\"\n";
        if (acc.handle.length) o ~= "    handle \"" ~ escKdl(acc.handle) ~ "\"\n";
        if (acc.authSource.length) o ~= "    auth-source \"" ~ escKdl(acc.authSource) ~ "\"\n";
        o ~= "    connected " ~ (acc.connected ? "true" : "false") ~ "\n";
        o ~= "}\n";
    }
    foreach (ref e; cat.entries)
    {
        o ~= "report \"" ~ escKdl(e.reportId) ~ "\" {\n";
        if (e.appName.length) o ~= "    app-name \"" ~ escKdl(e.appName) ~ "\"\n";
        if (e.zoneId.length) o ~= "    zone-id \"" ~ escKdl(e.zoneId) ~ "\"\n";
        if (e.title.length) o ~= "    title \"" ~ escKdl(e.title) ~ "\"\n";
        if (e.subtreeHash.length) o ~= "    subtree-hash \"" ~ escKdl(e.subtreeHash) ~ "\"\n";
        o ~= "    anomaly \"" ~ anomalyKindName(e.anomalyKind) ~ "\"\n";
        o ~= "    total-ms " ~ toStringU(e.totalMs) ~ "\n";
        o ~= "    baseline-median-ms " ~ toStringU(e.baselineMedianMs) ~ "\n";
        o ~= "    baseline-p95-ms " ~ toStringU(e.baselineP95Ms) ~ "\n";
        o ~= "    timestamp-unix " ~ (e.timestampUnix == 0 ? "0" : to!string(e.timestampUnix)) ~ "\n";
        if (e.installId.length) o ~= "    install-id \"" ~ escKdl(e.installId) ~ "\"\n";
        if (e.hardwareProfileHash.length) o ~= "    hw-hash \"" ~ escKdl(e.hardwareProfileHash) ~ "\"\n";
        if (e.hardwareChangedFields.length)
        {
            o ~= "    hw-changed ";
            foreach (i, f; e.hardwareChangedFields)
            {
                if (i > 0) o ~= ",";
                o ~= "\"" ~ escKdl(f) ~ "\"";
            }
            o ~= "\n";
        }
        o ~= "    attribution \"" ~ faultAttributionName(e.attribution) ~ "\"\n";
        o ~= "    status \"" ~ escKdl(e.submissionStatus) ~ "\"\n";
        if (e.forgeProvider.length) o ~= "    forge \"" ~ escKdl(e.forgeProvider) ~ "\"\n";
        if (e.repoUrl.length) o ~= "    repo-url \"" ~ escKdl(e.repoUrl) ~ "\"\n";
        if (e.publishedIssueUrl.length) o ~= "    issue-url \"" ~ escKdl(e.publishedIssueUrl) ~ "\"\n";
        if (e.publishedIssueNumber.length) o ~= "    issue-number \"" ~ escKdl(e.publishedIssueNumber) ~ "\"\n";
        if (e.augmentToken.length) o ~= "    augment-token \"" ~ escKdl(e.augmentToken) ~ "\"\n";
        if (e.linkedAccountHandle.length) o ~= "    account-handle \"" ~ escKdl(e.linkedAccountHandle) ~ "\"\n";
        if (e.bundlePath.length) o ~= "    bundle-path \"" ~ escKdl(e.bundlePath) ~ "\"\n";
        if (e.screenshotPath.length) o ~= "    screenshot-path \"" ~ escKdl(e.screenshotPath) ~ "\"\n";
        o ~= "    screenshot-state \"" ~ screenshotApprovalName(e.screenshotState) ~ "\"\n";
        if (e.summary.length) o ~= "    summary \"" ~ escKdl(e.summary) ~ "\"\n";
        foreach (n; e.userNotes)
            o ~= "    user-note \"" ~ escKdl(n) ~ "\"\n";
        o ~= "}\n";
    }
    return o;
}

/// Parse a `ReportCatalog` from KDL text.
void parseReportCatalogKdl(string text, ref ReportCatalog cat) @safe pure nothrow
{
    enum Sec : ubyte { root, account, report }
    Sec sec = Sec.root;
    size_t curIdx = 0;

    foreach (rawLine; text.splitLines)
    {
        auto line = rawLine.strip;
        if (!line.length || line.startsWith("//")) continue;
        if (line == "}") { sec = Sec.root; continue; }
        if (line.startsWith("account "))
        {
            auto rest = line[8 .. $].strip;
            if (rest.length && rest[$ - 1] == '{') rest = rest[0 .. $ - 1].strip;
            ForgeAccountLink acc;
            acc.provider = unescKdl(rest);
            cat.accounts ~= acc;
            curIdx = cat.accounts.length - 1;
            sec = Sec.account;
            continue;
        }
        if (line.startsWith("report "))
        {
            auto rest = line[7 .. $].strip;
            if (rest.length && rest[$ - 1] == '{') rest = rest[0 .. $ - 1].strip;
            CachedReportEntry e;
            e.reportId = unescKdl(rest);
            cat.entries ~= e;
            curIdx = cat.entries.length - 1;
            sec = Sec.report;
            continue;
        }
        const sp = line.indexOf(' ');
        if (sp <= 0) continue;
        const key = line[0 .. sp].strip;
        const val = line[sp + 1 .. $].strip;
        final switch (sec)
        {
        case Sec.root:
            if (key == "schema-version") cat.schemaVersion = unescKdl(val);
            break;
        case Sec.account:
            if (curIdx >= cat.accounts.length) break;
            ref ForgeAccountLink a = cat.accounts[curIdx];
            if (key == "host") a.host = unescKdl(val);
            else if (key == "handle") a.handle = unescKdl(val);
            else if (key == "auth-source") a.authSource = unescKdl(val);
            else if (key == "connected") a.connected = (val == "true" || val == "1");
            break;
        case Sec.report:
            if (curIdx >= cat.entries.length) break;
            ref CachedReportEntry e = cat.entries[curIdx];
            if (key == "app-name") e.appName = unescKdl(val);
            else if (key == "zone-id") e.zoneId = unescKdl(val);
            else if (key == "title") e.title = unescKdl(val);
            else if (key == "subtree-hash") e.subtreeHash = unescKdl(val);
            else if (key == "anomaly") e.anomalyKind = parseAnomalyKind(unescKdl(val));
            else if (key == "total-ms") e.totalMs = parseU32(val);
            else if (key == "baseline-median-ms") e.baselineMedianMs = parseU32(val);
            else if (key == "baseline-p95-ms") e.baselineP95Ms = parseU32(val);
            else if (key == "timestamp-unix") e.timestampUnix = parseU64(val);
            else if (key == "install-id") e.installId = unescKdl(val);
            else if (key == "hw-hash") e.hardwareProfileHash = unescKdl(val);
            else if (key == "hw-changed") e.hardwareChangedFields = splitCsvQuoted(val);
            else if (key == "attribution") e.attribution = parseFaultAttribution(unescKdl(val));
            else if (key == "status") e.submissionStatus = unescKdl(val);
            else if (key == "forge") e.forgeProvider = unescKdl(val);
            else if (key == "repo-url") e.repoUrl = unescKdl(val);
            else if (key == "issue-url") e.publishedIssueUrl = unescKdl(val);
            else if (key == "issue-number") e.publishedIssueNumber = unescKdl(val);
            else if (key == "augment-token") e.augmentToken = unescKdl(val);
            else if (key == "account-handle") e.linkedAccountHandle = unescKdl(val);
            else if (key == "bundle-path") e.bundlePath = unescKdl(val);
            else if (key == "screenshot-path") e.screenshotPath = unescKdl(val);
            else if (key == "screenshot-state") e.screenshotState = parseScreenshotApproval(unescKdl(val));
            else if (key == "summary") e.summary = unescKdl(val);
            else if (key == "user-note") e.userNotes ~= unescKdl(val);
            break;
        }
    }
}

/// Default path for the persisted local report catalog. Honors `$DUI_REPORT_CATALOG_PATH`.
string defaultReportCatalogPath() @trusted nothrow
{
    try
    {
        auto ov = environment.get("DUI_REPORT_CATALOG_PATH", "").strip;
        if (ov.length) return ov;
        version (Windows)
        {
            auto base = environment.get("LOCALAPPDATA", "");
            if (!base.length) base = environment.get("USERPROFILE", ".");
            return buildPath(base, "DevCentr", "dui", "report-catalog.kdl");
        }
        else
        {
            auto xdg = environment.get("XDG_DATA_HOME", "");
            if (!xdg.length) xdg = buildPath(environment.get("HOME", "."), ".local", "share");
            return buildPath(xdg, "devcentr", "dui", "report-catalog.kdl");
        }
    }
    catch (Exception)
    {
        return "";
    }
}

ReportCatalog loadReportCatalog(string path = "") @trusted nothrow
{
    ReportCatalog cat;
    const p = path.length ? path : defaultReportCatalogPath();
    if (!p.length || !exists(p)) return cat;
    try
        parseReportCatalogKdl(readText(p), cat);
    catch (Exception)
    {
    }
    return cat;
}

bool saveReportCatalog(const ref ReportCatalog cat, string path = "", bool force = false) @trusted nothrow
{
    if (!force && shouldSkipDiskPersist(false))
        return false;
    try
    {
        const p = path.length ? path : defaultReportCatalogPath();
        if (!p.length) return false;
        const dir = dirName(p);
        if (dir.length && !exists(dir)) mkdirRecurse(dir);
        const tmp = p ~ ".tmp";
        write(tmp, formatReportCatalogKdl(cat));
        rename(tmp, p);
        return true;
    }
    catch (Exception)
    {
        return false;
    }
}

// ---------------------------------------------------------------------------
// Privacy-safe submission & cross-reinstall forge account sync
// ---------------------------------------------------------------------------

/// Outgoing feedback submission payload. `approvedScreenshotPath` is strictly empty
/// unless the user explicitly approved the quarantined screenshot.
struct FeedbackSubmitPayload
{
    string reportId;
    string appName;
    string zoneId;
    string title;
    string subtreeHash;
    string anomalyKind;
    uint totalMs;
    string installId;
    string hardwareProfileHash;
    string faultAttribution;
    string repoUrl;
    string forgeProvider;
    string telemetryMarker;
    string summary;
    string bundlePath;
    /// Hard privacy invariant: strictly empty unless `screenshotState == approved`.
    string approvedScreenshotPath;
}

struct FeedbackSubmitResponse
{
    bool ok;
    string reportId;
    string publishedIssueUrl;
    string publishedIssueNumber;
    string augmentToken;
    bool deduplicated;
    string error;
}

alias FeedbackSubmitFn = FeedbackSubmitResponse delegate(const ref FeedbackSubmitPayload payload) @safe;

/// Construct a privacy-safe submission payload enforcing that unapproved screenshots never leak.
FeedbackSubmitPayload buildPrivacySafeSubmitPayload(const ref CachedReportEntry entry) @safe pure nothrow
{
    FeedbackSubmitPayload p;
    p.reportId = entry.reportId;
    p.appName = entry.appName;
    p.zoneId = entry.zoneId;
    p.title = entry.title;
    p.subtreeHash = entry.subtreeHash;
    p.anomalyKind = anomalyKindName(entry.anomalyKind);
    p.totalMs = entry.totalMs;
    p.installId = entry.installId;
    p.hardwareProfileHash = entry.hardwareProfileHash;
    p.faultAttribution = faultAttributionName(entry.attribution);
    p.repoUrl = entry.repoUrl;
    p.forgeProvider = entry.forgeProvider;
    p.telemetryMarker = formatTelemetryIssueMarker(entry.reportId, entry.installId, entry.hardwareProfileHash);
    p.summary = redactSensitiveText(entry.summary);
    p.bundlePath = entry.bundlePath;
    if (entry.screenshotState == ScreenshotApprovalState.approved && entry.screenshotPath.length)
        p.approvedScreenshotPath = entry.screenshotPath;
    return p;
}

/// Submit a cached catalog report via `transport` while enforcing screenshot privacy approval.
FeedbackSubmitResponse submitCatalogReport(ref ReportCatalog catalog, string reportId,
    FeedbackSubmitFn transport) @trusted
{
    FeedbackSubmitResponse resp;
    const idx = catalog.findIndex(reportId);
    if (idx < 0)
    {
        resp.error = "Report not found: " ~ reportId;
        return resp;
    }
    if (transport is null)
    {
        resp.error = "No submission transport configured";
        return resp;
    }
    const payload = buildPrivacySafeSubmitPayload(catalog.entries[idx]);
    resp = transport(payload);
    if (resp.ok)
    {
        catalog.recordPublishedIssue(reportId, resp.publishedIssueUrl, resp.publishedIssueNumber, resp.augmentToken);
    }
    else
    {
        catalog.entries[idx].submissionStatus = "failed";
    }
    return resp;
}

/// Remote issue record returned by a forge provider adapter during cross-reinstall resync.
struct SyncedForgeIssue
{
    string provider;
    string repoUrl;
    string issueUrl;
    string issueNumber;
    string title;
    string bodyText;
    string authorHandle;
    ulong createdUnix;
}

struct ForgeSyncResult
{
    uint matchedExisting;
    uint importedNew;
    uint associated;
    string[] errors;
}

/// Merge remote forge issues carrying `<!-- dui-telemetry: ... -->` markers into the local catalog,
/// restoring report history across OS reinstalls without leaking secrets.
ForgeSyncResult mergeSyncedForgeIssues(ref ReportCatalog catalog,
    const(SyncedForgeIssue)[] remoteIssues, string accountHandle = "") @safe nothrow
{
    ForgeSyncResult res;
    foreach (ref ri; remoteIssues)
    {
        const marker = parseTelemetryIssueMarker(ri.bodyText);
        if (!marker.valid)
            continue;
        const handle = accountHandle.length ? accountHandle : ri.authorHandle;
        const idx = catalog.findIndex(marker.reportId);
        if (idx >= 0)
        {
            if (ri.issueUrl.length) catalog.entries[idx].publishedIssueUrl = ri.issueUrl;
            if (ri.issueNumber.length) catalog.entries[idx].publishedIssueNumber = ri.issueNumber;
            if (ri.provider.length) catalog.entries[idx].forgeProvider = ri.provider;
            if (handle.length)
            {
                catalog.entries[idx].linkedAccountHandle = handle;
                res.associated++;
            }
            if (catalog.entries[idx].submissionStatus == "local-only")
                catalog.entries[idx].submissionStatus = "submitted";
            res.matchedExisting++;
        }
        else
        {
            CachedReportEntry imported;
            imported.reportId = marker.reportId;
            imported.title = ri.title.length ? ri.title : marker.reportId;
            imported.installId = marker.installShort;
            imported.hardwareProfileHash = marker.hwShort;
            imported.forgeProvider = ri.provider.length ? ri.provider : classifyVcsHost(ri.repoUrl);
            imported.repoUrl = sanitizeVcsRepoUrl(ri.repoUrl);
            imported.publishedIssueUrl = ri.issueUrl;
            imported.publishedIssueNumber = ri.issueNumber;
            imported.linkedAccountHandle = handle;
            imported.submissionStatus = "submitted";
            imported.timestampUnix = ri.createdUnix;
            imported.summary = "Restored from " ~ imported.forgeProvider ~ " account sync.";
            catalog.entries ~= imported;
            res.importedNew++;
            if (handle.length)
                res.associated++;
        }
    }
    return res;
}

/// Format a comment/tag linking a published issue to a user's forge account across reinstalls.
string buildAccountAssociationComment(const ref CachedReportEntry entry, string handle) @safe pure nothrow
{
    string o = "Associating this report with account `" ~ redactSensitiveText(handle) ~ "`.\n";
    o ~= formatTelemetryIssueMarker(entry.reportId, entry.installId, entry.hardwareProfileHash) ~ "\n";
    if (entry.userNotes.length)
    {
        o ~= "\nAdditional context:\n";
        foreach (n; entry.userNotes)
            o ~= "- " ~ redactSensitiveText(n) ~ "\n";
    }
    return o;
}

/// Probe installed forge CLIs (`gh`, `glab`) silently without storing any raw tokens.
ForgeAccountLink[] detectInstalledForgeAccounts() @trusted nothrow
{
    ForgeAccountLink[] out_;
    try
    {
        auto gh = execute(["gh", "auth", "status"], null, Config.suppressConsole);
        if (gh.status == 0)
        {
            ForgeAccountLink link;
            link.provider = "github";
            link.host = "github.com";
            link.authSource = "gh-cli";
            link.connected = true;
            out_ ~= link;
        }
    }
    catch (Exception) {}

    try
    {
        auto gl = execute(["glab", "auth", "status"], null, Config.suppressConsole);
        if (gl.status == 0)
        {
            ForgeAccountLink link;
            link.provider = "gitlab";
            link.host = "gitlab.com";
            link.authSource = "glab-cli";
            link.connected = true;
            out_ ~= link;
        }
    }
    catch (Exception) {}

    return out_;
}

/// Resync reports carrying `dui-telemetry:` markers from GitHub using the signed-in `gh` CLI.
ForgeSyncResult resyncFromGitHubCli(ref ReportCatalog catalog, string queryAuthor = "@me") @trusted nothrow
{
    ForgeSyncResult res;
    try
    {
        auto p = execute([
            "gh", "search", "issues",
            "--author=" ~ queryAuthor,
            "dui-telemetry:",
            "--json", "url,number,title,body,repository"
        ], null, Config.suppressConsole);
        if (p.status != 0)
        {
            res.errors ~= p.output.length ? p.output : "gh search failed";
            return res;
        }
        auto j = parseJSON(p.output);
        if (j.type != JSONType.array)
            return res;
        SyncedForgeIssue[] remote;
        foreach (item; j.array)
        {
            if (item.type != JSONType.object) continue;
            SyncedForgeIssue ri;
            ri.provider = "github";
            if (auto v = "url" in item.object) if (v.type == JSONType.string) ri.issueUrl = v.str;
            if (auto v = "number" in item.object)
                ri.issueNumber = v.type == JSONType.integer ? to!string(v.integer) : (v.type == JSONType.string ? v.str : "");
            if (auto v = "title" in item.object) if (v.type == JSONType.string) ri.title = v.str;
            if (auto v = "body" in item.object) if (v.type == JSONType.string) ri.bodyText = v.str;
            if (auto r = "repository" in item.object)
                if (r.type == JSONType.object)
                    if (auto u = "url" in r.object)
                        if (u.type == JSONType.string)
                            ri.repoUrl = u.str;
            remote ~= ri;
        }
        return mergeSyncedForgeIssues(catalog, remote, queryAuthor == "@me" ? "" : queryAuthor);
    }
    catch (Exception e)
    {
        res.errors ~= e.msg;
    }
    return res;
}

/// Append a non-PII account-association marker comment onto a published GitHub issue via `gh`.
bool associateReportViaGitHubCli(ref ReportCatalog catalog, string reportId, string handle) @trusted nothrow
{
    const idx = catalog.findIndex(reportId);
    if (idx < 0 || !catalog.entries[idx].publishedIssueUrl.length)
        return false;
    try
    {
        const body_ = buildAccountAssociationComment(catalog.entries[idx], handle);
        auto p = execute(["gh", "issue", "comment", catalog.entries[idx].publishedIssueUrl, "--body", body_],
            null, Config.suppressConsole);
        if (p.status == 0)
        {
            catalog.associateAccount(reportId, "github", handle);
            return true;
        }
    }
    catch (Exception) {}
    return false;
}

/// Append a non-PII account-association marker note onto a published GitLab issue via `glab`.
bool associateReportViaGitLabCli(ref ReportCatalog catalog, string reportId, string handle) @trusted nothrow
{
    const idx = catalog.findIndex(reportId);
    if (idx < 0 || !catalog.entries[idx].publishedIssueUrl.length)
        return false;
    try
    {
        const body_ = buildAccountAssociationComment(catalog.entries[idx], handle);
        auto p = execute(["glab", "issue", "note", catalog.entries[idx].publishedIssueUrl, "-m", body_],
            null, Config.suppressConsole);
        if (p.status == 0)
        {
            catalog.associateAccount(reportId, "gitlab", handle);
            return true;
        }
    }
    catch (Exception) {}
    return false;
}

// ---------------------------------------------------------------------------
// Unit tests
// ---------------------------------------------------------------------------

unittest
{
    import std.file : rmdirRecurse, tempDir;
    import std.process : thisProcessID;

    const testDir = buildPath(tempDir, "dui_catalog_test_" ~ to!string(thisProcessID));
    scope (exit)
    {
        if (exists(testDir))
            collectException(rmdirRecurse(testDir));
    }
    mkdirRecurse(testDir);
    const idPath = buildPath(testDir, "machine-identity.kdl");

    HardwareProfile hw1 = HardwareProfile("windows", "x64", 16, 32, "Ryzen 7", "RX 7800 XT", "24.1", "NVMe");
    hw1.profileHash = computeHardwareProfileHash(hw1);
    auto id1 = loadOrCreateMachineIdentity(idPath, &hw1, 1000);
    assert(id1.installId.length == 36);
    assert(id1.changedFields.length == 0);

    // Hardware swap: installId MUST persist while hardwareProfileHash updates and diffs record changes!
    HardwareProfile hw2 = HardwareProfile("windows", "x64", 16, 64, "Ryzen 7", "RX 9070 XT", "25.2", "NVMe");
    hw2.profileHash = computeHardwareProfileHash(hw2);
    auto id2 = loadOrCreateMachineIdentity(idPath, &hw2, 2000);
    assert(id2.installId == id1.installId);
    assert(id2.currentHardware.profileHash != id1.currentHardware.profileHash);
    assert(id2.changedFields.length == 3); // ram_gb, gpu_model, gpu_driver

    // Cross-app fault attribution
    SlowLoadIncident incA;
    incA.appName = "app-a";
    incA.timestampUnix = 2100;
    CachedReportEntry[] noneYet;
    assert(attributeIncidentFault(incA, id2, noneYet, true) == FaultAttribution.systemUnderPressure);
    assert(attributeIncidentFault(incA, id2, noneYet, false) == FaultAttribution.appSpecific);

    CachedReportEntry prior;
    prior.appName = "app-b";
    prior.hardwareProfileHash = hw2.profileHash;
    prior.timestampUnix = 2050;
    assert(attributeIncidentFault(incA, id2, [prior], false) == FaultAttribution.likelyHardwareOrDriver);
}

unittest
{
    import std.file : rmdirRecurse, tempDir;
    import std.process : thisProcessID;

    const testDir = buildPath(tempDir, "dui_cat_priv_" ~ to!string(thisProcessID));
    scope (exit)
    {
        if (exists(testDir))
            collectException(rmdirRecurse(testDir));
    }
    mkdirRecurse(testDir);
    const pngPath = buildPath(testDir, "post-load.png");
    write(pngPath, "PNGDATA");

    ReportCatalog cat;
    CachedReportEntry e;
    e.reportId = "rpt-100";
    e.appName = "sec-ui";
    e.zoneId = "history";
    e.title = "Protection History";
    e.totalMs = 5100;
    e.installId = "inst-abc123def456";
    e.hardwareProfileHash = "hw-998877665544";
    e.screenshotPath = pngPath;
    e.screenshotState = ScreenshotApprovalState.pendingApproval;
    cat.upsert(e);

    // Hard privacy invariant: pending screenshot MUST NOT be included in submit payload!
    assert(buildPrivacySafeSubmitPayload(cat.entries[0]).approvedScreenshotPath == "");
    assert(cat.pendingScreenshotCount() == 1);

    // Approving unlocks attachment!
    assert(cat.approveScreenshot("rpt-100"));
    assert(buildPrivacySafeSubmitPayload(cat.entries[0]).approvedScreenshotPath == pngPath);

    // Rejecting clears path AND deletes the quarantined file from disk!
    assert(cat.rejectScreenshot("rpt-100", true));
    assert(!exists(pngPath));
    assert(buildPrivacySafeSubmitPayload(cat.entries[0]).approvedScreenshotPath == "");

    // KDL round-trip + cross-reinstall forge resync!
    cat.appendUserNote("rpt-100", "Happened in C:\\Users\\alice\\docs");
    assert(cat.entries[0].userNotes[0].indexOf("alice") < 0);
    const kdl = formatReportCatalogKdl(cat);
    ReportCatalog loaded;
    parseReportCatalogKdl(kdl, loaded);
    assert(loaded.entries.length == 1 && loaded.entries[0].reportId == "rpt-100");

    SyncedForgeIssue remote;
    remote.provider = "github";
    remote.repoUrl = "https://github.com/acme/sec-ui";
    remote.issueUrl = "https://github.com/acme/sec-ui/issues/77";
    remote.issueNumber = "77";
    remote.title = "[Perf] Old Install Report";
    remote.bodyText = "Details\n" ~ formatTelemetryIssueMarker("rpt-old-99", "inst-prev", "hw-prev");
    remote.authorHandle = "amdphreak";
    auto sr = mergeSyncedForgeIssues(loaded, [remote], "amdphreak");
    assert(sr.importedNew == 1 && sr.associated == 1);
    assert(loaded.findIndex("rpt-old-99") >= 0);
}

// ---------------------------------------------------------------------------
// Ambient OS pressure signal (published by `win-perf-sentinel`)
// ---------------------------------------------------------------------------

/// Lightweight read-only snapshot of OS-wide pressure published by `win-perf-sentinel`.
struct AmbientPressureSignal
{
    bool fresh;
    bool underPressure;
    ubyte pressureLevel;
    double cpuPercent = 0;
    double diskLatencySec = 0;
    double commitPercent = 0;
    string source;
    ulong updatedAtMs;
}

/// Default path for the shared ambient OS pressure JSON file.
/// Honors `$DEVCENTR_AMBIENT_PRESSURE_PATH`.
string defaultAmbientPressurePath() @trusted nothrow
{
    try
    {
        auto ov = environment.get("DEVCENTR_AMBIENT_PRESSURE_PATH", "").strip;
        if (ov.length) return ov;
        version (Windows)
        {
            auto base = environment.get("LOCALAPPDATA", "");
            if (!base.length) base = environment.get("USERPROFILE", ".");
            return buildPath(base, "DevCentr", "ambient-pressure.json");
        }
        else
        {
            auto xdg = environment.get("XDG_DATA_HOME", "");
            if (!xdg.length) xdg = buildPath(environment.get("HOME", "."), ".local", "share");
            return buildPath(xdg, "devcentr", "ambient-pressure.json");
        }
    }
    catch (Exception)
    {
        return "";
    }
}

/// Read the latest `win-perf-sentinel` ambient pressure snapshot (returns `fresh = false` if missing or stale).
AmbientPressureSignal readAmbientPressureSignal(string path = "",
    ulong nowUnixMs = 0, uint staleAfterMs = 15_000) @trusted nothrow
{
    AmbientPressureSignal sig;
    try
    {
        const p = path.length ? path : defaultAmbientPressurePath();
        if (!p.length || !exists(p)) return sig;
        auto j = parseJSON(readText(p));
        if (j.type != JSONType.object) return sig;
        if (auto v = "updatedAtMs" in j.object)
            sig.updatedAtMs = v.type == JSONType.integer ? cast(ulong) v.integer
                : (v.type == JSONType.uinteger ? v.uinteger : 0);
        if (auto v = "underPressure" in j.object)
            sig.underPressure = (v.type == JSONType.true_);
        if (auto v = "pressureLevel" in j.object)
            sig.pressureLevel = v.type == JSONType.integer ? cast(ubyte) v.integer
                : (v.type == JSONType.uinteger ? cast(ubyte) v.uinteger : 0);
        if (auto v = "cpuPercent" in j.object)
            sig.cpuPercent = v.type == JSONType.float_ ? v.floating
                : (v.type == JSONType.integer ? cast(double) v.integer : 0.0);
        if (auto v = "diskLatencySec" in j.object)
            sig.diskLatencySec = v.type == JSONType.float_ ? v.floating
                : (v.type == JSONType.integer ? cast(double) v.integer : 0.0);
        if (auto v = "commitPercent" in j.object)
            sig.commitPercent = v.type == JSONType.float_ ? v.floating
                : (v.type == JSONType.integer ? cast(double) v.integer : 0.0);
        if (auto v = "source" in j.object)
            if (v.type == JSONType.string) sig.source = v.str;

        const ulong nowMs = nowUnixMs > 0 ? nowUnixMs : currentUnixMs();
        sig.fresh = (sig.updatedAtMs > 0 && nowMs >= sig.updatedAtMs && (nowMs - sig.updatedAtMs) <= staleAfterMs);
    }
    catch (Exception)
    {
        sig.fresh = false;
    }
    return sig;
}

unittest
{
    import std.file : rmdirRecurse, tempDir;
    import std.process : thisProcessID;

    const testDir = buildPath(tempDir, "dui_pressure_test_" ~ to!string(thisProcessID));
    scope (exit)
    {
        if (exists(testDir))
            collectException(rmdirRecurse(testDir));
    }
    mkdirRecurse(testDir);
    const p = buildPath(testDir, "ambient-pressure.json");

    write(p, `{"schema":1,"source":"win-perf-sentinel","pid":1234,"updatedAtMs":100000,"underPressure":true,"pressureLevel":2,"cpuPercent":96.5,"diskLatencySec":1.4,"commitPercent":88}`);
    const freshHot = readAmbientPressureSignal(p, 105_000, 15_000);
    assert(freshHot.fresh && freshHot.underPressure && freshHot.pressureLevel == 2 && freshHot.source == "win-perf-sentinel");

    const stale = readAmbientPressureSignal(p, 200_000, 15_000);
    assert(!stale.fresh);

    write(p, `{"schema":1,"source":"win-perf-sentinel","pid":1234,"updatedAtMs":100000,"underPressure":false,"pressureLevel":0,"cpuPercent":12.0}`);
    const freshIdle = readAmbientPressureSignal(p, 102_000, 15_000);
    assert(freshIdle.fresh && !freshIdle.underPressure && freshIdle.pressureLevel == 0);
}
