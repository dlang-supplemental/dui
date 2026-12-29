/// Runtime load-time telemetry, VCS repo sanitization, dependency-graph invalidation,
/// and KDL persistence for contextualized slow-load screens in DUI applications.
///
/// This module is a pure leaf core (zero `dui.*` or `dew` imports) and keeps its parser,
/// hasher, VCS sanitizer, and graph reconciler CTFE-compatible so the compiler can evaluate
/// prior runtime logs at build time via `dui.load_introspect`.
module dui.load_metrics;

import core.sync.mutex : Mutex;
import core.time : MonoTime;
import std.algorithm : clamp, max, min, sort;
import std.conv : to;
import std.datetime.systime : Clock;
import std.file : exists, mkdirRecurse, readText, rename, write;
import std.path : buildNormalizedPath, buildPath, dirName;
import std.process : environment;
import std.string : indexOf, lastIndexOf, splitLines, startsWith, strip;

/// Execution state for one concise loading step line.
enum LoadStepState : ubyte
{
    pending,
    active,
    done,
    failed,
}

/// Visual scope of a contextual loading screen.
enum LoadingScope : ubyte
{
    /// Centered over the page's non-static data zone as a whole.
    dataZone,
    /// Scoped tightly inside one component/microservice data slot.
    componentSlot,
}

/// One concise step line displayed inside a contextual loading screen.
struct LoadStep
{
    string id;
    string label;
    LoadStepState state = LoadStepState.pending;
    uint elapsedMs;
    string detail;
}

/// One node in a component/step trace or call dependency graph.
struct LoadDepNode
{
    string id;
    string parentId;
    string label;
    string sourceFile;
    uint sourceLine;
    /// Structural hash of this function/step's own body/signature (FNV-1a 64-bit hex).
    string bodyHash;
    /// Direct descendant step/function IDs called or depended upon by this node.
    string[] callees;

    LoadDepNode dup() const @safe pure nothrow
    {
        return LoadDepNode(id, parentId, label, sourceFile, sourceLine, bodyHash, callees.dup);
    }
}

/// One recorded runtime load trace sample.
struct LoadTraceSample
{
    string zoneId;
    ulong timestampUnix;
    uint totalMs;
    string subtreeHash;
    LoadStep[] steps;
    bool completed = true;
    string errorText;
}

/// Persistent rolling load-time statistics for one data zone or component slot.
struct ComponentLoadStats
{
    string zoneId;
    string label;
    /// Combined Merkle-like hash over this node and all transitive descendants.
    string subtreeHash;
    /// Non-empty when prior metrics were invalidated because this node or a descendant changed.
    string lastInvalidatedFrom;
    /// True after a dependency-graph change reset old metrics until fresh samples arrive.
    bool needsRemeasure;
    /// True when the developer authored explicit contextual loading steps/UI for this zone.
    bool hasExplicitLoader;
    uint sampleCount;
    uint slowCount;
    uint lastMs;
    uint meanMs;
    uint p95Ms;
    uint maxMs;
    /// Rolling window of recent durations (ms) for p95 computation.
    uint[] recentDurationsMs;
    /// Concise step labels captured from the most recent trace.
    string[] lastStepLabels;

    ComponentLoadStats dup() const @safe pure nothrow
    {
        return ComponentLoadStats(
            zoneId, label, subtreeHash, lastInvalidatedFrom,
            needsRemeasure, hasExplicitLoader, sampleCount, slowCount,
            lastMs, meanMs, p95Ms, maxMs,
            recentDurationsMs.dup, lastStepLabels.dup
        );
    }
}

/// Policy controlling delayed loading display, slow-load detection, auto-warnings, and VCS links.
struct SlowLoadPolicy
{
    /// Delay before showing the contextual loader on an unknown zone so fast loads never flash.
    uint delayShowMs = 250;
    /// Duration threshold (ms) at which a zone is considered slow enough to feel frozen.
    uint slowThresholdMs = 1000;
    /// Minimum recorded runs before DUI treats repeated slowness as an established performance problem.
    uint minSamples = 3;
    /// Automatically insert a contextual loading screen with warning when slowness goes unaddressed.
    bool autoInsertWhenUnaddressed = true;
    /// Allow compile-time/runtime embedding of sanitized VCS repository URLs (no credentials/tokens).
    bool allowVcsMetadata = true;
    /// Rolling window size stored per zone.
    uint maxRecentSamples = 20;
    /// Maximum concise step lines shown simultaneously inside the loading screen.
    uint maxVisibleSteps = 5;
}

/// Sanitized VCS repository metadata safe to show to end users.
struct VcsRepoMetadata
{
    string repoUrl;
    string issuesUrl;
    string hostKind = "none"; /// "github" | "gitlab" | "codeberg" | "generic" | "none"
    string source = "none";   /// "git-config" | "dub-metadata" | "override" | "disabled" | "none"
    bool allowed = true;
}

/// Result of reconciling historical metrics against a new call/dependency graph.
struct ReconcileResult
{
    string[] preserved;
    string[] invalidated;
    string[] newNodes;
    string[] activeSlowZones;
}

/// Runtime evaluation decision telling DUI whether to display a loader and/or static warning.
struct LoadGuardDecision
{
    bool showLoader;
    bool showAutoWarning;
    bool predictedSlow;
    bool needsRemeasure;
    string reason;
    uint elapsedMs;
    uint historicalP95Ms;
    uint sampleCount;
    string repoUrl;
    string reportUrl;
    string warningHeading;
    string warningBody;
}

/// Serializable collection of load statistics + metadata stored in `.dui/load-metrics.kdl`.
struct LoadMetricsStore
{
    string schemaVersion = "1";
    string appName = "dui-app";
    VcsRepoMetadata vcs;
    ComponentLoadStats[] stats;
    /// Optional explicit graph snapshot saved by build-time analyzer / studio.
    LoadDepNode[] depGraph;

    ptrdiff_t findIndex(string zoneId) const @safe @nogc pure nothrow
    {
        foreach (i, ref s; stats)
            if (s.zoneId == zoneId)
                return cast(ptrdiff_t) i;
        return -1;
    }

    const(ComponentLoadStats)* find(string zoneId) const @safe @nogc pure nothrow
    {
        const idx = findIndex(zoneId);
        return idx >= 0 ? &stats[idx] : null;
    }

    ref ComponentLoadStats getOrCreate(string zoneId, string label = "") @safe pure nothrow
    {
        const idx = findIndex(zoneId);
        if (idx >= 0)
        {
            if (label.length && !stats[idx].label.length)
                stats[idx].label = label;
            return stats[idx];
        }
        ComponentLoadStats created;
        created.zoneId = zoneId;
        created.label = label.length ? label : zoneId;
        stats ~= created;
        return stats[$ - 1];
    }

    /// Record a completed duration sample and recompute rolling mean/p95/max.
    void recordSample(string zoneId, uint durationMs, const(LoadStep)[] steps,
        string subtreeHash, bool explicitLoader, string label, const ref SlowLoadPolicy policy) @safe pure
    {
        ref ComponentLoadStats st = getOrCreate(zoneId, label);
        if (label.length)
            st.label = label;
        if (subtreeHash.length)
            st.subtreeHash = subtreeHash;
        if (explicitLoader)
            st.hasExplicitLoader = true;
        st.needsRemeasure = false;
        st.sampleCount++;
        st.lastMs = durationMs;
        if (durationMs >= policy.slowThresholdMs)
            st.slowCount++;
        if (durationMs > st.maxMs)
            st.maxMs = durationMs;

        st.recentDurationsMs ~= durationMs;
        const size_t cap = policy.maxRecentSamples > 0 ? policy.maxRecentSamples : 20;
        if (st.recentDurationsMs.length > cap)
            st.recentDurationsMs = st.recentDurationsMs[$ - cap .. $];

        // Recompute mean & p95 over rolling window.
        ulong sum = 0;
        uint[] sorted;
        sorted.length = st.recentDurationsMs.length;
        foreach (i, d; st.recentDurationsMs)
        {
            sum += d;
            sorted[i] = d;
        }
        st.meanMs = sorted.length ? cast(uint)(sum / sorted.length) : 0;
        sort(sorted);
        if (sorted.length)
        {
            const size_t p95Idx = ((sorted.length - 1) * 95 + 50) / 100;
            st.p95Ms = sorted[min(p95Idx, sorted.length - 1)];
        }

        if (steps.length)
        {
            string[] labels;
            labels.length = steps.length;
            foreach (i, ref sp; steps)
                labels[i] = sp.label;
            st.lastStepLabels = labels;
        }
    }
}

/// Snapshot of an in-flight active load trace (safe to hand to UI renderers).
struct ActiveLoadSnapshot
{
    string zoneId;
    string title;
    LoadingScope scope_ = LoadingScope.dataZone;
    bool active;
    bool explicitLoader;
    bool failed;
    string errorText;
    uint elapsedMs;
    LoadStep[] steps;
    LoadGuardDecision decision;
}

// ---------------------------------------------------------------------------
// Hashing & CTFE helpers (zero std.digest dependency so CTFE always works)
// ---------------------------------------------------------------------------

private immutable char[16] hexDigits = "0123456789abcdef";

/// Deterministic FNV-1a 64-bit hash formatted as 16 lowercase hex chars (CTFE-compatible).
string fnv1a64Hex(string input) @safe pure nothrow
{
    ulong h = 14695981039346656037UL;
    foreach (char c; input)
    {
        h ^= cast(ulong) cast(ubyte) c;
        h *= 1099511628211UL;
    }
    char[16] buf;
    for (int i = 15; i >= 0; i--)
    {
        buf[i] = hexDigits[h & 0xFU];
        h >>= 4;
    }
    return buf.idup;
}

private string asciiLower(string s) @safe pure nothrow
{
    char[] buf;
    buf.length = s.length;
    foreach (i, char c; s)
        buf[i] = (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
    return buf.idup;
}

private bool containsStr(const(string)[] list, string item) @safe @nogc pure nothrow
{
    foreach (v; list)
        if (v == item)
            return true;
    return false;
}

private ptrdiff_t findNodeIndex(const(LoadDepNode)[] nodes, string id) @safe @nogc pure nothrow
{
    foreach (i, ref n; nodes)
        if (n.id == id)
            return cast(ptrdiff_t) i;
    return -1;
}

/// Compute a deterministic, cycle-safe Merkle-style fingerprint over `nodeId`
/// and all of its transitive descendants in `graph` (CTFE-compatible).
string computeSubtreeFingerprint(string nodeId, const(LoadDepNode)[] graph) @safe pure nothrow
{
    string[] visiting;

    string walk(string id) @safe pure nothrow
    {
        if (containsStr(visiting, id))
            return fnv1a64Hex("cycle:" ~ id);

        const idx = findNodeIndex(graph, id);
        if (idx < 0)
            return fnv1a64Hex("ext:" ~ id);

        visiting ~= id;
        scope (exit)
            visiting = visiting[0 .. $ - 1];

        const ref n = graph[idx];
        string acc = n.id ~ "|" ~ n.bodyHash ~ "|";

        // Sort callees so declaration order does not spuriously invalidate metrics.
        string[] sortedCallees = n.callees.dup;
        if (sortedCallees.length > 1)
        {
            for (size_t i = 0; i < sortedCallees.length; i++)
                for (size_t j = i + 1; j < sortedCallees.length; j++)
                    if (sortedCallees[j] < sortedCallees[i])
                    {
                        auto tmp = sortedCallees[i];
                        sortedCallees[i] = sortedCallees[j];
                        sortedCallees[j] = tmp;
                    }
        }
        foreach (c; sortedCallees)
            acc ~= c ~ "=" ~ walk(c) ~ ";";

        return fnv1a64Hex(acc);
    }

    return walk(nodeId);
}

private string findChangedReason(string nodeId, const(LoadDepNode)[] newGraph,
    const(LoadDepNode)[] oldGraph) @safe pure nothrow
{
    string[] visited;

    string walk(string id, bool isRoot) @safe pure nothrow
    {
        if (containsStr(visited, id))
            return "";
        visited ~= id;

        const ni = findNodeIndex(newGraph, id);
        const oi = findNodeIndex(oldGraph, id);
        if (ni < 0 && oi < 0)
            return "";
        if (ni < 0 || oi < 0)
            return isRoot ? ("graph entry changed: " ~ id) : ("descendant added/removed: " ~ id);
        if (newGraph[ni].bodyHash != oldGraph[oi].bodyHash)
            return isRoot ? ("self changed: " ~ id) : ("descendant changed: " ~ id);

        foreach (c; newGraph[ni].callees)
        {
            const sub = walk(c, false);
            if (sub.length)
                return sub;
        }
        foreach (c; oldGraph[oi].callees)
        {
            if (!containsStr(newGraph[ni].callees, c))
                return "descendant removed: " ~ c;
        }
        return "";
    }

    const r = walk(nodeId, true);
    return r.length ? r : ("dependency hash changed: " ~ nodeId);
}

/// Reconcile existing load metrics against a new dependency graph.
///
/// If a tracked zone's own hash OR any transitive descendant's hash changed,
/// its old timing stats are discarded and `needsRemeasure` is set to true so the app
/// starts fresh without nagging the developer with stale numbers. Untouched zones
/// retain their historical samples and active slow-load advisories.
private LoadDepNode[] dupDepGraph(const(LoadDepNode)[] nodes) @safe pure nothrow
{
    LoadDepNode[] out_;
    out_.length = nodes.length;
    foreach (i, ref n; nodes)
        out_[i] = n.dup();
    return out_;
}

ReconcileResult reconcileLoadMetrics(ref LoadMetricsStore store, const(LoadDepNode)[] newGraph,
    const ref SlowLoadPolicy policy) @safe pure nothrow
{
    ReconcileResult res;
    const oldGraph = dupDepGraph(store.depGraph);

    foreach (ref node; newGraph)
    {
        const newHash = computeSubtreeFingerprint(node.id, newGraph);
        const idx = store.findIndex(node.id);
        if (idx < 0)
        {
            ref ComponentLoadStats st = store.getOrCreate(node.id, node.label);
            st.subtreeHash = newHash;
            st.needsRemeasure = false;
            res.newNodes ~= node.id;
            continue;
        }

        ref ComponentLoadStats st = store.stats[idx];
        if (node.label.length)
            st.label = node.label;

        if (st.subtreeHash.length && st.subtreeHash != newHash)
        {
            const reason = oldGraph.length
                ? findChangedReason(node.id, newGraph, oldGraph)
                : ("dependency hash changed: " ~ node.id);
            st.lastInvalidatedFrom = reason;
            st.subtreeHash = newHash;
            st.needsRemeasure = true;
            st.sampleCount = 0;
            st.slowCount = 0;
            st.lastMs = 0;
            st.meanMs = 0;
            st.p95Ms = 0;
            st.maxMs = 0;
            st.recentDurationsMs = null;
            res.invalidated ~= node.id;
        }
        else
        {
            if (!st.subtreeHash.length)
                st.subtreeHash = newHash;
            res.preserved ~= node.id;
            if (st.sampleCount >= policy.minSamples && st.p95Ms >= policy.slowThresholdMs)
                res.activeSlowZones ~= node.id;
        }
    }

    store.depGraph = dupDepGraph(newGraph);
    return res;
}

// ---------------------------------------------------------------------------
// VCS repository URL sanitization & metadata extraction (CTFE-compatible)
// ---------------------------------------------------------------------------

/// Sanitize a raw Git remote URL into a safe public HTTPS repository URL.
/// Strips embedded credentials (`user:token@`), converts SCP/SSH Git remotes to HTTPS,
/// removes trailing `.git` / `/`, and rejects local `file://` or unknown schemes.
string sanitizeVcsRepoUrl(string rawUrl) @safe pure nothrow
{
    auto u = rawUrl.strip;
    if (!u.length)
        return "";

    const low = asciiLower(u);
    if (low.startsWith("file:") || low.startsWith("javascript:") || low.startsWith("data:"))
        return "";

    // SCP-style SSH remote: git@github.com:owner/repo.git
    const atIdx = u.indexOf('@');
    const schemeIdx = u.indexOf("://");
    if (schemeIdx < 0)
    {
        const colonIdx = u.indexOf(':');
        if (atIdx >= 0 && colonIdx > atIdx + 1)
        {
            const host = u[atIdx + 1 .. colonIdx].strip;
            auto path = u[colonIdx + 1 .. $].strip;
            if (host.length && path.length && host.indexOf('.') >= 0 && host.indexOf('/') < 0)
            {
                if (path.startsWith("/"))
                    path = path[1 .. $];
                u = "https://" ~ host ~ "/" ~ path;
            }
            else
                return "";
        }
        else
            return "";
    }
    else
    {
        const scheme = asciiLower(u[0 .. schemeIdx]);
        auto rest = u[schemeIdx + 3 .. $];
        if (scheme == "ssh" || scheme == "git+ssh" || scheme == "git")
        {
            // Strip userinfo if present (e.g. git@)
            const slashIdx = rest.indexOf('/');
            const authAt = rest.indexOf('@');
            if (authAt >= 0 && (slashIdx < 0 || authAt < slashIdx))
                rest = rest[authAt + 1 .. $];
            u = "https://" ~ rest;
        }
        else if (scheme == "https" || scheme == "http")
        {
            // Strip credentials (`https://user:token@host/...` -> `https://host/...`)
            const slashIdx = rest.indexOf('/');
            const authAt = rest.indexOf('@');
            if (authAt >= 0 && (slashIdx < 0 || authAt < slashIdx))
                rest = rest[authAt + 1 .. $];
            u = scheme ~ "://" ~ rest;
        }
        else
            return "";
    }

    // Must contain a host with a dot and non-empty repo path.
    const postScheme = u.indexOf("://");
    if (postScheme < 0)
        return "";
    auto after = u[postScheme + 3 .. $];
    // Reject whitespace/control characters and query/fragment tokens.
    foreach (char c; after)
    {
        if (c <= ' ' || c == '?' || c == '#')
        {
            if (c == '?' || c == '#')
            {
                const q = after.indexOf(c);
                after = after[0 .. q];
                break;
            }
            return "";
        }
    }
    const firstSlash = after.indexOf('/');
    if (firstSlash <= 0 || firstSlash + 1 >= after.length)
        return "";
    const hostPart = after[0 .. firstSlash];
    if (hostPart.indexOf('.') < 0)
        return "";
    // Reject localhost / loopback URLs as end-user report links.
    const hostLow = asciiLower(hostPart);
    if (hostLow == "localhost" || hostLow.startsWith("localhost:") || hostLow.startsWith("127."))
        return "";

    auto pathPart = after[firstSlash .. $];
    while (pathPart.length && pathPart[$ - 1] == '/')
        pathPart = pathPart[0 .. $ - 1];
    if (pathPart.length > 4 && asciiLower(pathPart[$ - 4 .. $]) == ".git")
        pathPart = pathPart[0 .. $ - 4];
    while (pathPart.length && pathPart[$ - 1] == '/')
        pathPart = pathPart[0 .. $ - 1];
    if (pathPart.length <= 1)
        return "";

    return u[0 .. postScheme] ~ "://" ~ hostPart ~ pathPart;
}

/// Classify a sanitized VCS host (`github`, `gitlab`, `codeberg`, `generic`, or `none`).
string classifyVcsHost(string cleanRepoUrl) @safe pure nothrow
{
    if (!cleanRepoUrl.length)
        return "none";
    const s = cleanRepoUrl.indexOf("://");
    if (s < 0)
        return "none";
    const rest = cleanRepoUrl[s + 3 .. $];
    const sl = rest.indexOf('/');
    const host = asciiLower(sl >= 0 ? rest[0 .. sl] : rest);
    if (host == "github.com" || host.startsWith("github."))
        return "github";
    if (host == "gitlab.com" || host.startsWith("gitlab."))
        return "gitlab";
    if (host == "codeberg.org")
        return "codeberg";
    return "generic";
}

/// Derive a direct issue-reporting URL from a sanitized repository URL.
string deriveIssueReportUrl(string cleanRepoUrl) @safe pure nothrow
{
    if (!cleanRepoUrl.length)
        return "";
    const kind = classifyVcsHost(cleanRepoUrl);
    if (kind == "github" || kind == "codeberg")
        return cleanRepoUrl ~ "/issues";
    if (kind == "gitlab")
        return cleanRepoUrl ~ "/-/issues";
    return cleanRepoUrl;
}

/// Parse `.git/config` text (runtime or CTFE) and extract sanitized VCS metadata for `remoteName`.
VcsRepoMetadata parseGitConfigVcsMetadata(string gitConfigText, bool allow = true,
    string remoteName = "origin") @safe pure nothrow
{
    VcsRepoMetadata meta;
    meta.allowed = allow;
    if (!allow)
    {
        meta.source = "disabled";
        return meta;
    }

    const targetHeader = "[remote \"" ~ remoteName ~ "\"]";
    bool inTarget = false;
    string fallbackUrl;
    bool inAnyRemote = false;

    foreach (rawLine; gitConfigText.splitLines)
    {
        auto line = rawLine.strip;
        if (!line.length || line[0] == '#' || line[0] == ';')
            continue;
        if (line[0] == '[')
        {
            inTarget = (line == targetHeader);
            inAnyRemote = line.startsWith("[remote \"");
            continue;
        }
        if ((inTarget || (inAnyRemote && !fallbackUrl.length)) && line.startsWith("url"))
        {
            const eq = line.indexOf('=');
            if (eq <= 0)
                continue;
            const key = line[0 .. eq].strip;
            if (key != "url")
                continue;
            const clean = sanitizeVcsRepoUrl(line[eq + 1 .. $]);
            if (!clean.length)
                continue;
            if (inTarget)
            {
                meta.repoUrl = clean;
                meta.issuesUrl = deriveIssueReportUrl(clean);
                meta.hostKind = classifyVcsHost(clean);
                meta.source = "git-config";
                return meta;
            }
            fallbackUrl = clean;
        }
    }

    if (fallbackUrl.length)
    {
        meta.repoUrl = fallbackUrl;
        meta.issuesUrl = deriveIssueReportUrl(fallbackUrl);
        meta.hostKind = classifyVcsHost(fallbackUrl);
        meta.source = "git-config";
    }
    return meta;
}

// ---------------------------------------------------------------------------
// Load-guard decision engine (CTFE-compatible)
// ---------------------------------------------------------------------------

/// Evaluate whether a loading screen (and optional static warning) should appear.
LoadGuardDecision evaluateLoadGuardFromStats(
    const(ComponentLoadStats)* stats,
    const ref SlowLoadPolicy policy,
    const ref VcsRepoMetadata vcs,
    bool isLoading,
    uint elapsedMs,
    bool explicitLoader) @safe pure nothrow
{
    LoadGuardDecision d;
    d.elapsedMs = elapsedMs;
    if (stats !is null)
    {
        d.historicalP95Ms = stats.p95Ms;
        d.sampleCount = stats.sampleCount;
        d.needsRemeasure = stats.needsRemeasure;
        d.predictedSlow = !stats.needsRemeasure
            && stats.sampleCount >= policy.minSamples
            && stats.p95Ms >= policy.slowThresholdMs;
    }

    if (policy.allowVcsMetadata && vcs.allowed && vcs.repoUrl.length)
    {
        d.repoUrl = vcs.repoUrl;
        d.reportUrl = vcs.issuesUrl.length ? vcs.issuesUrl : vcs.repoUrl;
    }

    if (!isLoading)
    {
        d.reason = "idle";
        return d;
    }

    const bool crossedDelay = elapsedMs >= policy.delayShowMs;
    if (!crossedDelay && !d.predictedSlow)
    {
        d.reason = "within-delay-window";
        return d;
    }

    d.showLoader = true;
    const bool devAddressed = explicitLoader || (stats !is null && stats.hasExplicitLoader);
    if (d.predictedSlow && !devAddressed && policy.autoInsertWhenUnaddressed)
    {
        d.showAutoWarning = true;
        d.reason = "auto-inserted-slow-load";
        d.warningHeading = "Performance notice — automatic loading screen";
        d.warningBody = d.reportUrl.length
            ? "This view has taken longer than expected in recent runs, so DUI added this loading screen automatically so the window does not look frozen. You can report this slow load to the developer so they can fix it."
            : "This view has taken longer than expected in recent runs, so DUI added this loading screen automatically so the window does not look frozen. Report this slow load to the developer so they can fix it (no repository URL was embedded in this build).";
    }
    else if (d.predictedSlow)
    {
        d.reason = "predicted-slow";
    }
    else
    {
        d.reason = "delay-threshold-exceeded";
    }
    return d;
}

// ---------------------------------------------------------------------------
// KDL serialization & CTFE-compatible parsing for `.dui/load-metrics.kdl`
// ---------------------------------------------------------------------------

private string escapeKdlString(string s) @safe pure nothrow
{
    char[] out_;
    out_.reserve(s.length + 4);
    foreach (char c; s)
    {
        if (c == '\\') { out_ ~= '\\'; out_ ~= '\\'; }
        else if (c == '"') { out_ ~= '\\'; out_ ~= '"'; }
        else if (c == '\n') { out_ ~= '\\'; out_ ~= 'n'; }
        else if (c == '\r') { out_ ~= '\\'; out_ ~= 'r'; }
        else if (c == '\t') { out_ ~= '\\'; out_ ~= 't'; }
        else out_ ~= c;
    }
    return out_.idup;
}

private string unescapeKdlString(string raw) @safe pure nothrow
{
    auto s = raw.strip;
    if (s.length >= 2 && s[0] == '"' && s[$ - 1] == '"')
        s = s[1 .. $ - 1];
    char[] out_;
    out_.reserve(s.length);
    for (size_t i = 0; i < s.length; i++)
    {
        if (s[i] == '\\' && i + 1 < s.length)
        {
            i++;
            switch (s[i])
            {
            case 'n': out_ ~= '\n'; break;
            case 'r': out_ ~= '\r'; break;
            case 't': out_ ~= '\t'; break;
            case '"': out_ ~= '"'; break;
            case '\\': out_ ~= '\\'; break;
            default: out_ ~= s[i]; break;
            }
        }
        else
            out_ ~= s[i];
    }
    return out_.idup;
}

private uint parseUintSafe(string s) @safe pure nothrow
{
    auto t = s.strip;
    if (!t.length)
        return 0;
    ulong v = 0;
    foreach (char c; t)
    {
        if (c < '0' || c > '9')
            return 0;
        v = v * 10 + (c - '0');
        if (v > uint.max)
            return uint.max;
    }
    return cast(uint) v;
}

private string uintToStr(uint v) @safe pure nothrow
{
    if (v == 0)
        return "0";
    char[16] buf;
    int pos = 16;
    uint x = v;
    while (x > 0)
    {
        pos--;
        buf[pos] = cast(char)('0' + (x % 10));
        x /= 10;
    }
    return buf[pos .. 16].idup;
}

private string[] splitCommaQuoted(string s) @safe pure nothrow
{
    string[] res;
    auto t = s.strip;
    if (!t.length)
        return res;
    bool inQ = false;
    bool esc = false;
    size_t start = 0;
    for (size_t i = 0; i < t.length; i++)
    {
        const char c = t[i];
        if (esc) { esc = false; continue; }
        if (c == '\\' && inQ) { esc = true; continue; }
        if (c == '"') { inQ = !inQ; continue; }
        if (!inQ && c == ',')
        {
            const part = unescapeKdlString(t[start .. i]);
            if (part.length)
                res ~= part;
            start = i + 1;
        }
    }
    if (start < t.length)
    {
        const part = unescapeKdlString(t[start .. $]);
        if (part.length)
            res ~= part;
    }
    return res;
}

/// Format a `LoadMetricsStore` into clean, human-readable KDL suitable for compiler & Studio consumption.
string formatLoadMetricsKdl(const ref LoadMetricsStore store) @safe pure nothrow
{
    string o = "// DUI load-time metrics & dependency fingerprints\n";
    o ~= "// Read automatically by DUI compile-time introspection and DUI Designer.\n";
    o ~= "schema-version \"" ~ escapeKdlString(store.schemaVersion) ~ "\"\n";
    o ~= "app-name \"" ~ escapeKdlString(store.appName) ~ "\"\n";
    if (store.vcs.repoUrl.length || !store.vcs.allowed)
    {
        o ~= "vcs {\n";
        o ~= "    allowed " ~ (store.vcs.allowed ? "true" : "false") ~ "\n";
        if (store.vcs.repoUrl.length)
            o ~= "    repo-url \"" ~ escapeKdlString(store.vcs.repoUrl) ~ "\"\n";
        if (store.vcs.issuesUrl.length)
            o ~= "    issues-url \"" ~ escapeKdlString(store.vcs.issuesUrl) ~ "\"\n";
        if (store.vcs.hostKind.length)
            o ~= "    host-kind \"" ~ escapeKdlString(store.vcs.hostKind) ~ "\"\n";
        if (store.vcs.source.length)
            o ~= "    source \"" ~ escapeKdlString(store.vcs.source) ~ "\"\n";
        o ~= "}\n";
    }
    foreach (ref st; store.stats)
    {
        o ~= "zone \"" ~ escapeKdlString(st.zoneId) ~ "\" {\n";
        if (st.label.length)
            o ~= "    label \"" ~ escapeKdlString(st.label) ~ "\"\n";
        if (st.subtreeHash.length)
            o ~= "    subtree-hash \"" ~ escapeKdlString(st.subtreeHash) ~ "\"\n";
        if (st.lastInvalidatedFrom.length)
            o ~= "    last-invalidated-from \"" ~ escapeKdlString(st.lastInvalidatedFrom) ~ "\"\n";
        o ~= "    needs-remeasure " ~ (st.needsRemeasure ? "true" : "false") ~ "\n";
        o ~= "    has-explicit-loader " ~ (st.hasExplicitLoader ? "true" : "false") ~ "\n";
        o ~= "    sample-count " ~ uintToStr(st.sampleCount) ~ "\n";
        o ~= "    slow-count " ~ uintToStr(st.slowCount) ~ "\n";
        o ~= "    last-ms " ~ uintToStr(st.lastMs) ~ "\n";
        o ~= "    mean-ms " ~ uintToStr(st.meanMs) ~ "\n";
        o ~= "    p95-ms " ~ uintToStr(st.p95Ms) ~ "\n";
        o ~= "    max-ms " ~ uintToStr(st.maxMs) ~ "\n";
        if (st.recentDurationsMs.length)
        {
            o ~= "    recent-ms ";
            foreach (i, d; st.recentDurationsMs)
            {
                if (i > 0) o ~= ",";
                o ~= uintToStr(d);
            }
            o ~= "\n";
        }
        if (st.lastStepLabels.length)
        {
            o ~= "    last-steps ";
            foreach (i, lbl; st.lastStepLabels)
            {
                if (i > 0) o ~= ",";
                o ~= "\"" ~ escapeKdlString(lbl) ~ "\"";
            }
            o ~= "\n";
        }
        o ~= "}\n";
    }
    foreach (ref n; store.depGraph)
    {
        o ~= "dep-node \"" ~ escapeKdlString(n.id) ~ "\" {\n";
        if (n.parentId.length)
            o ~= "    parent-id \"" ~ escapeKdlString(n.parentId) ~ "\"\n";
        if (n.label.length)
            o ~= "    label \"" ~ escapeKdlString(n.label) ~ "\"\n";
        if (n.sourceFile.length)
            o ~= "    source-file \"" ~ escapeKdlString(n.sourceFile) ~ "\"\n";
        if (n.sourceLine > 0)
            o ~= "    source-line " ~ uintToStr(n.sourceLine) ~ "\n";
        if (n.bodyHash.length)
            o ~= "    body-hash \"" ~ escapeKdlString(n.bodyHash) ~ "\"\n";
        if (n.callees.length)
        {
            o ~= "    callees ";
            foreach (i, c; n.callees)
            {
                if (i > 0) o ~= ",";
                o ~= "\"" ~ escapeKdlString(c) ~ "\"";
            }
            o ~= "\n";
        }
        o ~= "}\n";
    }
    return o;
}

/// Parse KDL metrics text into `store` (fully CTFE-compatible!).
void parseLoadMetricsKdl(string text, ref LoadMetricsStore store) @safe pure nothrow
{
    enum Section : ubyte { root, vcs, zone, depNode }
    Section sec = Section.root;
    size_t curIdx = 0;

    foreach (rawLine; text.splitLines)
    {
        auto line = rawLine.strip;
        if (!line.length || (line.length >= 2 && line[0 .. 2] == "//"))
            continue;
        if (line == "}")
        {
            sec = Section.root;
            continue;
        }
        if (line.startsWith("vcs {"))
        {
            sec = Section.vcs;
            continue;
        }
        if (line.startsWith("zone "))
        {
            auto rest = line[5 .. $].strip;
            if (rest.length && rest[$ - 1] == '{')
                rest = rest[0 .. $ - 1].strip;
            const id = unescapeKdlString(rest);
            if (id.length)
            {
                store.getOrCreate(id);
                curIdx = cast(size_t) store.findIndex(id);
                sec = Section.zone;
            }
            continue;
        }
        if (line.startsWith("dep-node "))
        {
            auto rest = line[9 .. $].strip;
            if (rest.length && rest[$ - 1] == '{')
                rest = rest[0 .. $ - 1].strip;
            const id = unescapeKdlString(rest);
            if (id.length)
            {
                const existing = findNodeIndex(store.depGraph, id);
                if (existing >= 0)
                    curIdx = cast(size_t) existing;
                else
                {
                    LoadDepNode nd;
                    nd.id = id;
                    store.depGraph ~= nd;
                    curIdx = store.depGraph.length - 1;
                }
                sec = Section.depNode;
            }
            continue;
        }

        const sp = line.indexOf(' ');
        if (sp <= 0)
            continue;
        const key = line[0 .. sp].strip;
        const val = line[sp + 1 .. $].strip;

        final switch (sec)
        {
        case Section.root:
            if (key == "schema-version") store.schemaVersion = unescapeKdlString(val);
            else if (key == "app-name") store.appName = unescapeKdlString(val);
            break;
        case Section.vcs:
            if (key == "allowed") store.vcs.allowed = (val == "true" || val == "1");
            else if (key == "repo-url") store.vcs.repoUrl = sanitizeVcsRepoUrl(unescapeKdlString(val));
            else if (key == "issues-url") store.vcs.issuesUrl = sanitizeVcsRepoUrl(unescapeKdlString(val));
            else if (key == "host-kind") store.vcs.hostKind = unescapeKdlString(val);
            else if (key == "source") store.vcs.source = unescapeKdlString(val);
            break;
        case Section.zone:
            if (curIdx >= store.stats.length)
                break;
            ref ComponentLoadStats st = store.stats[curIdx];
            if (key == "label") st.label = unescapeKdlString(val);
            else if (key == "subtree-hash") st.subtreeHash = unescapeKdlString(val);
            else if (key == "last-invalidated-from") st.lastInvalidatedFrom = unescapeKdlString(val);
            else if (key == "needs-remeasure") st.needsRemeasure = (val == "true" || val == "1");
            else if (key == "has-explicit-loader") st.hasExplicitLoader = (val == "true" || val == "1");
            else if (key == "sample-count") st.sampleCount = parseUintSafe(val);
            else if (key == "slow-count") st.slowCount = parseUintSafe(val);
            else if (key == "last-ms") st.lastMs = parseUintSafe(val);
            else if (key == "mean-ms") st.meanMs = parseUintSafe(val);
            else if (key == "p95-ms") st.p95Ms = parseUintSafe(val);
            else if (key == "max-ms") st.maxMs = parseUintSafe(val);
            else if (key == "recent-ms")
            {
                uint[] arr;
                size_t start = 0;
                for (size_t i = 0; i <= val.length; i++)
                {
                    if (i == val.length || val[i] == ',')
                    {
                        if (i > start)
                            arr ~= parseUintSafe(val[start .. i]);
                        start = i + 1;
                    }
                }
                st.recentDurationsMs = arr;
            }
            else if (key == "last-steps")
            {
                st.lastStepLabels = splitCommaQuoted(val);
            }
            break;
        case Section.depNode:
            if (curIdx >= store.depGraph.length)
                break;
            ref LoadDepNode nd = store.depGraph[curIdx];
            if (key == "parent-id") nd.parentId = unescapeKdlString(val);
            else if (key == "label") nd.label = unescapeKdlString(val);
            else if (key == "source-file") nd.sourceFile = unescapeKdlString(val);
            else if (key == "source-line") nd.sourceLine = parseUintSafe(val);
            else if (key == "body-hash") nd.bodyHash = unescapeKdlString(val);
            else if (key == "callees") nd.callees = splitCommaQuoted(val);
            break;
        }
    }
}

// ---------------------------------------------------------------------------
// Path discovery & disk persistence
// ---------------------------------------------------------------------------

private bool telemetryDisabled() @trusted nothrow
{
    try
    {
        const opt = environment.get("DUI_NO_TELEMETRY", "").strip;
        if (opt == "1" || opt == "true")
            return true;
        const ci = environment.get("CI", "").strip;
        if (ci == "1" || ci == "true")
            return true;
    }
    catch (Exception)
    {
    }
    return false;
}

/// Canonical per-user path for persisted load metrics. Honors `$DUI_LOAD_METRICS_PATH`.
string defaultLoadMetricsPath(string appName = "dui-app") @trusted nothrow
{
    try
    {
        auto ov = environment.get("DUI_LOAD_METRICS_PATH", "").strip;
        if (ov.length)
            return ov;

        string safeName = appName.length ? appName : "dui-app";
        char[] cleaned;
        foreach (char c; safeName)
        {
            const bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
                || (c >= '0' && c <= '9') || c == '-' || c == '_';
            cleaned ~= ok ? c : '-';
        }
        const fname = cleaned.idup ~ ".kdl";

        version (Windows)
        {
            auto base = environment.get("LOCALAPPDATA", "");
            if (!base.length)
                base = environment.get("USERPROFILE", ".");
            return buildPath(base, "DevCentr", "dui", "load-metrics", fname);
        }
        else
        {
            auto xdg = environment.get("XDG_DATA_HOME", "");
            if (!xdg.length)
                xdg = buildPath(environment.get("HOME", "."), ".local", "share");
            return buildPath(xdg, "devcentr", "dui", "load-metrics", fname);
        }
    }
    catch (Exception)
    {
        return "";
    }
}

/// Walk upwards from `startDir` looking for `.dui/load-metrics.kdl` (for dev builds & Studio).
string discoverWorkspaceLoadMetricsPath(string startDir = ".") @trusted nothrow
{
    try
    {
        string cur = buildNormalizedPath(startDir);
        foreach (_; 0 .. 8)
        {
            const candidate = buildPath(cur, ".dui", "load-metrics.kdl");
            if (exists(candidate))
                return candidate;
            const parent = dirName(cur);
            if (!parent.length || parent == cur)
                break;
            cur = parent;
        }
    }
    catch (Exception)
    {
    }
    return "";
}

/// Load metrics from `path` (falling back to workspace `.dui/load-metrics.kdl` then per-user path).
LoadMetricsStore loadLoadMetrics(string path = null, string appName = "dui-app") @trusted nothrow
{
    LoadMetricsStore store;
    store.appName = appName;
    try
    {
        string p = path;
        if (!p.length)
            p = discoverWorkspaceLoadMetricsPath();
        if (!p.length)
            p = defaultLoadMetricsPath(appName);
        if (!p.length || !exists(p))
            return store;
        parseLoadMetricsKdl(readText(p), store);
    }
    catch (Exception)
    {
    }
    return store;
}

/// Persist metrics best-effort (atomic write via `.tmp` rename). No-op under `CI=true` / `DUI_NO_TELEMETRY=1`.
bool saveLoadMetrics(const ref LoadMetricsStore store, string path = null, bool force = false) @trusted nothrow
{
    if (!force && telemetryDisabled())
        return false;
    try
    {
        const p = path.length ? path : defaultLoadMetricsPath(store.appName);
        if (!p.length)
            return false;
        const dir = dirName(p);
        if (dir.length && !exists(dir))
            mkdirRecurse(dir);
        const tmp = p ~ ".tmp";
        write(tmp, formatLoadMetricsKdl(store));
        rename(tmp, p);
        return true;
    }
    catch (Exception)
    {
        return false;
    }
}

// ---------------------------------------------------------------------------
// Thread-safe runtime LoadRegistry & RAII LoadTraceScope
// ---------------------------------------------------------------------------

private struct LiveTraceEntry
{
    string zoneId;
    string title;
    LoadingScope scope_ = LoadingScope.dataZone;
    MonoTime startedAt;
    ulong startedAtOverrideMs;
    bool useOverrideElapsed;
    uint elapsedOverrideMs;
    bool active;
    bool explicitLoader;
    bool failed;
    string errorText;
    string subtreeHash;
    LoadStep[] steps;
}

/// Thread-safe runtime registry tracking active data-zone/component loads and rolling metrics.
struct LoadRegistry
{
    SlowLoadPolicy policy;
    VcsRepoMetadata vcs;
    LoadMetricsStore store;
    string metricsPath;
    bool autoPersistOnSlow = false;
    private Mutex _mutex;
    private LiveTraceEntry[] _active;

    private Mutex mutex() @trusted nothrow
    {
        if (_mutex is null)
        {
            try
                _mutex = new Mutex();
            catch (Exception)
            {
            }
        }
        return _mutex;
    }

    private ptrdiff_t findActiveIndex(string zoneId) const @safe @nogc pure nothrow
    {
        foreach (i, ref e; _active)
            if (e.zoneId == zoneId)
                return cast(ptrdiff_t) i;
        return -1;
    }

    /// Configure app name, optional preloaded store (e.g. from compile-time advisory), and VCS metadata.
    void configure(string appName, VcsRepoMetadata vcsMeta, string path = "") @trusted nothrow
    {
        auto m = mutex();
        if (m !is null)
        {
            try
            {
                synchronized (m)
                {
                    store.appName = appName;
                    vcs = vcsMeta;
                    if (policy.allowVcsMetadata && vcs.allowed)
                        store.vcs = vcs;
                    if (path.length)
                        metricsPath = path;
                }
            }
            catch (Exception)
            {
            }
        }
    }

    /// Apply a compile-time or build-time dependency graph, invalidating stale metrics selectively.
    ReconcileResult applyDependencyGraph(const(LoadDepNode)[] graph) @trusted
    {
        auto m = mutex();
        if (m is null)
            return reconcileLoadMetrics(store, graph, policy);
        synchronized (m)
            return reconcileLoadMetrics(store, graph, policy);
    }

    /// Load persisted metrics from disk (or workspace `.dui/load-metrics.kdl`).
    void loadFromDisk(string path = "") @trusted nothrow
    {
        const p = path.length ? path : metricsPath;
        auto loaded = loadLoadMetrics(p, store.appName);
        auto m = mutex();
        if (m !is null)
        {
            try
            {
                synchronized (m)
                {
                    if (p.length)
                        metricsPath = p;
                    store = loaded;
                    if (!vcs.repoUrl.length && loaded.vcs.repoUrl.length && policy.allowVcsMetadata)
                        vcs = loaded.vcs;
                }
            }
            catch (Exception)
            {
            }
        }
    }

    /// Save current metrics store to disk.
    bool saveToDisk(string path = "", bool force = false) @trusted nothrow
    {
        LoadMetricsStore snap;
        string target;
        auto m = mutex();
        if (m !is null)
        {
            try
            {
                synchronized (m)
                {
                    snap = store;
                    if (policy.allowVcsMetadata && vcs.allowed && vcs.repoUrl.length)
                        snap.vcs = vcs;
                    target = path.length ? path : metricsPath;
                }
            }
            catch (Exception)
            {
                return false;
            }
        }
        return saveLoadMetrics(snap, target, force);
    }

    /// Begin tracking a loading zone or component/microservice slot.
    void beginTrace(string zoneId, string title = "", LoadingScope scope_ = LoadingScope.dataZone,
        bool explicitLoader = false, string subtreeHash = "") @trusted nothrow
    {
        auto m = mutex();
        if (m is null)
            return;
        try
        {
            synchronized (m)
            {
                LiveTraceEntry e;
                e.zoneId = zoneId;
                e.title = title.length ? title : zoneId;
                e.scope_ = scope_;
                e.startedAt = MonoTime.currTime;
                e.active = true;
                e.explicitLoader = explicitLoader;
                e.subtreeHash = subtreeHash;

                const idx = findActiveIndex(zoneId);
                if (idx >= 0)
                    _active[idx] = e;
                else
                    _active ~= e;
            }
        }
        catch (Exception)
        {
        }
    }

    /// Deterministic clock override for headless tests and preview demos.
    void setTraceElapsedForTest(string zoneId, uint elapsedMs) @trusted nothrow
    {
        auto m = mutex();
        if (m is null)
            return;
        try
        {
            synchronized (m)
            {
                const idx = findActiveIndex(zoneId);
                if (idx >= 0)
                {
                    _active[idx].useOverrideElapsed = true;
                    _active[idx].elapsedOverrideMs = elapsedMs;
                }
            }
        }
        catch (Exception)
        {
        }
    }

    /// Push a concise step line (automatically marks previous active step as `done`).
    void pushStep(string zoneId, string label, LoadStepState state = LoadStepState.active,
        string detail = "") @trusted nothrow
    {
        auto m = mutex();
        if (m is null)
            return;
        try
        {
            synchronized (m)
            {
                const idx = findActiveIndex(zoneId);
                if (idx < 0)
                    return;
                ref LiveTraceEntry e = _active[idx];
                const uint nowMs = traceElapsedMs(e);
                if (state == LoadStepState.active)
                {
                    foreach (ref prev; e.steps)
                    {
                        if (prev.state == LoadStepState.active)
                        {
                            prev.state = LoadStepState.done;
                            if (prev.elapsedMs == 0)
                                prev.elapsedMs = nowMs;
                        }
                    }
                }
                LoadStep s;
                s.id = zoneId ~ ".step." ~ uintToStr(cast(uint) e.steps.length);
                s.label = label;
                s.state = state;
                s.elapsedMs = (state == LoadStepState.done || state == LoadStepState.failed) ? nowMs : 0;
                s.detail = detail;
                e.steps ~= s;
            }
        }
        catch (Exception)
        {
        }
    }

    /// Mark the latest active step as `done` (or `label` match if provided).
    void completeStep(string zoneId, string label = "") @trusted nothrow
    {
        auto m = mutex();
        if (m is null)
            return;
        try
        {
            synchronized (m)
            {
                const idx = findActiveIndex(zoneId);
                if (idx < 0)
                    return;
                ref LiveTraceEntry e = _active[idx];
                const uint nowMs = traceElapsedMs(e);
                for (ptrdiff_t i = cast(ptrdiff_t) e.steps.length - 1; i >= 0; i--)
                {
                    if (e.steps[i].state == LoadStepState.active
                        && (!label.length || e.steps[i].label == label))
                    {
                        e.steps[i].state = LoadStepState.done;
                        e.steps[i].elapsedMs = nowMs;
                        break;
                    }
                }
            }
        }
        catch (Exception)
        {
        }
    }

    /// Finish a trace, record its rolling duration & steps into `store`, and optionally persist on slow loads.
    uint finishTrace(string zoneId, bool completed = true, string errorText = "") @trusted nothrow
    {
        uint totalMs = 0;
        bool shouldPersist = false;
        auto m = mutex();
        if (m is null)
            return 0;
        try
        {
            synchronized (m)
            {
                const idx = findActiveIndex(zoneId);
                if (idx < 0)
                    return 0;
                auto e = _active[idx];
                totalMs = traceElapsedMs(e);
                foreach (ref s; e.steps)
                {
                    if (s.state == LoadStepState.active)
                    {
                        s.state = completed ? LoadStepState.done : LoadStepState.failed;
                        if (s.elapsedMs == 0)
                            s.elapsedMs = totalMs;
                    }
                }
                if (completed)
                {
                    store.recordSample(e.zoneId, totalMs, e.steps, e.subtreeHash,
                        e.explicitLoader, e.title, policy);
                    shouldPersist = autoPersistOnSlow && totalMs >= policy.slowThresholdMs;
                }
                // Remove from active list.
                if (idx + 1 < _active.length)
                    _active[idx] = _active[$ - 1];
                _active.length = _active.length - 1;
            }
            if (shouldPersist)
                saveToDisk();
        }
        catch (Exception)
        {
        }
        return totalMs;
    }

    /// Record a synthetic or already-measured duration directly (great for external async workers).
    void recordMeasured(string zoneId, uint durationMs, const(LoadStep)[] steps = null,
        bool explicitLoader = false, string label = "", string subtreeHash = "") @trusted
    {
        auto m = mutex();
        if (m is null)
            return;
        synchronized (m)
        {
            store.recordSample(zoneId, durationMs, steps, subtreeHash, explicitLoader, label, policy);
        }
    }

    /// Evaluate the current load-guard decision for `zoneId`.
    LoadGuardDecision evaluate(string zoneId) @trusted nothrow
    {
        auto m = mutex();
        if (m is null)
            return LoadGuardDecision.init;
        try
        {
            synchronized (m)
            {
                const idx = findActiveIndex(zoneId);
                const stats = store.find(zoneId);
                if (idx < 0)
                    return evaluateLoadGuardFromStats(stats, policy, vcs, false, 0, false);
                ref const LiveTraceEntry e = _active[idx];
                return evaluateLoadGuardFromStats(stats, policy, vcs, e.active,
                    traceElapsedMs(e), e.explicitLoader);
            }
        }
        catch (Exception)
        {
            return LoadGuardDecision.init;
        }
    }

    /// Return a UI-safe snapshot of `zoneId` (empty/inactive if not currently running).
    ActiveLoadSnapshot snapshot(string zoneId) @trusted nothrow
    {
        ActiveLoadSnapshot snap;
        auto m = mutex();
        if (m is null)
            return snap;
        try
        {
            synchronized (m)
            {
                const idx = findActiveIndex(zoneId);
                if (idx < 0)
                {
                    snap.zoneId = zoneId;
                    snap.decision = evaluateLoadGuardFromStats(store.find(zoneId), policy, vcs, false, 0, false);
                    return snap;
                }
                ref const LiveTraceEntry e = _active[idx];
                snap.zoneId = e.zoneId;
                snap.title = e.title;
                snap.scope_ = e.scope_;
                snap.active = e.active;
                snap.explicitLoader = e.explicitLoader;
                snap.failed = e.failed;
                snap.errorText = e.errorText;
                snap.elapsedMs = traceElapsedMs(e);
                snap.steps = e.steps.dup;
                snap.decision = evaluateLoadGuardFromStats(store.find(zoneId), policy, vcs, e.active,
                    snap.elapsedMs, e.explicitLoader);
            }
        }
        catch (Exception)
        {
        }
        return snap;
    }

    /// Return all active traces that should currently display a contextual loading screen.
    ActiveLoadSnapshot[] activeVisibleTraces(bool onlyUnaddressed = false) @trusted nothrow
    {
        ActiveLoadSnapshot[] out_;
        auto m = mutex();
        if (m is null)
            return out_;
        try
        {
            synchronized (m)
            {
                foreach (ref e; _active)
                {
                    if (!e.active)
                        continue;
                    if (onlyUnaddressed && (e.explicitLoader || !policy.autoInsertWhenUnaddressed))
                        continue;
                    const ms = traceElapsedMs(e);
                    const dec = evaluateLoadGuardFromStats(store.find(e.zoneId), policy, vcs,
                        true, ms, e.explicitLoader);
                    if (!dec.showLoader)
                        continue;
                    ActiveLoadSnapshot snap;
                    snap.zoneId = e.zoneId;
                    snap.title = e.title;
                    snap.scope_ = e.scope_;
                    snap.active = true;
                    snap.explicitLoader = e.explicitLoader;
                    snap.failed = e.failed;
                    snap.errorText = e.errorText;
                    snap.elapsedMs = ms;
                    snap.steps = e.steps.dup;
                    snap.decision = dec;
                    out_ ~= snap;
                }
            }
        }
        catch (Exception)
        {
        }
        return out_;
    }

    /// Convenience check for `DuiApp.frame()` to decide whether an automatic fallback overlay should paint.
    bool hasActiveAutoOverlay() @trusted nothrow
    {
        return activeVisibleTraces(true).length > 0;
    }

    /// Create an RAII trace scope that automatically finishes and records metrics on exit.
    LoadTraceScope scoped(string zoneId, string title = "", LoadingScope scope_ = LoadingScope.dataZone,
        bool explicitLoader = false, string subtreeHash = "") @trusted nothrow
    {
        return LoadTraceScope(&this, zoneId, title, scope_, explicitLoader, subtreeHash);
    }

    private static uint traceElapsedMs(ref const LiveTraceEntry e) @trusted nothrow
    {
        if (e.useOverrideElapsed)
            return e.elapsedOverrideMs;
        try
        {
            const d = (MonoTime.currTime - e.startedAt).total!"msecs";
            return d > 0 ? (d > uint.max ? uint.max : cast(uint) d) : 0;
        }
        catch (Exception)
        {
            return 0;
        }
    }
}

/// RAII scoped load trace guard. Finishes and logs duration automatically when leaving scope.
struct LoadTraceScope
{
    private LoadRegistry* _reg;
    string zoneId;
    private bool _finished;

    this(LoadRegistry* reg, string zoneId, string title = "", LoadingScope scope_ = LoadingScope.dataZone,
        bool explicitLoader = false, string subtreeHash = "") @trusted nothrow
    {
        _reg = reg;
        this.zoneId = zoneId;
        if (_reg !is null)
            _reg.beginTrace(zoneId, title, scope_, explicitLoader, subtreeHash);
    }

    @disable this(this);

    void step(string label, string detail = "") @trusted nothrow
    {
        if (_reg !is null && !_finished)
            _reg.pushStep(zoneId, label, LoadStepState.active, detail);
    }

    void completeStep(string label = "") @trusted nothrow
    {
        if (_reg !is null && !_finished)
            _reg.completeStep(zoneId, label);
    }

    uint finish(bool completed = true, string errorText = "") @trusted nothrow
    {
        if (_finished || _reg is null)
            return 0;
        _finished = true;
        return _reg.finishTrace(zoneId, completed, errorText);
    }

    ~this() @trusted nothrow
    {
        if (!_finished && _reg !is null)
            _reg.finishTrace(zoneId, true);
    }
}

/// Keep only the most recent `maxVisible` steps (preferring active/failed and recent completed lines).
const(LoadStep)[] selectVisibleLoadSteps(const(LoadStep)[] steps, size_t maxVisible = 5) @safe pure nothrow
{
    if (steps.length <= maxVisible || maxVisible == 0)
        return steps;
    return steps[$ - maxVisible .. $];
}

/// Format elapsed milliseconds concisely (`"420ms"`, `"2.4s"`, `"1m 07s"`).
string formatLoadElapsed(uint ms) @safe pure nothrow
{
    if (ms < 1000)
        return uintToStr(ms) ~ "ms";
    if (ms < 60_000)
    {
        const uint tenths = (ms + 50) / 100;
        return uintToStr(tenths / 10) ~ "." ~ uintToStr(tenths % 10) ~ "s";
    }
    const uint secs = ms / 1000;
    const uint m = secs / 60;
    const uint s = secs % 60;
    return uintToStr(m) ~ "m " ~ (s < 10 ? "0" : "") ~ uintToStr(s) ~ "s";
}

// ---------------------------------------------------------------------------
// Unit tests
// ---------------------------------------------------------------------------

unittest
{
    // VCS URL sanitization strips credentials, converts SSH remotes, rejects file:// and localhost.
    assert(sanitizeVcsRepoUrl("git@github.com:dlang-supplemental/dui.git") == "https://github.com/dlang-supplemental/dui");
    assert(sanitizeVcsRepoUrl("ssh://git@github.com/org/app.git") == "https://github.com/org/app");
    assert(sanitizeVcsRepoUrl("https://user:secret-token@github.com/org/app.git/") == "https://github.com/org/app");
    assert(sanitizeVcsRepoUrl("file:///Z:/secret/local") == "");
    assert(sanitizeVcsRepoUrl("https://localhost:3000/org/app") == "");
    assert(deriveIssueReportUrl("https://github.com/dlang-supplemental/dui") == "https://github.com/dlang-supplemental/dui/issues");
    assert(deriveIssueReportUrl("https://gitlab.com/org/proj") == "https://gitlab.com/org/proj/-/issues");
    assert(deriveIssueReportUrl("https://codeberg.org/org/proj") == "https://codeberg.org/org/proj/issues");

    enum gitCfg = `[core]
    repositoryformatversion = 0
[remote "origin"]
    url = git@github.com:acme/security-ui.git
    fetch = +refs/heads/*:refs/remotes/origin/*
`;
    enum ctVcs = parseGitConfigVcsMetadata(gitCfg, true);
    static assert(ctVcs.repoUrl == "https://github.com/acme/security-ui");
    static assert(ctVcs.issuesUrl == "https://github.com/acme/security-ui/issues");
    static assert(ctVcs.hostKind == "github");

    const disabledVcs = parseGitConfigVcsMetadata(gitCfg, false);
    assert(!disabledVcs.allowed && disabledVcs.repoUrl == "" && disabledVcs.source == "disabled");
}

unittest
{
    // Merkle dependency graph hashing + selective descendant invalidation.
    SlowLoadPolicy pol;
    pol.minSamples = 3;
    pol.slowThresholdMs = 1000;

    LoadDepNode[] g1 = [
        LoadDepNode("page.history", "", "Protection History", "history.d", 10, "h_page", ["fn.queryEvents"]),
        LoadDepNode("fn.queryEvents", "page.history", "Query events", "history.d", 40, "h_query_v1", ["fn.parseLog"]),
        LoadDepNode("fn.parseLog", "fn.queryEvents", "Parse log", "parser.d", 12, "h_parse_v1", []),
        LoadDepNode("page.settings", "", "Settings", "settings.d", 10, "h_set_v1", []),
    ];

    LoadMetricsStore store;
    store.appName = "sec-ui";
    auto r0 = reconcileLoadMetrics(store, g1, pol);
    assert(r0.newNodes.length == 4);

    // Record 3 slow runs on protection history and 3 fast runs on settings.
    const hHist = computeSubtreeFingerprint("page.history", g1);
    const hSet = computeSubtreeFingerprint("page.settings", g1);
    LoadStep[] steps = [LoadStep("s1", "Querying history…", LoadStepState.done, 7100)];
    foreach (_; 0 .. 3)
    {
        store.recordSample("page.history", 7100, steps, hHist, false, "Protection History", pol);
        store.recordSample("page.settings", 120, null, hSet, false, "Settings", pol);
    }
    assert(store.find("page.history").p95Ms == 7100);
    assert(store.find("page.history").sampleCount == 3);

    // Round-trip KDL serialization and verify CTFE parsing!
    const kdl = formatLoadMetricsKdl(store);
    LoadMetricsStore loaded;
    parseLoadMetricsKdl(kdl, loaded);
    assert(loaded.stats.length == 4);
    assert(loaded.find("page.history").p95Ms == 7100);
    assert(loaded.find("page.history").sampleCount == 3);
    assert(loaded.find("page.settings").meanMs == 120);

    // Now change ONLY leaf descendant `fn.parseLog` -> `page.history` & `fn.queryEvents` MUST invalidate,
    // while unrelated `page.settings` MUST stay preserved!
    LoadDepNode[] g2 = [
        LoadDepNode("page.history", "", "Protection History", "history.d", 10, "h_page", ["fn.queryEvents"]),
        LoadDepNode("fn.queryEvents", "page.history", "Query events", "history.d", 40, "h_query_v1", ["fn.parseLog"]),
        LoadDepNode("fn.parseLog", "fn.queryEvents", "Parse log", "parser.d", 12, "h_parse_v2", []),
        LoadDepNode("page.settings", "", "Settings", "settings.d", 10, "h_set_v1", []),
    ];
    auto r1 = reconcileLoadMetrics(loaded, g2, pol);
    assert(containsStr(r1.invalidated, "page.history"));
    assert(containsStr(r1.invalidated, "fn.queryEvents"));
    assert(containsStr(r1.invalidated, "fn.parseLog"));
    assert(containsStr(r1.preserved, "page.settings"));
    assert(loaded.find("page.history").needsRemeasure);
    assert(loaded.find("page.history").sampleCount == 0);
    assert(loaded.find("page.history").lastInvalidatedFrom.indexOf("fn.parseLog") >= 0);
    assert(loaded.find("page.settings").sampleCount == 3);
}

unittest
{
    // LoadRegistry delayed querying, auto-warning insertion, and explicit override.
    LoadRegistry reg;
    reg.policy.delayShowMs = 250;
    reg.policy.slowThresholdMs = 1000;
    reg.policy.minSamples = 3;
    reg.configure("sec-ui", parseGitConfigVcsMetadata("[remote \"origin\"]\nurl = https://github.com/acme/sec-ui.git\n"));

    // Fast unknown zone (<250ms): no flash!
    reg.beginTrace("history", "Protection History", LoadingScope.dataZone, false);
    reg.setTraceElapsedForTest("history", 80);
    assert(!reg.evaluate("history").showLoader);

    // Crosses delay threshold (>250ms): show loader, no warning yet (not enough slow samples).
    reg.setTraceElapsedForTest("history", 400);
    auto d1 = reg.evaluate("history");
    assert(d1.showLoader && !d1.showAutoWarning && !d1.predictedSlow);
    reg.finishTrace("history");

    // Accumulate 3 slow samples.
    foreach (_; 0 .. 3)
        reg.recordMeasured("history", 6800, null, false, "Protection History");

    // Next load is immediately predicted slow (even at 10ms) and triggers auto-warning with issue link!
    reg.beginTrace("history", "Protection History", LoadingScope.dataZone, false);
    reg.pushStep("history", "Connecting to security service…");
    reg.pushStep("history", "Querying protection events…");
    reg.setTraceElapsedForTest("history", 10);
    auto snap = reg.snapshot("history");
    assert(snap.decision.predictedSlow);
    assert(snap.decision.showLoader);
    assert(snap.decision.showAutoWarning);
    assert(snap.decision.reportUrl == "https://github.com/acme/sec-ui/issues");
    assert(snap.steps.length == 2);
    assert(snap.steps[0].state == LoadStepState.done);
    assert(snap.steps[1].state == LoadStepState.active);
    assert(reg.hasActiveAutoOverlay());
    reg.finishTrace("history");
    assert(!reg.hasActiveAutoOverlay());

    // Elapsed formatter
    assert(formatLoadElapsed(420) == "420ms");
    assert(formatLoadElapsed(2400) == "2.4s");
    assert(formatLoadElapsed(67000) == "1m 07s");
}
