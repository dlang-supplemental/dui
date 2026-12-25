/// Local-only, zero-network, Docker-safe version registry and cross-launcher for `dui-demo` and `dui-designer`.
///
/// Discovery sources (in priority order, strictly offline):
/// 1. Sibling binary next to the current executable (`bundled` / `current`)
/// 2. `$DUI_DEMO_PATHS` environment variable (OS path-list of executables or version directories)
/// 3. Drop-in per-version `.kdl` manifests under `$DUI_DEMO_REGISTRY_DIR` or platform data dir
/// 4. Passive read-only scan of `<exeDir>/versions/*/` and DUB package caches
///
/// Cross-OS bind-mount safety: every manifest records `platform "<os>-<arch>"` and skips entries
/// that do not match the running host or whose executable path does not exist in this mount namespace.
/// Read-only containers / CI: registration is strictly best-effort (`nothrow`) and respects `DUI_NO_REGISTER=1`
/// and `CI=true`.
module dui.window.demo_registry;

import std.algorithm : sort;
import std.conv : to;
import std.file : copy, dirEntries, exists, isDir, mkdirRecurse, readText, remove, rename, SpanMode, thisExePath, write;
import std.path : baseName, buildNormalizedPath, buildPath, dirName, pathSeparator;
import std.process : Config, environment, spawnProcess;
import std.string : indexOf, lastIndexOf, replace, split, splitLines, startsWith, strip, toLower;

/// One discovered local `dui-demo` installation.
struct RegisteredDemoVersion
{
    string version_;
    string duiVersion_;
    string platform;
    string exePath;
    bool supportsDeepLinks = true;
    string source = "installed"; /// "current" | "bundled" | "installed" | "snapshot" | "env" | "dub-cache"
}

/// Canonical `<os>-<arch>` platform triplet for the running binary.
string currentDuiPlatformTriplet() @safe pure nothrow
{
    version (Windows)
        enum string os = "windows";
    else version (OSX)
        enum string os = "macos";
    else version (linux)
        enum string os = "linux";
    else version (FreeBSD)
        enum string os = "freebsd";
    else
        enum string os = "unknown";

    version (X86_64)
        enum string arch = "x64";
    else version (AArch64)
        enum string arch = "arm64";
    else version (X86)
        enum string arch = "x86";
    else
        enum string arch = "unknown";

    return os ~ "-" ~ arch;
}

/// Platform-appropriate executable filename for `dui-demo`.
string duiDemoExeName() @safe pure nothrow
{
    version (Windows)
        return "dui-demo.exe";
    else
        return "dui-demo";
}

/// Platform-appropriate executable filename for `dui-designer`.
string duiDesignerExeName() @safe pure nothrow
{
    version (Windows)
        return "dui-designer.exe";
    else
        return "dui-designer";
}

/// Directory storing drop-in `<version>.kdl` manifests and optional binary snapshots.
/// Honors `$DUI_DEMO_REGISTRY_DIR` override for Docker/sandbox/isolated testing.
string duiDemoRegistryDir() @trusted nothrow
{
    try
    {
        auto overrideDir = environment.get("DUI_DEMO_REGISTRY_DIR", "").strip;
        if (overrideDir.length)
            return overrideDir;

        version (Windows)
        {
            auto base = environment.get("LOCALAPPDATA", "");
            if (!base.length)
                base = environment.get("USERPROFILE", ".");
            return buildPath(base, "dlang-supplemental", "dui-demo", "versions");
        }
        else
        {
            auto xdg = environment.get("XDG_DATA_HOME", "");
            if (!xdg.length)
                xdg = buildPath(environment.get("HOME", "."), ".local", "share");
            return buildPath(xdg, "dlang-supplemental", "dui-demo", "versions");
        }
    }
    catch (Exception)
    {
        return "";
    }
}

/// Shared fonts directory adjacent to `duiDemoRegistryDir()` so ~1.6 MB snapshotted
/// `dui-demo` binaries share `GoogleSans.ttf` / `GoogleSans-Italic.ttf` without duplicating 10 MB per version.
string duiDemoSharedFontsDir() @trusted nothrow
{
    try
    {
        const reg = duiDemoRegistryDir();
        if (!reg.length)
            return "";
        return buildPath(dirName(reg), "fonts");
    }
    catch (Exception)
    {
        return "";
    }
}

/// Returns `true` when automatic self-registration is disabled (`DUI_NO_REGISTER=1` or `CI=true`).
bool isDemoRegistrationDisabled() @trusted nothrow
{
    try
    {
        const noReg = environment.get("DUI_NO_REGISTER", "").strip.toLower;
        if (noReg == "1" || noReg == "true" || noReg == "yes")
            return true;
        const ci = environment.get("CI", "").strip.toLower;
        if (ci == "1" || ci == "true")
            return true;
        return false;
    }
    catch (Exception)
    {
        return true;
    }
}

private string escapeKdlStr(string s) @safe pure
{
    char[] outBuf;
    outBuf.reserve(s.length + 4);
    foreach (ch; s)
    {
        if (ch == '\\')
            outBuf ~= `\\`;
        else if (ch == '"')
            outBuf ~= `\"`;
        else
            outBuf ~= ch;
    }
    return outBuf.idup;
}

private string unescapeKdlStr(string s) @safe pure
{
    auto t = s.strip;
    if (t.length >= 2 && t[0] == '"' && t[$ - 1] == '"')
        t = t[1 .. $ - 1];
    char[] outBuf;
    outBuf.reserve(t.length);
    for (size_t i = 0; i < t.length; i++)
    {
        if (t[i] == '\\' && i + 1 < t.length)
        {
            const n = t[i + 1];
            if (n == '\\' || n == '"')
            {
                outBuf ~= n;
                i++;
                continue;
            }
        }
        outBuf ~= t[i];
    }
    return outBuf.idup;
}

private string sanitizeVersionFileKey(string ver) @safe pure
{
    char[] outBuf;
    outBuf.reserve(ver.length);
    foreach (ch; ver.strip)
    {
        if ((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')
            || ch == '.' || ch == '-' || ch == '+')
            outBuf ~= ch;
        else
            outBuf ~= '_';
    }
    return outBuf.length ? outBuf.idup : "unknown";
}

/// Serialize one manifest to KDL text.
string formatDemoManifestKdl(const ref RegisteredDemoVersion v) @safe pure
{
    return "version \"" ~ escapeKdlStr(v.version_) ~ "\"\n"
        ~ "dui-version \"" ~ escapeKdlStr(v.duiVersion_.length ? v.duiVersion_ : v.version_) ~ "\"\n"
        ~ "platform \"" ~ escapeKdlStr(v.platform.length ? v.platform : currentDuiPlatformTriplet()) ~ "\"\n"
        ~ "exe \"" ~ escapeKdlStr(v.exePath) ~ "\"\n"
        ~ "deep-links " ~ (v.supportsDeepLinks ? "#true" : "#false") ~ "\n"
        ~ "source \"" ~ escapeKdlStr(v.source.length ? v.source : "installed") ~ "\"\n";
}

/// Parse one drop-in `.kdl` manifest file contents into `RegisteredDemoVersion`.
bool parseDemoManifestKdl(string text, ref RegisteredDemoVersion outVer) @safe pure
{
    RegisteredDemoVersion v;
    v.supportsDeepLinks = true;
    foreach (rawLine; text.splitLines)
    {
        auto line = rawLine.strip;
        if (!line.length || line.startsWith("//") || line.startsWith("#"))
            continue;
        const sp = line.indexOf(' ');
        if (sp <= 0)
            continue;
        const key = line[0 .. sp].strip.toLower;
        const val = line[sp + 1 .. $].strip;
        switch (key)
        {
        case "version":
            v.version_ = unescapeKdlStr(val);
            break;
        case "dui-version":
            v.duiVersion_ = unescapeKdlStr(val);
            break;
        case "platform":
            v.platform = unescapeKdlStr(val);
            break;
        case "exe":
            v.exePath = unescapeKdlStr(val);
            break;
        case "deep-links":
            const lv = val.toLower;
            v.supportsDeepLinks = (lv == "#true" || lv == "true" || lv == "1");
            break;
        case "source":
            v.source = unescapeKdlStr(val);
            break;
        default:
            break;
        }
    }
    if (!v.version_.length || !v.exePath.length)
        return false;
    if (!v.duiVersion_.length)
        v.duiVersion_ = v.version_;
    outVer = v;
    return true;
}

/// Register a local `dui-demo` build inside the drop-in version registry.
/// Strictly best-effort (`nothrow`): silently returns `false` on read-only containers or when
/// `DUI_NO_REGISTER=1` (or `CI=true` unless `force = true`).
/// When `createSnapshot = true`, caches the binary under `<registryDir>/<ver>/` and copies
/// sibling Google Sans font assets once into `duiDemoSharedFontsDir()` so future upgrades keep
/// prior versions runnable offline.
bool registerLocalDemoVersion(string version_, string exePath, bool supportsDeepLinks = true,
    string source = "installed", bool createSnapshot = false, bool force = false) @trusted nothrow
{
    try
    {
        const noReg = environment.get("DUI_NO_REGISTER", "").strip.toLower;
        if (noReg == "1" || noReg == "true" || noReg == "yes")
            return false;
        if (!force && isDemoRegistrationDisabled())
            return false;

        if (!version_.length || !exePath.length || !exists(exePath))
            return false;

        const regDir = duiDemoRegistryDir();
        if (!regDir.length)
            return false;
        if (!exists(regDir))
            mkdirRecurse(regDir);

        string targetExe = buildNormalizedPath(exePath);
        string effSource = source;

        if (createSnapshot)
        {
            const snapDir = buildPath(regDir, sanitizeVersionFileKey(version_));
            if (!exists(snapDir))
                mkdirRecurse(snapDir);
            const snapExe = buildPath(snapDir, duiDemoExeName());
            if (buildNormalizedPath(snapExe) != targetExe)
                copy(targetExe, snapExe);
            targetExe = snapExe;
            effSource = "snapshot";

            // Share bundled Google Sans assets once across all snapshots.
            const sharedFonts = duiDemoSharedFontsDir();
            if (sharedFonts.length)
            {
                if (!exists(sharedFonts))
                    mkdirRecurse(sharedFonts);
                const srcDir = dirName(buildNormalizedPath(exePath));
                foreach (fname; ["GoogleSans.ttf", "GoogleSans-Italic.ttf", "OFL.txt"])
                {
                    const dst = buildPath(sharedFonts, fname);
                    if (exists(dst))
                        continue;
                    foreach (cand; [buildPath(srcDir, fname), buildPath(srcDir, "assets", "fonts", fname)])
                    {
                        if (exists(cand))
                        {
                            copy(cand, dst);
                            break;
                        }
                    }
                }
            }
        }

        RegisteredDemoVersion entry;
        entry.version_ = version_;
        entry.duiVersion_ = version_;
        entry.platform = currentDuiPlatformTriplet();
        entry.exePath = targetExe;
        entry.supportsDeepLinks = supportsDeepLinks;
        entry.source = effSource;

        const key = sanitizeVersionFileKey(version_);
        const finalPath = buildPath(regDir, key ~ ".kdl");
        const tmpPath = buildPath(regDir, key ~ ".kdl.tmp");
        write(tmpPath, formatDemoManifestKdl(entry));
        rename(tmpPath, finalPath);
        return true;
    }
    catch (Exception)
    {
        return false;
    }
}

/// Compare SemVer strings `a` and `b` descending (`true` if `a` should sort before `b`).
private int compareSemVerDesc(string a, string b) @safe pure nothrow
{
    static int[3] parseTriple(string s) @safe pure nothrow
    {
        int[3] r = [0, 0, 0];
        auto t = s.strip;
        if (t.length && (t[0] == 'v' || t[0] == 'V'))
            t = t[1 .. $];
        size_t part = 0;
        bool started = false;
        foreach (ch; t)
        {
            if (ch == '.')
            {
                part++;
                if (part >= 3)
                    break;
                started = false;
            }
            else if (ch >= '0' && ch <= '9')
            {
                r[part] = r[part] * 10 + (ch - '0');
                started = true;
            }
            else if (started || ch == '-' || ch == '+')
            {
                break;
            }
        }
        return r;
    }

    const pa = parseTriple(a);
    const pb = parseTriple(b);
    foreach (i; 0 .. 3)
    {
        if (pa[i] != pb[i])
            return pb[i] - pa[i];
    }
    if (a < b) return 1;
    if (a > b) return -1;
    return 0;
}

private int sourcePriority(string src) @safe pure nothrow
{
    switch (src)
    {
    case "current":   return 100;
    case "bundled":   return 90;
    case "installed": return 80;
    case "snapshot":  return 70;
    case "env":       return 60;
    case "dub-cache": return 40;
    default:          return 50;
    }
}

private bool supportsDeepLinksSemVer(string ver) @safe pure nothrow
{
    // Deep-link CLI flags (--section, --anchor, --theme) shipped in dui 0.7.0.
    return compareSemVerDesc(ver, "0.7.0") <= 0;
}

private ptrdiff_t findLastSlash(string s) @safe @nogc pure nothrow
{
    for (ptrdiff_t i = cast(ptrdiff_t) s.length - 1; i >= 0; i--)
    {
        if (s[i] == '/' || s[i] == '\\')
            return i;
    }
    return -1;
}

private string extractVersionFromPath(string p) @safe pure nothrow
{
    const slash = findLastSlash(p);
    if (slash > 0)
    {
        const parent = p[0 .. slash];
        const slash2 = findLastSlash(parent);
        string seg = slash2 >= 0 ? parent[slash2 + 1 .. $] : parent;
        if (seg.startsWith("dui-"))
            seg = seg[4 .. $];
        if (seg.length && ((seg[0] >= '0' && seg[0] <= '9') || (seg[0] == 'v' && seg.length > 1 && seg[1] >= '0' && seg[1] <= '9')))
            return seg.startsWith("v") ? seg[1 .. $] : seg;
    }
    return "";
}

/// Discover all runnable local `dui-demo` versions across all 4 offline sources.
/// Never touches the network and skips stale or cross-OS entries safely.
RegisteredDemoVersion[] discoverLocalDemoVersions(string currentVersion = "", string extraSiblingDir = null) @trusted nothrow
{
    RegisteredDemoVersion[string] byVer;
    const hostPlat = currentDuiPlatformTriplet();
    const exeName = duiDemoExeName();

    void consider(RegisteredDemoVersion cand) @trusted nothrow
    {
        if (!cand.version_.length || !cand.exePath.length)
            return;
        if (cand.platform.length && cand.platform != hostPlat)
            return;
        try
        {
            if (!exists(cand.exePath) || isDir(cand.exePath))
                return;
        }
        catch (Exception)
        {
            return;
        }
        if (auto existing = cand.version_ in byVer)
        {
            if (sourcePriority(cand.source) <= sourcePriority(existing.source))
                return;
        }
        byVer[cand.version_] = cand;
    }

    try
    {
        const selfExe = buildNormalizedPath(thisExePath());
        const selfDir = dirName(selfExe);
        const selfBase = baseName(selfExe).toLower;

        // 1. Current / sibling binary
        if (selfBase == exeName.toLower && currentVersion.length)
        {
            consider(RegisteredDemoVersion(currentVersion, currentVersion, hostPlat, selfExe,
                supportsDeepLinksSemVer(currentVersion), "current"));
        }
        foreach (sibDir; [extraSiblingDir, selfDir])
        {
            if (!sibDir.length)
                continue;
            const sibExe = buildPath(sibDir, exeName);
            if (exists(sibExe) && !isDir(sibExe))
            {
                const ver = (selfBase == exeName.toLower && currentVersion.length)
                    ? currentVersion
                    : (currentVersion.length ? currentVersion : "bundled");
                consider(RegisteredDemoVersion(ver, ver, hostPlat, buildNormalizedPath(sibExe), true,
                    selfBase == exeName.toLower ? "current" : "bundled"));
            }
            // Portable side-by-side `<dir>/versions/<ver>/dui-demo(.exe)`
            const portVers = buildPath(sibDir, "versions");
            if (exists(portVers) && isDir(portVers))
            {
                foreach (entry; dirEntries(portVers, SpanMode.shallow))
                {
                    if (!entry.isDir)
                        continue;
                    const candExe = buildPath(entry.name, exeName);
                    if (exists(candExe) && !isDir(candExe))
                    {
                        const v = baseName(entry.name);
                        consider(RegisteredDemoVersion(v, v, hostPlat, buildNormalizedPath(candExe),
                            supportsDeepLinksSemVer(v), "snapshot"));
                    }
                }
            }
        }

        // 2. `$DUI_DEMO_PATHS` environment variable (OS path-list)
        const envPaths = environment.get("DUI_DEMO_PATHS", "").strip;
        if (envPaths.length)
        {
            foreach (rawItem; envPaths.split(pathSeparator))
            {
                const item = rawItem.strip;
                if (!item.length || !exists(item))
                    continue;
                if (!isDir(item))
                {
                    auto v = extractVersionFromPath(item);
                    if (!v.length) v = "env";
                    consider(RegisteredDemoVersion(v, v, hostPlat, buildNormalizedPath(item),
                        supportsDeepLinksSemVer(v), "env"));
                }
                else
                {
                    const direct = buildPath(item, exeName);
                    if (exists(direct) && !isDir(direct))
                    {
                        auto v = extractVersionFromPath(direct);
                        if (!v.length) v = baseName(item);
                        consider(RegisteredDemoVersion(v, v, hostPlat, buildNormalizedPath(direct),
                            supportsDeepLinksSemVer(v), "env"));
                    }
                    else
                    {
                        foreach (sub; dirEntries(item, SpanMode.shallow))
                        {
                            if (!sub.isDir) continue;
                            const subExe = buildPath(sub.name, exeName);
                            if (exists(subExe) && !isDir(subExe))
                            {
                                const v = baseName(sub.name);
                                consider(RegisteredDemoVersion(v, v, hostPlat, buildNormalizedPath(subExe),
                                    supportsDeepLinksSemVer(v), "env"));
                            }
                        }
                    }
                }
            }
        }

        // 3. Drop-in `.kdl` manifests under `duiDemoRegistryDir()`
        const regDir = duiDemoRegistryDir();
        if (regDir.length && exists(regDir) && isDir(regDir))
        {
            foreach (entry; dirEntries(regDir, "*.kdl", SpanMode.shallow))
            {
                if (!entry.isFile)
                    continue;
                RegisteredDemoVersion parsed;
                if (parseDemoManifestKdl(readText(entry.name), parsed))
                    consider(parsed);
            }
        }

        // 4. Passive DUB package cache scan (read-only)
        string[] dubBases;
        const dubHome = environment.get("DUB_HOME", "").strip;
        if (dubHome.length)
            dubBases ~= buildPath(dubHome, "packages", "dui");
        version (Windows)
        {
            const lad = environment.get("LOCALAPPDATA", "");
            if (lad.length)
                dubBases ~= buildPath(lad, "dub", "packages", "dui");
        }
        else
        {
            const home = environment.get("HOME", "");
            if (home.length)
                dubBases ~= buildPath(home, ".dub", "packages", "dui");
        }
        foreach (db; dubBases)
        {
            if (!exists(db) || !isDir(db))
                continue;
            foreach (verDir; dirEntries(db, SpanMode.shallow))
            {
                if (!verDir.isDir)
                    continue;
                const candExe = buildPath(verDir.name, "dui", "demo", exeName);
                const candExeAlt = buildPath(verDir.name, "demo", exeName);
                const chosen = exists(candExe) ? candExe : (exists(candExeAlt) ? candExeAlt : "");
                if (chosen.length)
                {
                    const v = baseName(verDir.name);
                    consider(RegisteredDemoVersion(v, v, hostPlat, buildNormalizedPath(chosen),
                        supportsDeepLinksSemVer(v), "dub-cache"));
                }
            }
        }
    }
    catch (Exception)
    {
    }

    RegisteredDemoVersion[] list;
    foreach (ref v; byVer.byValue)
        list ~= v;
    list.sort!((a, b) => compareSemVerDesc(a.version_, b.version_) < 0);
    return list;
}

private string cleanSemVerConstraint(string raw) @safe pure nothrow
{
    auto t = raw.strip;
    while (t.length && (t[0] == '~' || t[0] == '>' || t[0] == '=' || t[0] == '<' || t[0] == '^' || t[0] == 'v' || t[0] == 'V'))
        t = t[1 .. $];
    return t.strip;
}

/// Walk up to 6 parent directories from `fileOrDirPath` inspecting `dub.selections.json`,
/// `dub.sdl`, or `dub.json` to detect a project-pinned `dui` version.
string detectProjectPinnedDuiVersion(string fileOrDirPath) @trusted nothrow
{
    if (!fileOrDirPath.length)
        return "";
    try
    {
        import std.json : JSONType, parseJSON;

        string dir = buildNormalizedPath(fileOrDirPath);
        if (exists(dir) && !isDir(dir))
            dir = dirName(dir);

        foreach (_; 0 .. 6)
        {
            const selPath = buildPath(dir, "dub.selections.json");
            if (exists(selPath))
            {
                auto j = parseJSON(readText(selPath));
                if (j.type == JSONType.object)
                {
                    if (auto vers = "versions" in j.object)
                    {
                        if (vers.type == JSONType.object)
                        {
                            if (auto dv = "dui" in vers.object)
                            {
                                if (dv.type == JSONType.string)
                                    return cleanSemVerConstraint(dv.str);
                            }
                        }
                    }
                }
            }

            const sdlPath = buildPath(dir, "dub.sdl");
            if (exists(sdlPath))
            {
                foreach (rawLine; readText(sdlPath).splitLines)
                {
                    auto line = rawLine.strip;
                    if (line.startsWith(`dependency "dui"`) && line.indexOf("version=") >= 0)
                    {
                        const idx = line.indexOf("version=");
                        auto rest = line[idx + 8 .. $].strip;
                        if (rest.startsWith(`"`))
                        {
                            const endQ = rest[1 .. $].indexOf('"');
                            if (endQ >= 0)
                                return cleanSemVerConstraint(rest[1 .. 1 + endQ]);
                        }
                    }
                }
            }

            const parent = dirName(dir);
            if (parent == dir)
                break;
            dir = parent;
        }
    }
    catch (Exception)
    {
    }
    return "";
}

/// Spawn a discovered local `dui-demo` version detached with optional deep-link CLI flags.
/// Flags are automatically omitted when `target.supportsDeepLinks` is `false` (pre-`0.7.0` builds).
bool launchDemoVersion(const ref RegisteredDemoVersion target, string section = "",
    string anchor = "", string theme = "", bool noSplash = false) @trusted nothrow
{
    if (!target.exePath.length)
        return false;
    try
    {
        if (!exists(target.exePath))
            return false;
        string[] args = [target.exePath];
        if (target.supportsDeepLinks)
        {
            if (section.length)
                args ~= "--section=" ~ section;
            if (anchor.length)
                args ~= "--anchor=" ~ anchor;
            if (theme == "light" || theme == "dark")
                args ~= "--theme=" ~ theme;
            if (noSplash)
                args ~= "--no-splash";
        }
        spawnProcess(args, null, Config.suppressConsole | Config.detached);
        return true;
    }
    catch (Exception)
    {
        return false;
    }
}

/// Locate a local `dui-designer` executable next to the running binary or on `PATH`.
string findLocalDuiDesignerExe(string extraSiblingDir = null) @trusted nothrow
{
    try
    {
        const name = duiDesignerExeName();
        const selfDir = dirName(buildNormalizedPath(thisExePath()));
        foreach (d; [extraSiblingDir, selfDir])
        {
            if (!d.length) continue;
            const cand = buildPath(d, name);
            if (exists(cand) && !isDir(cand))
                return buildNormalizedPath(cand);
        }
        // Check PATH
        const pEnv = environment.get("PATH", "");
        foreach (raw; pEnv.split(pathSeparator))
        {
            const d = raw.strip;
            if (!d.length) continue;
            const cand = buildPath(d, name);
            if (exists(cand) && !isDir(cand))
                return buildNormalizedPath(cand);
        }
    }
    catch (Exception)
    {
    }
    return "";
}

/// Spawn local `dui-designer` detached (optionally opening a design/source file).
bool launchDuiDesigner(string openPath = "", string extraSiblingDir = null) @trusted nothrow
{
    const exe = findLocalDuiDesignerExe(extraSiblingDir);
    if (!exe.length)
        return false;
    try
    {
        string[] args = [exe];
        if (openPath.length)
            args ~= "--open=" ~ openPath;
        spawnProcess(args, null, Config.suppressConsole | Config.detached);
        return true;
    }
    catch (Exception)
    {
        return false;
    }
}

unittest
{
    import std.file : rmdirRecurse, tempDir;

    const tmpRoot = buildPath(tempDir(), "dui-demo-registry-test");
    if (exists(tmpRoot))
        rmdirRecurse(tmpRoot);
    mkdirRecurse(tmpRoot);
    scope (exit)
    {
        environment.remove("DUI_DEMO_REGISTRY_DIR");
        environment.remove("DUI_DEMO_PATHS");
        environment.remove("DUI_NO_REGISTER");
        if (exists(tmpRoot))
            rmdirRecurse(tmpRoot);
    }

    const regDir = buildPath(tmpRoot, "versions");
    environment["DUI_DEMO_REGISTRY_DIR"] = regDir;

    // KDL round-trip
    RegisteredDemoVersion v;
    v.version_ = "0.7.0";
    v.duiVersion_ = "0.7.0";
    v.platform = currentDuiPlatformTriplet();
    v.exePath = buildPath(tmpRoot, duiDemoExeName());
    v.supportsDeepLinks = true;
    v.source = "installed";
    RegisteredDemoVersion parsed;
    assert(parseDemoManifestKdl(formatDemoManifestKdl(v), parsed));
    assert(parsed.version_ == "0.7.0" && parsed.platform == v.platform && parsed.supportsDeepLinks);

    // Fake exe files for discovery
    write(v.exePath, "fake");
    const oldExe = buildPath(tmpRoot, "0.6.2", duiDemoExeName());
    mkdirRecurse(dirName(oldExe));
    write(oldExe, "fake-old");

    // Opt-out via DUI_NO_REGISTER=1
    environment["DUI_NO_REGISTER"] = "1";
    assert(!registerLocalDemoVersion("0.7.0", v.exePath, true, "installed", false, true));
    environment.remove("DUI_NO_REGISTER");

    // Register current platform + mismatched OS platform + stale missing exe
    assert(registerLocalDemoVersion("0.7.0", v.exePath, true, "installed", false, true));
    write(buildPath(regDir, "0.5.0-foreign.kdl"),
        "version \"0.5.0\"\nplatform \"plan9-mips\"\nexe \"" ~ escapeKdlStr(v.exePath) ~ "\"\n");
    write(buildPath(regDir, "0.4.0-stale.kdl"),
        "version \"0.4.0\"\nplatform \"" ~ currentDuiPlatformTriplet() ~ "\"\nexe \"" ~ escapeKdlStr(buildPath(tmpRoot, "missing.exe")) ~ "\"\n");

    // Add via DUI_DEMO_PATHS
    environment["DUI_DEMO_PATHS"] = oldExe;
    auto list = discoverLocalDemoVersions();
    assert(list.length >= 2);
    // SemVer descending: 0.7.0 before 0.6.2
    size_t idx070 = size_t.max, idx062 = size_t.max;
    foreach (i, ref item; list)
    {
        assert(item.version_ != "0.5.0", "Foreign platform manifest must be skipped");
        assert(item.version_ != "0.4.0", "Stale missing exe manifest must be skipped");
        if (item.version_ == "0.7.0") idx070 = i;
        if (item.version_ == "0.6.2") idx062 = i;
    }
    assert(idx070 != size_t.max && idx062 != size_t.max && idx070 < idx062);

    // Project pinned version detection via dub.selections.json
    const projDir = buildPath(tmpRoot, "proj", "nested");
    mkdirRecurse(projDir);
    write(buildPath(tmpRoot, "proj", "dub.selections.json"),
        `{"fileVersion": 1, "versions": {"dui": "0.6.2", "dew": "0.1.25"}}`);
    assert(detectProjectPinnedDuiVersion(projDir) == "0.6.2");
}
