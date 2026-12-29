/// Crash/hang-resilient memory-mapped flight recorder, PII/secret redactor,
/// and zero-dependency redacted trace-bundle exporter (`.zip` and optional `.tar.zst`).
///
/// Pure leaf core module (zero `dui.*` widget or `dew` imports).
module dui.load_flight_recorder;

import dui.load_metrics;
import std.algorithm : max, min, sort;
import std.conv : to;
import std.datetime.systime : Clock;
import std.file : exists, mkdirRecurse, read, remove, write;
import std.mmfile : MmFile;
import std.path : buildPath, dirName;
import std.process : Config, environment, execute, thisProcessID;
import std.string : indexOf, startsWith, strip;
import std.zip : ArchiveMember, CompressionMethod, ZipArchive;

version (Windows)
{
    import core.sys.windows.windows : CloseHandle, DWORD, FALSE, GetExitCodeProcess, HANDLE, OpenProcess;
    private enum DWORD PROCESS_QUERY_LIMITED_INFORMATION_ = 0x1000;
    private enum DWORD STILL_ACTIVE_ = 259;
}
else version (Posix)
{
    import core.sys.posix.signal : kill;
}

/// Binary ring-buffer layout constants (64 KB total).
enum uint ringTotalBytes = 65_536;
enum uint ringHeaderBytes = 512;
enum uint ringSlotBytes = 256;
enum uint ringSlotCount = (ringTotalBytes - ringHeaderBytes) / ringSlotBytes; // 254 slots
enum uint ringFormatVersion = 1;
enum string ringMagic = "DUIR";

/// Event kind stored inside a fixed 256-byte flight-recorder ring slot.
enum RingEventKind : ubyte
{
    empty = 0,
    begin = 1,
    step = 2,
    finish = 3,
    fail = 4,
}

/// One decoded event from a live or orphaned `.ring` file.
struct RingEvent
{
    ulong seq;
    ulong timestampUnixMs;
    RingEventKind kind = RingEventKind.empty;
    LoadStepState stepState = LoadStepState.pending;
    uint elapsedMs;
    string zoneId;
    string subtreeHash;
    string label;
    string detail;
}

/// Reconstructed trace state for a zone inside a `.ring` snapshot.
struct RingTraceSummary
{
    string zoneId;
    string subtreeHash;
    string title;
    bool active;
    bool failed;
    ulong startedUnixMs;
    ulong lastEventUnixMs;
    uint elapsedMs;
    LoadStep[] steps;
}

/// Point-in-time snapshot read from a process `.ring` file by `dui-statsd` or diagnostics.
struct LiveRingSnapshot
{
    bool valid;
    string sourcePath;
    uint version_;
    uint pid;
    ulong startedUnixMs;
    ulong uiHeartbeatMs;
    ulong lastSeq;
    uint activeCount;
    string appName;
    string repoUrl;
    string issuesUrl;
    bool uiHung;
    uint uiStallMs;
    RingEvent[] events;
    RingTraceSummary[] activeTraces;
    RingTraceSummary[] completedTraces;
}

/// Result of exporting a redacted trace bundle (`.zip` or `.tar.zst`).
struct BundleExportResult
{
    bool ok;
    string path;
    string format; /// "zip" | "tar.zst"
    string[] includedFiles;
    ulong sizeBytes;
    string error;
}

// ---------------------------------------------------------------------------
// PII / secret redaction
// ---------------------------------------------------------------------------

private bool isTokenChar(char c) @safe @nogc pure nothrow
{
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
        || (c >= '0' && c <= '9') || c == '_' || c == '-';
}

private string redactPathSegment(string src, string prefix, char sep) @safe pure nothrow
{
    if (src.length <= prefix.length)
        return src;
    char[] out_;
    out_.reserve(src.length + 16);
    size_t i = 0;
    while (i < src.length)
    {
        bool match = false;
        if (i + prefix.length <= src.length)
        {
            match = true;
            foreach (k; 0 .. prefix.length)
            {
                char a = src[i + k];
                char b = prefix[k];
                if (a >= 'A' && a <= 'Z') a = cast(char)(a + 32);
                if (b >= 'A' && b <= 'Z') b = cast(char)(b + 32);
                if (a != b) { match = false; break; }
            }
        }
        if (match)
        {
            out_ ~= src[i .. i + prefix.length];
            size_t j = i + prefix.length;
            // Skip username segment up to next separator or delimiter.
            while (j < src.length && src[j] != sep && src[j] != '/' && src[j] != '\\'
                && src[j] != ' ' && src[j] != '"' && src[j] != '\'' && src[j] != '\n' && src[j] != '\r')
                j++;
            if (j > i + prefix.length)
                out_ ~= "<redacted>";
            i = j;
        }
        else
        {
            out_ ~= src[i];
            i++;
        }
    }
    return out_.idup;
}

private string redactUrlCredentials(string src) @safe pure nothrow
{
    if (src.indexOf("://") < 0 || src.indexOf('@') < 0)
        return src;
    char[] out_;
    out_.reserve(src.length);
    size_t i = 0;
    while (i < src.length)
    {
        if (i + 3 <= src.length && src[i .. i + 3] == "://")
        {
            out_ ~= "://";
            i += 3;
            size_t end = i;
            while (end < src.length && src[end] != '/' && src[end] != ' '
                && src[end] != '"' && src[end] != '\'' && src[end] != '\n' && src[end] != '\r')
                end++;
            const slice = src[i .. end];
            const at = slice.indexOf('@');
            if (at >= 0)
            {
                out_ ~= "<redacted>@";
                out_ ~= slice[at + 1 .. $];
            }
            else
                out_ ~= slice;
            i = end;
        }
        else
        {
            out_ ~= src[i];
            i++;
        }
    }
    return out_.idup;
}

private string redactPrefixedToken(string src, string prefix, string replacement) @safe pure nothrow
{
    if (src.indexOf(prefix) < 0)
        return src;
    char[] out_;
    out_.reserve(src.length);
    size_t i = 0;
    while (i < src.length)
    {
        if (i + prefix.length <= src.length && src[i .. i + prefix.length] == prefix)
        {
            out_ ~= replacement;
            i += prefix.length;
            while (i < src.length && isTokenChar(src[i]))
                i++;
        }
        else
        {
            out_ ~= src[i];
            i++;
        }
    }
    return out_.idup;
}

private string redactBearerTokens(string src) @safe pure nothrow
{
    if (src.length < 8)
        return src;
    char[] out_;
    out_.reserve(src.length);
    size_t i = 0;
    while (i < src.length)
    {
        bool match = false;
        if (i + 7 <= src.length)
        {
            immutable string p = "bearer ";
            match = true;
            foreach (k; 0 .. 7)
            {
                char a = src[i + k];
                if (a >= 'A' && a <= 'Z') a = cast(char)(a + 32);
                if (a != p[k]) { match = false; break; }
            }
        }
        if (match)
        {
            out_ ~= src[i .. i + 7];
            i += 7;
            while (i < src.length && (src[i] == ' ' || src[i] == '\t'))
            {
                out_ ~= src[i];
                i++;
            }
            size_t tokStart = i;
            while (i < src.length && (isTokenChar(src[i]) || src[i] == '.'))
                i++;
            if (i > tokStart)
                out_ ~= "<redacted>";
        }
        else
        {
            out_ ~= src[i];
            i++;
        }
    }
    return out_.idup;
}

/// Scrub OS usernames in home paths, URL credentials, Bearer headers, and GitHub tokens.
string redactSensitiveText(string input) @safe pure nothrow
{
    if (!input.length)
        return "";
    string s = input;
    s = redactPathSegment(s, `c:\users\`, '\\');
    s = redactPathSegment(s, "c:/users/", '/');
    s = redactPathSegment(s, "/users/", '/');
    s = redactPathSegment(s, "/home/", '/');
    s = redactUrlCredentials(s);
    s = redactBearerTokens(s);
    s = redactPrefixedToken(s, "ghp_", "ghp_<redacted>");
    s = redactPrefixedToken(s, "github_pat_", "github_pat_<redacted>");
    s = redactPrefixedToken(s, "gho_", "gho_<redacted>");
    return s;
}

// ---------------------------------------------------------------------------
// Path & process-liveness helpers
// ---------------------------------------------------------------------------

/// Default directory for per-process live `.ring` flight-recorder files.
/// Honors `$DUI_LIVE_RING_DIR`.
string defaultLiveRingDir() @trusted nothrow
{
    try
    {
        auto ov = environment.get("DUI_LIVE_RING_DIR", "").strip;
        if (ov.length)
            return ov;
        version (Windows)
        {
            auto base = environment.get("LOCALAPPDATA", "");
            if (!base.length)
                base = environment.get("USERPROFILE", ".");
            return buildPath(base, "DevCentr", "dui", "live");
        }
        else
        {
            auto xdg = environment.get("XDG_DATA_HOME", "");
            if (!xdg.length)
                xdg = buildPath(environment.get("HOME", "."), ".local", "share");
            return buildPath(xdg, "devcentr", "dui", "live");
        }
    }
    catch (Exception)
    {
        return "";
    }
}

private string sanitizeFileSlug(string s) @safe pure nothrow
{
    if (!s.length)
        return "dui-app";
    char[] o;
    o.reserve(s.length);
    foreach (char c; s)
    {
        const bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
            || (c >= '0' && c <= '9') || c == '-' || c == '_';
        o ~= ok ? c : '-';
    }
    return o.idup;
}

/// Current wall-clock time in Unix milliseconds.
ulong currentUnixMs() @trusted nothrow
{
    try
    {
        const hn = Clock.currTime().stdTime() - 621_355_968_000_000_000L; // Unix epoch offset in 100ns units
        return hn > 0 ? cast(ulong)(hn / 10_000L) : 0;
    }
    catch (Exception)
    {
        return 0;
    }
}

/// Check whether OS process `pid` is currently alive (best-effort, zero debugger/ptrace calls).
bool isProcessAlive(uint pid) @trusted nothrow
{
    if (pid == 0)
        return false;
    version (Windows)
    {
        HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION_, FALSE, cast(DWORD) pid);
        if (h is null)
            return false;
        scope (exit)
            CloseHandle(h);
        DWORD code = 0;
        if (!GetExitCodeProcess(h, &code))
            return false;
        return code == STILL_ACTIVE_;
    }
    else version (Posix)
    {
        return kill(cast(int) pid, 0) == 0;
    }
    else
    {
        return false;
    }
}

// ---------------------------------------------------------------------------
// Little-endian fixed-buffer binary helpers
// ---------------------------------------------------------------------------

private void writeU32(ubyte[] buf, size_t off, uint v) @safe @nogc pure nothrow
{
    buf[off + 0] = cast(ubyte)(v & 0xFF);
    buf[off + 1] = cast(ubyte)((v >> 8) & 0xFF);
    buf[off + 2] = cast(ubyte)((v >> 16) & 0xFF);
    buf[off + 3] = cast(ubyte)((v >> 24) & 0xFF);
}

private uint readU32(const(ubyte)[] buf, size_t off) @safe @nogc pure nothrow
{
    return cast(uint) buf[off + 0]
        | (cast(uint) buf[off + 1] << 8)
        | (cast(uint) buf[off + 2] << 16)
        | (cast(uint) buf[off + 3] << 24);
}

private void writeU64(ubyte[] buf, size_t off, ulong v) @safe @nogc pure nothrow
{
    foreach (i; 0 .. 8)
        buf[off + i] = cast(ubyte)((v >> (i * 8)) & 0xFF);
}

private ulong readU64(const(ubyte)[] buf, size_t off) @safe @nogc pure nothrow
{
    ulong v = 0;
    foreach (i; 0 .. 8)
        v |= cast(ulong) buf[off + i] << (i * 8);
    return v;
}

private void writeFixedStr(ubyte[] buf, size_t off, size_t cap, string s) @safe @nogc pure nothrow
{
    const size_t n = min(s.length, cap);
    foreach (i; 0 .. n)
        buf[off + i] = cast(ubyte) s[i];
    foreach (i; n .. cap)
        buf[off + i] = 0;
}

private string readFixedStr(const(ubyte)[] buf, size_t off, size_t cap) @safe pure nothrow
{
    size_t len = 0;
    while (len < cap && buf[off + len] != 0)
        len++;
    if (!len)
        return "";
    char[] s;
    s.length = len;
    foreach (i; 0 .. len)
        s[i] = cast(char) buf[off + i];
    return s.idup;
}

// Header offsets
private enum size_t hdrMagicOff = 0;
private enum size_t hdrVersionOff = 4;
private enum size_t hdrPidOff = 8;
private enum size_t hdrWriteIdxOff = 12;
private enum size_t hdrStartMsOff = 16;
private enum size_t hdrHeartbeatOff = 24;
private enum size_t hdrSeqOff = 32;
private enum size_t hdrActiveCountOff = 40;
private enum size_t hdrAppNameOff = 48;
private enum size_t hdrRepoUrlOff = 112;
private enum size_t hdrIssuesUrlOff = 272;

// ---------------------------------------------------------------------------
// LiveFlightRecorder (per-process mmap ring buffer)
// ---------------------------------------------------------------------------

/// Lock-free-friendly per-process memory-mapped ring buffer recording active load traces
/// and a UI-thread heartbeat so an external stats daemon (`dui-statsd`) can diagnose hangs
/// without RPC and recover final traces after hard crashes via OS dirty-page writeback.
struct LiveFlightRecorder
{
    string path;
    bool isOpen;
    private MmFile _mm;
    private ubyte[] _view;
    private ulong _seq;
    private uint _writeIdx;
    private ulong _lastHeartbeatMs;
    private uint _pidOverride;

    /// Open (or create) `<dir>/<appName>-<pid>.ring`.
    bool open(string appName, VcsRepoMetadata vcs = VcsRepoMetadata.init, string dir = "",
        uint pidOverride = 0) @trusted nothrow
    {
        try
        {
            close(false);
            const targetDir = dir.length ? dir : defaultLiveRingDir();
            if (!targetDir.length)
                return false;
            if (!exists(targetDir))
                mkdirRecurse(targetDir);

            const uint pid = pidOverride > 0 ? pidOverride : cast(uint) thisProcessID;
            _pidOverride = pid;
            path = buildPath(targetDir, sanitizeFileSlug(appName) ~ "-" ~ to!string(pid) ~ ".ring");
            _mm = new MmFile(path, MmFile.Mode.readWriteNew, ringTotalBytes, null);
            _view = cast(ubyte[]) _mm[];
            _view[] = 0;

            const ulong now = currentUnixMs();
            writeFixedStr(_view, hdrMagicOff, 4, ringMagic);
            writeU32(_view, hdrVersionOff, ringFormatVersion);
            writeU32(_view, hdrPidOff, pid);
            writeU32(_view, hdrWriteIdxOff, 0);
            writeU64(_view, hdrStartMsOff, now);
            writeU64(_view, hdrHeartbeatOff, now);
            writeU64(_view, hdrSeqOff, 0);
            writeU32(_view, hdrActiveCountOff, 0);
            writeFixedStr(_view, hdrAppNameOff, 64, appName);
            if (vcs.allowed && vcs.repoUrl.length)
            {
                writeFixedStr(_view, hdrRepoUrlOff, 160, redactSensitiveText(vcs.repoUrl));
                writeFixedStr(_view, hdrIssuesUrlOff, 160, redactSensitiveText(vcs.issuesUrl));
            }
            _seq = 0;
            _writeIdx = 0;
            _lastHeartbeatMs = now;
            isOpen = true;
            return true;
        }
        catch (Exception)
        {
            close(false);
            return false;
        }
    }

    /// Pulse the UI-thread heartbeat timestamp. Pass explicit `nowMs` for deterministic tests.
    void pulseUiHeartbeat(ulong nowMs = 0) @trusted nothrow
    {
        if (!isOpen || _view.length < ringHeaderBytes)
            return;
        const ulong ts = nowMs > 0 ? nowMs : currentUnixMs();
        // Throttle automatic wall-clock updates to at most every 100ms.
        if (nowMs == 0 && ts >= _lastHeartbeatMs && (ts - _lastHeartbeatMs) < 100)
            return;
        _lastHeartbeatMs = ts;
        writeU64(_view, hdrHeartbeatOff, ts);
    }

    /// Append one fixed-size 256-byte trace event into the ring buffer.
    void writeEvent(RingEventKind kind, string zoneId, string subtreeHash, string label,
        LoadStepState stepState = LoadStepState.active, uint elapsedMs = 0,
        string detail = "", ulong timestampMs = 0) @trusted nothrow
    {
        if (!isOpen || _view.length < ringTotalBytes)
            return;

        const ulong ts = timestampMs > 0 ? timestampMs : currentUnixMs();
        // Odd sequence signals writer in progress; even signals consistent header+slot.
        const ulong newSeq = _seq + 1;
        writeU64(_view, hdrSeqOff, (newSeq << 1) - 1);

        const size_t slotOff = ringHeaderBytes + cast(size_t)(_writeIdx % ringSlotCount) * ringSlotBytes;
        ubyte[] slot = _view[slotOff .. slotOff + ringSlotBytes];
        slot[] = 0;
        writeU64(slot, 0, newSeq);
        writeU64(slot, 8, ts);
        slot[16] = cast(ubyte) kind;
        slot[17] = cast(ubyte) stepState;
        writeU32(slot, 20, elapsedMs);
        writeFixedStr(slot, 24, 48, redactSensitiveText(zoneId));
        writeFixedStr(slot, 72, 24, subtreeHash);
        writeFixedStr(slot, 96, 128, redactSensitiveText(label));
        writeFixedStr(slot, 224, 32, redactSensitiveText(detail));

        _seq = newSeq;
        _writeIdx = (_writeIdx + 1) % ringSlotCount;
        writeU32(_view, hdrWriteIdxOff, _writeIdx);

        uint act = readU32(_view, hdrActiveCountOff);
        if (kind == RingEventKind.begin)
            act++;
        else if ((kind == RingEventKind.finish || kind == RingEventKind.fail) && act > 0)
            act--;
        writeU32(_view, hdrActiveCountOff, act);
        writeU64(_view, hdrSeqOff, newSeq << 1);
    }

    /// Flush changes best-effort to backing storage.
    void flush() @trusted nothrow
    {
        if (_mm !is null)
        {
            try
                _mm.flush();
            catch (Exception)
            {
            }
        }
    }

    /// Unmap the ring buffer and optionally remove the `.ring` file on clean shutdown.
    /// Deliberately skipped on unhandled crash so `dui-statsd` can harvest the final trace.
    void close(bool removeFile = true) @trusted nothrow
    {
        const oldPath = path;
        if (_mm !is null)
        {
            try
                _mm.flush();
            catch (Exception)
            {
            }
            try
                destroy(_mm);
            catch (Exception)
            {
            }
            _mm = null;
        }
        _view = null;
        isOpen = false;
        if (removeFile && oldPath.length)
        {
            try
            {
                if (exists(oldPath))
                    remove(oldPath);
            }
            catch (Exception)
            {
            }
        }
    }
}

/// Safely read and decode a `.ring` file (live or orphaned after crash).
LiveRingSnapshot readLiveRingSnapshot(string path, ulong nowUnixMs = 0, uint hangThresholdMs = 3000) @trusted nothrow
{
    LiveRingSnapshot snap;
    snap.sourcePath = path;
    try
    {
        if (!path.length || !exists(path))
            return snap;
        auto data = cast(const(ubyte)[]) read(path);
        if (data.length < ringTotalBytes)
            return snap;
        if (readFixedStr(data, hdrMagicOff, 4) != ringMagic)
            return snap;

        snap.valid = true;
        snap.version_ = readU32(data, hdrVersionOff);
        snap.pid = readU32(data, hdrPidOff);
        snap.startedUnixMs = readU64(data, hdrStartMsOff);
        snap.uiHeartbeatMs = readU64(data, hdrHeartbeatOff);
        snap.lastSeq = readU64(data, hdrSeqOff) >> 1;
        snap.activeCount = readU32(data, hdrActiveCountOff);
        snap.appName = readFixedStr(data, hdrAppNameOff, 64);
        snap.repoUrl = readFixedStr(data, hdrRepoUrlOff, 160);
        snap.issuesUrl = readFixedStr(data, hdrIssuesUrlOff, 160);

        RingEvent[] evs;
        foreach (i; 0 .. ringSlotCount)
        {
            const size_t off = ringHeaderBytes + i * ringSlotBytes;
            const ulong seq = readU64(data, off);
            if (seq == 0)
                continue;
            const ubyte rawKind = data[off + 16];
            if (rawKind == 0 || rawKind > RingEventKind.fail)
                continue;
            RingEvent e;
            e.seq = seq;
            e.timestampUnixMs = readU64(data, off + 8);
            e.kind = cast(RingEventKind) rawKind;
            e.stepState = cast(LoadStepState) min(data[off + 17], cast(ubyte) LoadStepState.failed);
            e.elapsedMs = readU32(data, off + 20);
            e.zoneId = readFixedStr(data, off + 24, 48);
            e.subtreeHash = readFixedStr(data, off + 72, 24);
            e.label = readFixedStr(data, off + 96, 128);
            e.detail = readFixedStr(data, off + 224, 32);
            evs ~= e;
        }
        sort!((a, b) => a.seq < b.seq)(evs);
        snap.events = evs;

        // Reconstruct active & completed traces in sequence order.
        RingTraceSummary[string] inFlight;
        foreach (ref e; evs)
        {
            if (e.kind == RingEventKind.begin)
            {
                RingTraceSummary tr;
                tr.zoneId = e.zoneId;
                tr.subtreeHash = e.subtreeHash;
                tr.title = e.label.length ? e.label : e.zoneId;
                tr.active = true;
                tr.startedUnixMs = e.timestampUnixMs;
                tr.lastEventUnixMs = e.timestampUnixMs;
                tr.elapsedMs = e.elapsedMs;
                inFlight[e.zoneId] = tr;
            }
            else if (e.kind == RingEventKind.step)
            {
                auto p = e.zoneId in inFlight;
                if (p is null)
                {
                    RingTraceSummary tr;
                    tr.zoneId = e.zoneId;
                    tr.subtreeHash = e.subtreeHash;
                    tr.title = e.zoneId;
                    tr.active = true;
                    tr.startedUnixMs = e.timestampUnixMs;
                    inFlight[e.zoneId] = tr;
                    p = e.zoneId in inFlight;
                }
                p.lastEventUnixMs = e.timestampUnixMs;
                if (e.elapsedMs > p.elapsedMs)
                    p.elapsedMs = e.elapsedMs;
                p.steps ~= LoadStep(e.zoneId ~ "." ~ to!string(p.steps.length), e.label,
                    e.stepState, e.elapsedMs, e.detail);
            }
            else if (e.kind == RingEventKind.finish || e.kind == RingEventKind.fail)
            {
                auto p = e.zoneId in inFlight;
                if (p !is null)
                {
                    p.active = false;
                    p.failed = (e.kind == RingEventKind.fail);
                    p.lastEventUnixMs = e.timestampUnixMs;
                    if (e.elapsedMs > p.elapsedMs)
                        p.elapsedMs = e.elapsedMs;
                    else if (e.timestampUnixMs > p.startedUnixMs)
                        p.elapsedMs = cast(uint)(e.timestampUnixMs - p.startedUnixMs);
                    snap.completedTraces ~= *p;
                    inFlight.remove(e.zoneId);
                }
            }
        }
        foreach (_, ref tr; inFlight)
            snap.activeTraces ~= tr;

        const ulong now = nowUnixMs > 0 ? nowUnixMs : currentUnixMs();
        if (snap.activeTraces.length > 0 && now > snap.uiHeartbeatMs)
        {
            const ulong diff = now - snap.uiHeartbeatMs;
            snap.uiStallMs = diff > uint.max ? uint.max : cast(uint) diff;
            snap.uiHung = snap.uiStallMs >= hangThresholdMs;
        }
    }
    catch (Exception)
    {
        snap.valid = false;
    }
    return snap;
}

// ---------------------------------------------------------------------------
// Redacted trace-bundle exporters (zero-dep .zip + optional .tar.zst)
// ---------------------------------------------------------------------------

private string jsonEscape(string s) @safe pure nothrow
{
    char[] o;
    o.reserve(s.length + 8);
    foreach (char c; s)
    {
        if (c == '\\') o ~= `\\`;
        else if (c == '"') o ~= `\"`;
        else if (c == '\n') o ~= `\n`;
        else if (c == '\r') o ~= `\r`;
        else if (c == '\t') o ~= `\t`;
        else if (cast(ubyte) c < 0x20) o ~= ' ';
        else o ~= c;
    }
    return o.idup;
}

private struct BundleFile
{
    string name;
    ubyte[] content;
}

private BundleFile[] buildRedactedBundleFiles(
    const ref SlowLoadIncident inc,
    const ref LoadMetricsStore store,
    const(LiveRingSnapshot)* liveSnap) @safe pure
{
    BundleFile[] files;

    // 1. incident.json
    string j = "{\n";
    j ~= "  \"appName\": \"" ~ jsonEscape(redactSensitiveText(inc.appName)) ~ "\",\n";
    j ~= "  \"zoneId\": \"" ~ jsonEscape(redactSensitiveText(inc.zoneId)) ~ "\",\n";
    j ~= "  \"title\": \"" ~ jsonEscape(redactSensitiveText(inc.title)) ~ "\",\n";
    j ~= "  \"subtreeHash\": \"" ~ jsonEscape(inc.subtreeHash) ~ "\",\n";
    j ~= "  \"anomalyKind\": \"" ~ anomalyKindName(inc.anomalyKind) ~ "\",\n";
    j ~= "  \"totalMs\": " ~ to!string(inc.totalMs) ~ ",\n";
    j ~= "  \"baselineMedianMs\": " ~ to!string(inc.baselineMedianMs) ~ ",\n";
    j ~= "  \"baselineP95Ms\": " ~ to!string(inc.baselineP95Ms) ~ ",\n";
    j ~= "  \"uiHung\": " ~ (inc.uiHung ? "true" : "false") ~ ",\n";
    j ~= "  \"timestampUnix\": " ~ to!string(inc.timestampUnix) ~ ",\n";
    j ~= "  \"reportUrl\": \"" ~ jsonEscape(redactSensitiveText(inc.reportUrl)) ~ "\",\n";
    j ~= "  \"summary\": \"" ~ jsonEscape(redactSensitiveText(inc.summary)) ~ "\",\n";
    j ~= "  \"steps\": [\n";
    foreach (i, ref st; inc.steps)
    {
        if (i > 0) j ~= ",\n";
        j ~= "    {\"label\": \"" ~ jsonEscape(redactSensitiveText(st.label))
            ~ "\", \"elapsedMs\": " ~ to!string(st.elapsedMs)
            ~ ", \"detail\": \"" ~ jsonEscape(redactSensitiveText(st.detail)) ~ "\"}";
    }
    j ~= "\n  ]\n}\n";
    files ~= BundleFile("incident.json", cast(ubyte[]) j.dup);

    // 2. load-metrics.kdl (redacted)
    const kdl = redactSensitiveText(formatLoadMetricsKdl(store));
    files ~= BundleFile("load-metrics.kdl", cast(ubyte[]) kdl.dup);

    // 3. steps.txt
    string txt = "Zone: " ~ redactSensitiveText(inc.title) ~ " (" ~ redactSensitiveText(inc.zoneId) ~ ")\n";
    txt ~= "Anomaly: " ~ anomalyKindName(inc.anomalyKind) ~ "\n";
    txt ~= "Elapsed: " ~ formatLoadElapsed(inc.totalMs) ~ "\n";
    if (inc.baselineMedianMs > 0)
        txt ~= "Baseline median: " ~ formatLoadElapsed(inc.baselineMedianMs) ~ "\n";
    txt ~= "\nSteps:\n";
    foreach (ref st; inc.steps)
    {
        txt ~= "  - [" ~ to!string(st.state) ~ "] " ~ redactSensitiveText(st.label)
            ~ " (" ~ formatLoadElapsed(st.elapsedMs) ~ ")";
        if (st.detail.length)
            txt ~= " :: " ~ redactSensitiveText(st.detail);
        txt ~= "\n";
    }
    files ~= BundleFile("steps.txt", cast(ubyte[]) txt.dup);

    // 4. Optional live-ring.json
    if (liveSnap !is null && liveSnap.valid)
    {
        string r = "{\n";
        r ~= "  \"pid\": " ~ to!string(liveSnap.pid) ~ ",\n";
        r ~= "  \"uiHung\": " ~ (liveSnap.uiHung ? "true" : "false") ~ ",\n";
        r ~= "  \"uiStallMs\": " ~ to!string(liveSnap.uiStallMs) ~ ",\n";
        r ~= "  \"activeCount\": " ~ to!string(liveSnap.activeTraces.length) ~ ",\n";
        r ~= "  \"eventCount\": " ~ to!string(liveSnap.events.length) ~ ",\n";
        r ~= "  \"events\": [\n";
        foreach (i, ref e; liveSnap.events)
        {
            if (i > 0) r ~= ",\n";
            r ~= "    {\"seq\": " ~ to!string(e.seq)
                ~ ", \"kind\": " ~ to!string(cast(ubyte) e.kind)
                ~ ", \"zoneId\": \"" ~ jsonEscape(redactSensitiveText(e.zoneId))
                ~ "\", \"label\": \"" ~ jsonEscape(redactSensitiveText(e.label))
                ~ "\", \"elapsedMs\": " ~ to!string(e.elapsedMs) ~ "}";
        }
        r ~= "\n  ]\n}\n";
        files ~= BundleFile("live-ring.json", cast(ubyte[]) r.dup);
    }

    // 5. manifest.txt (transparent listing + redaction notice)
    string man = "DUI Slow-Load Incident Bundle\n";
    man ~= "Redaction applied: home-directory usernames, URL credentials, Bearer/GitHub tokens.\n";
    man ~= "Files included:\n";
    foreach (ref f; files)
        man ~= "  - " ~ f.name ~ " (" ~ to!string(f.content.length) ~ " bytes)\n";
    man ~= "  - manifest.txt\n";
    files ~= BundleFile("manifest.txt", cast(ubyte[]) man.dup);

    return files;
}

/// Export a redacted, GitHub-Issues-compatible `.zip` trace bundle using zero-dep Phobos `std.zip`.
BundleExportResult exportLoadIncidentZip(
    const ref SlowLoadIncident inc,
    const ref LoadMetricsStore store,
    string outZipPath,
    const(LiveRingSnapshot)* liveSnap = null) @trusted nothrow
{
    BundleExportResult res;
    res.path = outZipPath;
    res.format = "zip";
    try
    {
        const dir = dirName(outZipPath);
        if (dir.length && !exists(dir))
            mkdirRecurse(dir);

        auto files = buildRedactedBundleFiles(inc, store, liveSnap);
        auto archive = new ZipArchive();
        foreach (ref f; files)
        {
            auto am = new ArchiveMember();
            am.name = f.name;
            am.compressionMethod = CompressionMethod.deflate;
            am.expandedData = f.content;
            archive.addMember(am);
            res.includedFiles ~= f.name;
        }
        auto raw = archive.build();
        write(outZipPath, raw);
        res.sizeBytes = raw.length;
        res.ok = true;
    }
    catch (Exception e)
    {
        res.error = e.msg;
    }
    return res;
}

private void writeOctal(ubyte[] hdr, size_t off, size_t len, ulong val) @safe @nogc pure nothrow
{
    size_t pos = len - 1;
    hdr[off + pos] = 0;
    if (pos == 0) return;
    pos--;
    hdr[off + pos] = ' ';
    if (pos == 0) return;
    ulong v = val;
    while (pos > 0)
    {
        pos--;
        hdr[off + pos] = cast(ubyte)('0' + (v & 7));
        v >>= 3;
    }
}

private ubyte[] buildUstarTar(const(BundleFile)[] files) @safe pure nothrow
{
    ubyte[] tar;
    foreach (ref f; files)
    {
        ubyte[512] hdr;
        const size_t nameLen = min(f.name.length, 100);
        foreach (i; 0 .. nameLen)
            hdr[i] = cast(ubyte) f.name[i];
        writeOctal(hdr[], 100, 8, 0x1A4); // 0644
        writeOctal(hdr[], 108, 8, 0);
        writeOctal(hdr[], 116, 8, 0);
        writeOctal(hdr[], 124, 12, f.content.length);
        writeOctal(hdr[], 136, 12, 0);
        foreach (i; 148 .. 156) hdr[i] = ' ';
        hdr[156] = '0';
        const ustring = "ustar";
        foreach (i; 0 .. ustring.length) hdr[257 + i] = cast(ubyte) ustring[i];
        hdr[263] = '0';
        hdr[264] = '0';
        uint chksum = 0;
        foreach (b; hdr) chksum += b;
        writeOctal(hdr[], 148, 7, chksum);
        hdr[155] = ' ';

        tar ~= hdr[];
        tar ~= f.content;
        const size_t pad = (512 - (f.content.length % 512)) % 512;
        if (pad > 0)
            tar.length = tar.length + pad;
    }
    tar.length = tar.length + 1024; // end-of-archive zero blocks
    return tar;
}

/// Export a redacted `.tar.zst` bundle by piping a POSIX ustar tar to `zstd -3` when `zstd` is on PATH.
BundleExportResult exportLoadIncidentTarZst(
    const ref SlowLoadIncident inc,
    const ref LoadMetricsStore store,
    string outTarZstPath,
    const(LiveRingSnapshot)* liveSnap = null) @trusted nothrow
{
    BundleExportResult res;
    res.path = outTarZstPath;
    res.format = "tar.zst";
    try
    {
        const dir = dirName(outTarZstPath);
        if (dir.length && !exists(dir))
            mkdirRecurse(dir);

        auto files = buildRedactedBundleFiles(inc, store, liveSnap);
        foreach (ref f; files)
            res.includedFiles ~= f.name;
        const tarPath = outTarZstPath ~ ".tar.tmp";
        scope (exit)
        {
            import std.exception : collectException;
            if (exists(tarPath))
                collectException(remove(tarPath));
        }
        write(tarPath, buildUstarTar(files));
        auto p = execute(["zstd", "-q", "-3", "-f", "-o", outTarZstPath, tarPath],
            null, Config.suppressConsole);
        if (p.status != 0 || !exists(outTarZstPath))
        {
            res.error = p.output.length ? p.output : "zstd unavailable or failed";
            return res;
        }
        auto raw = read(outTarZstPath);
        res.sizeBytes = raw.length;
        res.ok = true;
    }
    catch (Exception e)
    {
        res.error = e.msg;
    }
    return res;
}

/// Export a redacted trace bundle, choosing `.tar.zst` when `preferZstd` and `zstd` is available,
/// otherwise falling back cleanly to zero-dep `.zip`.
BundleExportResult exportLoadIncidentBundle(
    const ref SlowLoadIncident inc,
    const ref LoadMetricsStore store,
    string outPathWithoutExt,
    bool preferZstd = false,
    const(LiveRingSnapshot)* liveSnap = null) @trusted nothrow
{
    if (preferZstd)
    {
        auto z = exportLoadIncidentTarZst(inc, store, outPathWithoutExt ~ ".tar.zst", liveSnap);
        if (z.ok)
            return z;
    }
    return exportLoadIncidentZip(inc, store, outPathWithoutExt ~ ".zip", liveSnap);
}

// ---------------------------------------------------------------------------
// Unit tests
// ---------------------------------------------------------------------------

unittest
{
    // PII / credential / token redaction
    const dirty = `Error reading C:\Users\alice\AppData\sec.log and /home/bob/data `
        ~ `from https://alice:supersecret@github.com/acme/app.git `
        ~ `with Authorization: Bearer abc.def.123 and ghp_1234567890abcdef`;
    const clean = redactSensitiveText(dirty);
    assert(clean.indexOf("alice") < 0);
    assert(clean.indexOf("bob") < 0);
    assert(clean.indexOf("supersecret") < 0);
    assert(clean.indexOf("abc.def.123") < 0);
    assert(clean.indexOf("1234567890abcdef") < 0);
    assert(clean.indexOf("<redacted>") >= 0);
}

unittest
{
    // Real mmap ring buffer write + concurrent snapshot read + UI hang detection + cleanup
    import std.file : tempDir;
    const testDir = buildPath(tempDir, "dui_ring_test_" ~ to!string(thisProcessID));
    scope (exit)
    {
        import std.exception : collectException;
        import std.file : rmdirRecurse;
        if (exists(testDir))
            collectException(rmdirRecurse(testDir));
    }

    LiveFlightRecorder rec;
    auto vcs = parseGitConfigVcsMetadata("[remote \"origin\"]\nurl = https://github.com/acme/sec-ui.git\n");
    assert(rec.open("sec-ui", vcs, testDir, 424242));
    rec.pulseUiHeartbeat(10_000);
    rec.writeEvent(RingEventKind.begin, "history", "abc123", "Protection History", LoadStepState.active, 0, "", 10_050);
    rec.writeEvent(RingEventKind.step, "history", "abc123", "Querying C:\\Users\\alice\\events.evtx",
        LoadStepState.active, 450, "", 10_500);
    rec.flush();

    // Concurrent read while mmap writer is still open!
    auto snapAlive = readLiveRingSnapshot(rec.path, 10_800, 3000);
    assert(snapAlive.valid);
    assert(snapAlive.pid == 424242);
    assert(snapAlive.activeTraces.length == 1);
    assert(!snapAlive.uiHung);
    assert(snapAlive.activeTraces[0].steps[0].label.indexOf("alice") < 0);

    // Simulated stalled UI heartbeat (> 3000ms while trace is active) -> uiHung == true!
    auto snapHung = readLiveRingSnapshot(rec.path, 15_000, 3000);
    assert(snapHung.uiHung);
    assert(snapHung.uiStallMs == 5000);

    // Simulate hard crash (close WITHOUT removing file) -> snapshot still recovers final trace!
    const savedPath = rec.path;
    rec.close(false);
    assert(exists(savedPath));
    auto snapAfterCrash = readLiveRingSnapshot(savedPath, 16_000, 3000);
    assert(snapAfterCrash.valid && snapAfterCrash.activeTraces.length == 1);

    // Export redacted .zip bundle and round-trip verify with std.zip!
    SlowLoadIncident inc;
    inc.appName = "sec-ui";
    inc.zoneId = "history";
    inc.title = "Protection History";
    inc.subtreeHash = "abc123";
    inc.anomalyKind = AnomalyKind.uiHang;
    inc.totalMs = 5000;
    inc.baselineMedianMs = 40;
    inc.reportUrl = "https://github.com/acme/sec-ui/issues";
    inc.steps = [LoadStep("s1", "Read C:\\Users\\alice\\log.txt", LoadStepState.done, 5000)];
    LoadMetricsStore store;
    store.appName = "sec-ui";

    const zipPath = buildPath(testDir, "incident.zip");
    auto exp = exportLoadIncidentZip(inc, store, zipPath, &snapAfterCrash);
    assert(exp.ok && exp.sizeBytes > 0 && exists(zipPath));

    auto zf = new ZipArchive(read(zipPath));
    assert("incident.json" in zf.directory);
    assert("manifest.txt" in zf.directory);
    assert("live-ring.json" in zf.directory);
    const incJson = cast(string) zf.expand(zf.directory["incident.json"]);
    assert(incJson.indexOf("alice") < 0);
    assert(incJson.indexOf("ui-hang") >= 0);
}
