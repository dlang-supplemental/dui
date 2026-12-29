/// Compile-time introspection, implicit load-guard instrumentation, and build-time
/// source call-dependency analysis for DUI contextual loading screens.
///
/// Key concepts:
/// 1. UDAs (`@dataZone`, `@loadStep`, `@dependsOn`, `@noAutoLoading`) annotate pages,
///    components, and data-fetch functions.
/// 2. Compile-time introspection (`extractLoadDepGraph!Target`, `compileTimeLoadAdvisory`)
///    builds a dependency graph inside CTFE, parses prior runtime `.dui/load-metrics.kdl`,
///    invalidates any step whose own hash or descendant hash changed, and embeds sanitized
///    VCS repository metadata (respecting opt-out).
/// 3. Implicit programming (`implicitLoadCall!fn`, `mixin AutoLoadInstrumentation!Target`)
///    automatically inserts timing, step logging, and slow-load guard activation around
///    annotated functions without manual boilerplate.
/// 4. Source-level analyzer (`analyzeProjectLoadMetrics`) scans `.d` files for real function
///    bodies & direct call edges, computes normalized FNV-1a body hashes, reconciles
///    `.dui/load-metrics.kdl`, and writes an advisory file for both compiler and Studio.
module dui.load_introspect;

import dui.load_metrics;
import std.algorithm : canFind, sort;
import std.file : dirEntries, exists, isDir, mkdirRecurse, readText, SpanMode, write;
import std.path : buildNormalizedPath, buildPath, dirName, relativePath;
import std.string : endsWith, indexOf, replace, splitLines, startsWith, strip;
import std.traits : hasUDA, getUDAs, isCallable, ReturnType, Parameters;

// ---------------------------------------------------------------------------
// Introspection UDAs
// ---------------------------------------------------------------------------

/// Marks a page loader, data zone, or microservice slot for automatic load tracking.
struct dataZone
{
    string id;
    string label = "";
    LoadingScope scope_ = LoadingScope.dataZone;
    uint slowThresholdMs = 0;
    bool explicitLoader = false;
}

/// Marks a helper function as a named step inside a loading zone.
struct loadStep
{
    string label;
    string zoneId = "";
}

/// Declares direct callee/dependency node IDs for compile-time Merkle graph hashing.
struct dependsOn
{
    string[] callees;
}

/// Opt out of automatic warning insertion when a long-running operation is intentional.
struct noAutoLoading
{
}

// ---------------------------------------------------------------------------
// Compile-time introspection helpers (CTFE-compatible)
// ---------------------------------------------------------------------------

private string stripLeadingDot(string s) @safe pure nothrow
{
    return s.startsWith(".") ? s[1 .. $] : s;
}

/// Extract a compile-time `LoadDepNode[]` graph from all `@dataZone` / `@loadStep` members of `Target`.
LoadDepNode[] extractLoadDepGraph(Target)() @safe pure
{
    LoadDepNode[] nodes;

    static foreach (memberName; __traits(allMembers, Target))
    {
        static if (__traits(compiles, __traits(getMember, Target, memberName))
            && memberName != "this" && memberName != "__ctor" && memberName != "__dtor"
            && memberName != "__xdtor" && memberName != "Monitor")
        {
            static if (hasUDA!(__traits(getMember, Target, memberName), dataZone)
                || hasUDA!(__traits(getMember, Target, memberName), loadStep))
            {
                {{
                    LoadDepNode nd;
                    string zoneId = memberName;
                    string label = memberName;
                    string parentId = "";

                    static if (hasUDA!(__traits(getMember, Target, memberName), dataZone))
                    {
                        enum dz = getUDAs!(__traits(getMember, Target, memberName), dataZone)[0];
                        if (dz.id.length)
                            zoneId = dz.id;
                        if (dz.label.length)
                            label = dz.label;
                    }
                    static if (hasUDA!(__traits(getMember, Target, memberName), loadStep))
                    {
                        enum ls = getUDAs!(__traits(getMember, Target, memberName), loadStep)[0];
                        if (ls.label.length)
                            label = ls.label;
                        if (ls.zoneId.length)
                            parentId = ls.zoneId;
                    }

                    nd.id = zoneId;
                    nd.parentId = parentId;
                    nd.label = label;
                    static if (__traits(compiles, __traits(getLocation, __traits(getMember, Target, memberName))))
                    {
                        enum loc = __traits(getLocation, __traits(getMember, Target, memberName));
                        nd.sourceFile = loc[0];
                        nd.sourceLine = loc[1];
                    }

                    // Signature + attribute fingerprint (source-body hash is merged by `analyzeProjectLoadMetrics`).
                    const sigText = typeof(__traits(getMember, Target, memberName)).stringof
                        ~ "|" ~ memberName ~ "|" ~ label ~ "|" ~ parentId;
                    nd.bodyHash = fnv1a64Hex(sigText);

                    static if (hasUDA!(__traits(getMember, Target, memberName), dependsOn))
                    {
                        enum dep = getUDAs!(__traits(getMember, Target, memberName), dependsOn)[0];
                        foreach (c; dep.callees)
                            nd.callees ~= c;
                    }
                    nodes ~= nd;
                }}
            }
        }
    }
    return nodes;
}

/// Result produced at compile time (CTFE) combining prior runtime metrics, graph diff, and VCS URL.
struct CompileTimeLoadAdvisory
{
    VcsRepoMetadata vcs;
    LoadDepNode[] graph;
    ReconcileResult reconciled;
    ComponentLoadStats[] activeSlowZones;
    string compilerWarningText;
    string serializedMetricsKdl;
}

/// Compile-time advisory evaluator: parses previous `metricsKdl` and optional `.git/config`
/// inside CTFE, reconciles against the introspected dependency graph, invalidates changed steps
/// or descendants, and formats concise compiler warnings for unresolved slow zones.
CompileTimeLoadAdvisory compileTimeLoadAdvisory(Target)(
    string metricsKdl,
    string gitConfigContent = "",
    bool allowVcsMetadata = true,
    SlowLoadPolicy policy = SlowLoadPolicy.init) @safe pure
{
    CompileTimeLoadAdvisory adv;
    adv.vcs = gitConfigContent.length
        ? parseGitConfigVcsMetadata(gitConfigContent, allowVcsMetadata)
        : VcsRepoMetadata("", "", "none", allowVcsMetadata ? "none" : "disabled", allowVcsMetadata);
    adv.graph = extractLoadDepGraph!Target();

    LoadMetricsStore store;
    if (metricsKdl.length)
        parseLoadMetricsKdl(metricsKdl, store);
    if (allowVcsMetadata && adv.vcs.repoUrl.length)
        store.vcs = adv.vcs;

    adv.reconciled = reconcileLoadMetrics(store, adv.graph, policy);

    string warns;
    foreach (zoneId; adv.reconciled.activeSlowZones)
    {
        if (auto st = store.find(zoneId))
        {
            adv.activeSlowZones ~= st.dup();
            if (!st.hasExplicitLoader)
            {
                warns ~= "[DUI LoadGuard] Slow zone '" ~ st.zoneId ~ "' (p95="
                    ~ formatLoadElapsed(st.p95Ms) ~ ", samples=" ~ toStringSimple(st.sampleCount)
                    ~ ") has no explicit contextual loader; DUI will auto-insert a loading warning screen.\n";
            }
        }
    }
    foreach (inv; adv.reconciled.invalidated)
    {
        if (auto st = store.find(inv))
        {
            warns ~= "[DUI LoadGuard] Reset stale metrics for '" ~ inv ~ "' ("
                ~ st.lastInvalidatedFrom ~ ").\n";
        }
    }
    adv.compilerWarningText = warns;
    adv.serializedMetricsKdl = formatLoadMetricsKdl(store);
    return adv;
}

private string toStringSimple(uint v) @safe pure nothrow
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

// ---------------------------------------------------------------------------
// Implicit programming wrappers (auto-insert timing & loading guard calls)
// ---------------------------------------------------------------------------

/// Implicitly wraps a callable `fn` using its `@dataZone`, `@loadStep`, and `@noAutoLoading` UDAs.
/// Automatically starts a trace scope, pushes step context, catches failures, records duration,
/// and lets DUI's auto-warning guard protect the user when repeated slow loads occur.
auto implicitLoadCall(alias fn, Args...)(ref LoadRegistry reg, auto ref Args args)
    if (isCallable!fn)
{
    enum string id = () {
        static if (hasUDA!(fn, dataZone))
        {
            enum dz = getUDAs!(fn, dataZone)[0];
            if (dz.id.length)
                return dz.id;
        }
        static if (hasUDA!(fn, loadStep))
        {
            enum ls = getUDAs!(fn, loadStep)[0];
            if (ls.zoneId.length)
                return ls.zoneId;
        }
        return __traits(identifier, fn);
    }();

    enum string label = () {
        static if (hasUDA!(fn, dataZone))
        {
            enum dz = getUDAs!(fn, dataZone)[0];
            if (dz.label.length)
                return dz.label;
        }
        static if (hasUDA!(fn, loadStep))
        {
            enum ls = getUDAs!(fn, loadStep)[0];
            if (ls.label.length)
                return ls.label;
        }
        return __traits(identifier, fn);
    }();

    enum LoadingScope scopeKind = () {
        static if (hasUDA!(fn, dataZone))
            return getUDAs!(fn, dataZone)[0].scope_;
        else
            return LoadingScope.dataZone;
    }();

    enum bool explicit = () {
        static if (hasUDA!(fn, noAutoLoading))
            return true;
        else static if (hasUDA!(fn, dataZone))
            return getUDAs!(fn, dataZone)[0].explicitLoader;
        else
            return false;
    }();

    enum string stepLabel = () {
        static if (hasUDA!(fn, loadStep))
            return getUDAs!(fn, loadStep)[0].label;
        else
            return "Loading " ~ label ~ "…";
    }();

    enum bool isParentStep = hasUDA!(fn, loadStep) && !hasUDA!(fn, dataZone);

    static if (isParentStep)
    {
        reg.pushStep(id, stepLabel, LoadStepState.active);
        try
        {
            static if (is(ReturnType!fn == void))
            {
                fn(args);
                reg.completeStep(id, stepLabel);
                return;
            }
            else
            {
                auto r = fn(args);
                reg.completeStep(id, stepLabel);
                return r;
            }
        }
        catch (Throwable t)
        {
            reg.pushStep(id, stepLabel, LoadStepState.failed, t.msg);
            throw t;
        }
    }
    else
    {
        auto guard = reg.scoped(id, label, scopeKind, explicit);
        guard.step(stepLabel);
        try
        {
            static if (is(ReturnType!fn == void))
            {
                fn(args);
                guard.finish(true);
                return;
            }
            else
            {
                auto r = fn(args);
                guard.finish(true);
                return r;
            }
        }
        catch (Throwable t)
        {
            guard.finish(false, t.msg);
            throw t;
        }
    }
}

/// Mixin template that generates `__loadGuarded_<name>` wrappers automatically for every
/// `@dataZone` and `@loadStep` member function inside `Target` (implicit programming).
mixin template AutoLoadInstrumentation(alias Target)
{
    static foreach (mName; __traits(allMembers, Target))
    {
        static if (__traits(compiles, __traits(getMember, Target, mName))
            && (hasUDA!(__traits(getMember, Target, mName), dataZone)
                || hasUDA!(__traits(getMember, Target, mName), loadStep)))
        {
            mixin(
                "auto __loadGuarded_" ~ mName ~ "(Args...)(ref LoadRegistry __duiReg, auto ref Args __duiArgs) { "
                ~ "return implicitLoadCall!(Target." ~ mName ~ ")(__duiReg, __duiArgs); }"
            );
        }
    }
}

// ---------------------------------------------------------------------------
// Build-time source file call-dependency analyzer (scans real `.d` bodies!)
// ---------------------------------------------------------------------------

private string normalizeSourceSlice(string body_) @safe pure nothrow
{
    // Strip single-line comments, block comments, and collapse whitespace so formatting edits
    // don't spuriously invalidate load metrics while real logic/call changes do!
    char[] out_;
    out_.reserve(body_.length);
    bool inLineComment = false;
    bool inBlockComment = false;
    bool inStr = false;
    char quoteChar = 0;
    bool prevSpace = true;

    for (size_t i = 0; i < body_.length; i++)
    {
        const char c = body_[i];
        const char next = (i + 1 < body_.length) ? body_[i + 1] : 0;

        if (inLineComment)
        {
            if (c == '\n')
            {
                inLineComment = false;
                if (!prevSpace) { out_ ~= ' '; prevSpace = true; }
            }
            continue;
        }
        if (inBlockComment)
        {
            if (c == '*' && next == '/')
            {
                inBlockComment = false;
                i++;
            }
            continue;
        }
        if (inStr)
        {
            out_ ~= c;
            if (c == '\\' && i + 1 < body_.length)
            {
                i++;
                out_ ~= body_[i];
            }
            else if (c == quoteChar)
                inStr = false;
            prevSpace = false;
            continue;
        }
        if (c == '/' && next == '/') { inLineComment = true; i++; continue; }
        if (c == '/' && next == '*') { inBlockComment = true; i++; continue; }
        if (c == '"' || c == '\'') { inStr = true; quoteChar = c; out_ ~= c; prevSpace = false; continue; }

        if (c == ' ' || c == '\t' || c == '\r' || c == '\n')
        {
            if (!prevSpace) { out_ ~= ' '; prevSpace = true; }
        }
        else
        {
            out_ ~= c;
            prevSpace = false;
        }
    }
    return out_.idup.strip;
}

private bool isIdentChar(char c) @safe @nogc pure nothrow
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
}

private string extractQuotedArg(string attrLine, string attrName) @safe pure nothrow
{
    const idx = attrLine.indexOf("@" ~ attrName ~ "(");
    if (idx < 0)
        return "";
    const q1 = attrLine.indexOf('"', idx + attrName.length + 2);
    if (q1 < 0)
        return "";
    const q2 = attrLine.indexOf('"', q1 + 1);
    if (q2 < 0)
        return "";
    return attrLine[q1 + 1 .. q2];
}

private struct ParsedSourceFunc
{
    LoadDepNode node;
    string fnName;
    string bodyText;
    bool tracked;
}

private bool isNonFuncKeyword(string id) @safe @nogc pure nothrow
{
    switch (id)
    {
    case "if":
    case "else":
    case "for":
    case "foreach":
    case "foreach_reverse":
    case "while":
    case "do":
    case "switch":
    case "case":
    case "catch":
    case "finally":
    case "return":
    case "assert":
    case "unittest":
    case "version":
    case "debug":
    case "synchronized":
    case "scope":
    case "mixin":
    case "typeof":
    case "sizeof":
    case "alignof":
    case "pragma":
    case "struct":
    case "class":
    case "enum":
    case "interface":
    case "union":
    case "template":
    case "alias":
    case "import":
    case "new":
    case "cast":
    case "is":
    case "in":
    case "out":
    case "throw":
    case "static":
    case "with":
    case "super":
    case "this":
    case "writeln":
    case "writefln":
        return true;
    default:
        return false;
    }
}

/// Heuristic check for a plain (unannotated) D function definition line.
private bool looksLikePlainFuncSignature(string trimmedLine, out string fnName) @safe pure nothrow
{
    fnName = "";
    if (!trimmedLine.length)
        return false;
    if (trimmedLine.startsWith("//") || trimmedLine.startsWith("/*") || trimmedLine.startsWith("*")
        || trimmedLine.startsWith("@") || trimmedLine.startsWith("import ") || trimmedLine.startsWith("module ")
        || trimmedLine.startsWith("enum ") || trimmedLine.startsWith("alias ") || trimmedLine.startsWith("return ")
        || trimmedLine.startsWith("assert(") || trimmedLine.startsWith("pragma(") || trimmedLine.startsWith("version")
        || trimmedLine.startsWith("debug") || trimmedLine.startsWith("unittest") || trimmedLine.startsWith("mixin")
        || trimmedLine.startsWith("struct ") || trimmedLine.startsWith("class ") || trimmedLine.startsWith("interface ")
        || trimmedLine.startsWith("union ") || trimmedLine.startsWith("template ") || trimmedLine.startsWith("else")
        || trimmedLine.startsWith("auto ") || trimmedLine.startsWith("const ") || trimmedLine.startsWith("immutable "))
    {
        // Note: allow `auto foo(...) {` only when there is no `=` before `(`.
        if (!trimmedLine.startsWith("auto ") && !trimmedLine.startsWith("const ") && !trimmedLine.startsWith("immutable "))
            return false;
    }

    const paren = trimmedLine.indexOf('(');
    if (paren <= 1)
        return false;
    const eqIdx = trimmedLine.indexOf('=');
    if (eqIdx >= 0 && eqIdx < paren)
        return false;
    const semiIdx = trimmedLine.indexOf(';');
    if (semiIdx >= 0 && semiIdx < paren)
        return false;

    // Require a return-type token before `fnName(`.
    ptrdiff_t endId = paren - 1;
    while (endId >= 0 && trimmedLine[endId] == ' ')
        endId--;
    // Handle optional template parameter list `foo!(T)(...)`? Keep simple: identifier immediately before `(`.
    ptrdiff_t startId = endId;
    while (startId >= 0 && isIdentChar(trimmedLine[startId]))
        startId--;
    if (endId < startId + 1)
        return false;
    const candidate = trimmedLine[startId + 1 .. endId + 1];
    if (!candidate.length || isNonFuncKeyword(candidate))
        return false;
    if (candidate[0] >= '0' && candidate[0] <= '9')
        return false;

    // Must have non-whitespace token (return type) before candidate.
    if (startId < 0)
        return false;
    bool sawTypeChar = false;
    for (ptrdiff_t k = startId; k >= 0; k--)
    {
        if (trimmedLine[k] != ' ' && trimmedLine[k] != '\t')
        {
            const char tc = trimmedLine[k];
            if (tc == '.' || tc == '!' || tc == ',' || tc == '(' || tc == '{' || tc == ':')
                return false;
            sawTypeChar = true;
            break;
        }
    }
    if (!sawTypeChar)
        return false;

    fnName = candidate;
    return true;
}

private bool extractFuncBody(string src, size_t startByte, out string bodyText, out size_t closeByte) @safe pure nothrow
{
    bodyText = "";
    closeByte = startByte;
    size_t openPos = size_t.max;
    for (size_t k = startByte; k < src.length; k++)
    {
        if (src[k] == ';')
            return false;
        if (src[k] == '{')
        {
            openPos = k;
            break;
        }
    }
    if (openPos == size_t.max)
        return false;

    int depth = 0;
    bool inStr = false;
    char q = 0;
    bool inLine = false;
    bool inBlock = false;
    for (size_t k = openPos; k < src.length; k++)
    {
        const char c = src[k];
        const char next = (k + 1 < src.length) ? src[k + 1] : 0;
        if (inLine) { if (c == '\n') inLine = false; continue; }
        if (inBlock) { if (c == '*' && next == '/') { inBlock = false; k++; } continue; }
        if (inStr)
        {
            if (c == '\\' && k + 1 < src.length) { k++; continue; }
            if (c == q) inStr = false;
            continue;
        }
        if (c == '/' && next == '/') { inLine = true; k++; continue; }
        if (c == '/' && next == '*') { inBlock = true; k++; continue; }
        if (c == '"' || c == '\'') { inStr = true; q = c; continue; }
        if (c == '{')
            depth++;
        else if (c == '}')
        {
            depth--;
            if (depth == 0)
            {
                bodyText = src[openPos .. k + 1];
                closeByte = k + 1;
                return true;
            }
        }
    }
    return false;
}

private ParsedSourceFunc[] parseDSourceFunctions(string src, string filePath = "") @safe pure
{
    ParsedSourceFunc[] funcs;
    auto lines = src.splitLines();

    size_t[] lineOffsets;
    lineOffsets.length = lines.length;
    size_t pos = 0;
    foreach (i, ln; lines)
    {
        lineOffsets[i] = pos;
        pos += ln.length + 1;
        if (pos <= src.length && src[pos - 1] == '\r')
            pos++;
    }

    bool inUnittest = false;
    int utDepth = 0;

    for (size_t i = 0; i < lines.length; i++)
    {
        const s = lines[i].strip;

        // Skip unittest blocks so test helpers do not pollute the call graph.
        if (inUnittest)
        {
            foreach (char c; s)
            {
                if (c == '{') utDepth++;
                else if (c == '}') utDepth--;
            }
            if (utDepth <= 0)
                inUnittest = false;
            continue;
        }
        if (s == "unittest" || s.startsWith("unittest {") || s.startsWith("unittest{"))
        {
            inUnittest = true;
            utDepth = 0;
            foreach (char c; s)
            {
                if (c == '{') utDepth++;
                else if (c == '}') utDepth--;
            }
            if (utDepth == 0 && s.indexOf('{') >= 0)
                inUnittest = false;
            continue;
        }

        const bool isAnnotated = s.indexOf("@dataZone(") >= 0 || s.indexOf("@loadStep(") >= 0;
        if (isAnnotated)
        {
            string zoneId = extractQuotedArg(s, "dataZone");
            string stepLabel = extractQuotedArg(s, "loadStep");
            string label = stepLabel.length ? stepLabel : zoneId;

            size_t sigLine = i;
            while (sigLine < lines.length && sigLine < i + 6)
            {
                const sl = lines[sigLine].strip;
                if (sl.indexOf("@loadStep(") >= 0 && !stepLabel.length)
                    stepLabel = extractQuotedArg(sl, "loadStep");
                if (sl.indexOf("@dataZone(") >= 0 && !zoneId.length)
                    zoneId = extractQuotedArg(sl, "dataZone");
                if (sl.indexOf('(') >= 0 && !sl.startsWith("@"))
                    break;
                sigLine++;
            }
            if (sigLine >= lines.length)
                continue;

            const sigText = lines[sigLine];
            const paren = sigText.indexOf('(');
            if (paren <= 0)
                continue;
            ptrdiff_t endId = paren - 1;
            while (endId >= 0 && sigText[endId] == ' ')
                endId--;
            ptrdiff_t startId = endId;
            while (startId >= 0 && isIdentChar(sigText[startId]))
                startId--;
            if (endId < startId + 1)
                continue;
            const fnName = sigText[startId + 1 .. endId + 1];
            if (!fnName.length || isNonFuncKeyword(fnName))
                continue;

            string bodyText;
            size_t closeByte;
            extractFuncBody(src, lineOffsets[sigLine], bodyText, closeByte);

            const normBody = normalizeSourceSlice(bodyText);
            ParsedSourceFunc pf;
            pf.fnName = fnName;
            pf.bodyText = normBody;
            pf.tracked = true;
            pf.node.id = zoneId.length ? zoneId : fnName;
            pf.node.label = label.length ? label : fnName;
            pf.node.sourceFile = filePath;
            pf.node.sourceLine = cast(uint)(sigLine + 1);
            pf.node.bodyHash = fnv1a64Hex(fnName ~ "|" ~ normBody);
            funcs ~= pf;
            i = sigLine;
            continue;
        }

        // Plain unannotated helper function (enables transitive descendant invalidation).
        string plainName;
        if (looksLikePlainFuncSignature(s, plainName))
        {
            string bodyText;
            size_t closeByte;
            if (!extractFuncBody(src, lineOffsets[i], bodyText, closeByte))
                continue;

            const normBody = normalizeSourceSlice(bodyText);
            ParsedSourceFunc pf;
            pf.fnName = plainName;
            pf.bodyText = normBody;
            pf.tracked = false;
            pf.node.id = plainName;
            pf.node.label = plainName;
            pf.node.sourceFile = filePath;
            pf.node.sourceLine = cast(uint)(i + 1);
            pf.node.bodyHash = fnv1a64Hex(plainName ~ "|" ~ normBody);
            funcs ~= pf;
        }
    }
    return funcs;
}

private void resolveCallEdges(ref ParsedSourceFunc[] funcs) @safe pure
{
    foreach (ref caller; funcs)
    {
        foreach (ref callee; funcs)
        {
            if (callee.fnName == caller.fnName)
                continue;
            const callPat = callee.fnName ~ "(";
            size_t searchFrom = 0;
            while (searchFrom < caller.bodyText.length)
            {
                const rel = caller.bodyText[searchFrom .. $].indexOf(callPat);
                if (rel < 0)
                    break;
                const hit = searchFrom + cast(size_t) rel;
                const bool boundaryOk = (hit == 0) || !isIdentChar(caller.bodyText[hit - 1]);
                if (boundaryOk && !caller.node.callees.canFind(callee.node.id))
                {
                    caller.node.callees ~= callee.node.id;
                    break;
                }
                searchFrom = hit + 1;
            }
        }
    }
}

/// Extract annotated (`@dataZone` / `@loadStep`) AND plain unannotated helper functions,
/// normalized body hashes, and call edges from a D source string.
LoadDepNode[] scanDSourceForLoadGraph(string src, string filePath = "") @safe pure
{
    auto funcs = parseDSourceFunctions(src, filePath);
    resolveCallEdges(funcs);

    LoadDepNode[] out_;
    out_.length = funcs.length;
    foreach (idx, ref f; funcs)
        out_[idx] = f.node;
    return out_;
}

/// Result returned by `analyzeProjectLoadMetrics` (for build scripts, CLI tools, and DUI Designer).
struct ProjectLoadAnalysisResult
{
    string metricsPath;
    string advisoryPath;
    VcsRepoMetadata vcs;
    LoadDepNode[] graph;
    ReconcileResult reconciled;
    string[] warnings;
    LoadMetricsStore store;
}

/// Build-time analyzer: scans all `.d` files under `sourceSubdir`, builds the normalized-body
/// call dependency graph, reads `.dui/load-metrics.kdl`, invalidates stale slow-load stats
/// when a zone or any descendant changed, reads sanitized VCS metadata if `allowVcsMetadata`,
/// and writes updated metrics + advisory files.
ProjectLoadAnalysisResult analyzeProjectLoadMetrics(
    string projectRoot,
    string sourceSubdir = "source",
    bool allowVcsMetadata = true,
    bool writeOutputs = true,
    SlowLoadPolicy policy = SlowLoadPolicy.init) @trusted
{
    ProjectLoadAnalysisResult res;
    res.metricsPath = buildPath(projectRoot, ".dui", "load-metrics.kdl");
    res.advisoryPath = buildPath(projectRoot, ".dui", "load-advisory.kdl");

    // 1. Read VCS metadata if allowed (Git, Jujutsu, Mercurial)
    const gitCfgPath = buildPath(projectRoot, ".git", "config");
    const jjGitCfgPath = buildPath(projectRoot, ".jj", "repo", "store", "git", "config");
    const hgRcPath = buildPath(projectRoot, ".hg", "hgrc");
    if (allowVcsMetadata && exists(gitCfgPath))
    {
        try
            res.vcs = parseGitConfigVcsMetadata(readText(gitCfgPath), true);
        catch (Exception)
        {
        }
    }
    else if (allowVcsMetadata && exists(jjGitCfgPath))
    {
        try
        {
            res.vcs = parseGitConfigVcsMetadata(readText(jjGitCfgPath), true);
            if (res.vcs.repoUrl.length)
            {
                res.vcs.vcsKind = VcsKind.jujutsu;
                res.vcs.source = "jj-git-config";
            }
        }
        catch (Exception)
        {
        }
    }
    else if (allowVcsMetadata && exists(hgRcPath))
    {
        try
            res.vcs = parseMercurialHgrcVcsMetadata(readText(hgRcPath), true);
        catch (Exception)
        {
        }
    }
    else
    {
        res.vcs.allowed = allowVcsMetadata;
        res.vcs.source = allowVcsMetadata ? "none" : "disabled";
    }

    // 2. Scan D source files for annotated zones + unannotated helpers, then resolve cross-file call edges
    ParsedSourceFunc[] allFuncs;
    string[] trackedIds;
    const scanDir = buildPath(projectRoot, sourceSubdir);
    if (exists(scanDir) && isDir(scanDir))
    {
        foreach (entry; dirEntries(scanDir, SpanMode.depth))
        {
            if (!entry.isFile || !entry.name.endsWith(".d"))
                continue;
            try
            {
                const rel = relativePath(entry.name, projectRoot).replace("\\", "/");
                auto found = parseDSourceFunctions(readText(entry.name), rel);
                foreach (ref pf; found)
                {
                    if (pf.tracked && !trackedIds.canFind(pf.node.id))
                        trackedIds ~= pf.node.id;
                    allFuncs ~= pf;
                }
            }
            catch (Exception)
            {
            }
        }
    }
    resolveCallEdges(allFuncs);
    foreach (ref pf; allFuncs)
        res.graph ~= pf.node.dup();

    // 3. Load prior runtime metrics and reconcile against new dependency graph
    res.store = loadLoadMetrics(res.metricsPath);
    if (allowVcsMetadata && res.vcs.repoUrl.length)
        res.store.vcs = res.vcs;
    res.reconciled = reconcileLoadMetrics(res.store, res.graph, policy);

    foreach (zoneId; res.reconciled.activeSlowZones)
    {
        if (auto st = res.store.find(zoneId))
        {
            if (!trackedIds.canFind(zoneId) && st.sampleCount == 0)
                continue;
            res.warnings ~= "SLOW_ZONE " ~ st.zoneId ~ " p95=" ~ formatLoadElapsed(st.p95Ms)
                ~ " samples=" ~ toStringSimple(st.sampleCount)
                ~ (st.hasExplicitLoader ? " (explicit loader present)" : " (auto-warning active)");
        }
    }
    foreach (inv; res.reconciled.invalidated)
    {
        if (!trackedIds.canFind(inv))
            continue;
        if (auto st = res.store.find(inv))
            res.warnings ~= "INVALIDATED " ~ inv ~ " (" ~ st.lastInvalidatedFrom ~ ")";
    }

    if (writeOutputs)
    {
        const duiDir = dirName(res.metricsPath);
        if (!exists(duiDir))
            mkdirRecurse(duiDir);
        saveLoadMetrics(res.store, res.metricsPath, true);
        write(res.advisoryPath, formatLoadMetricsKdl(res.store));
    }
    return res;
}

// ---------------------------------------------------------------------------
// Unit tests
// ---------------------------------------------------------------------------

unittest
{
    // Compile-time introspection + CTFE advisory + implicit instrumentation
    static struct SecurityHistoryService
    {
        @dataZone("protection-history", "Protection History")
        @dependsOn(["fetchEvents"])
        static int loadPage(int x) @safe
        {
            return fetchEvents(x);
        }

        @loadStep("Querying security events…", "protection-history")
        static int fetchEvents(int x) @safe
        {
            return x + 41;
        }
    }

    enum prevKdl = `
app-name "security-ui"
zone "protection-history" {
    label "Protection History"
    sample-count 4
    slow-count 4
    last-ms 6900
    mean-ms 6950
    p95-ms 7200
    max-ms 7200
    recent-ms 6800,6900,7000,7200
}
`;
    enum gitCfg = `[remote "origin"]
    url = git@github.com:acme/security-ui.git
`;
    enum ctAdv = compileTimeLoadAdvisory!SecurityHistoryService(prevKdl, gitCfg, true);
    static assert(ctAdv.graph.length == 2);
    static assert(ctAdv.vcs.repoUrl == "https://github.com/acme/security-ui");
    static assert(ctAdv.activeSlowZones.length == 1);
    static assert(ctAdv.activeSlowZones[0].zoneId == "protection-history");
    static assert(ctAdv.compilerWarningText.indexOf("auto-insert") >= 0);

    // Implicit programming wrapper records trace automatically!
    LoadRegistry reg;
    reg.policy.slowThresholdMs = 1000;
    reg.policy.minSamples = 3;
    const val = implicitLoadCall!(SecurityHistoryService.loadPage)(reg, 1);
    assert(val == 42);
    auto st = reg.store.find("protection-history");
    assert(st !is null && st.sampleCount == 1);

    // Mixin template generates __loadGuarded_* wrappers automatically!
    static struct MixinHost
    {
        mixin AutoLoadInstrumentation!SecurityHistoryService;
    }
    MixinHost host;
    const val2 = host.__loadGuarded_loadPage(reg, 2);
    assert(val2 == 43);
    assert(reg.store.find("protection-history").sampleCount == 2);
}

unittest
{
    // Real source-body scanner detects descendant code edits and ignores pure whitespace/comments!
    const srcV1 = `
module sample;
@dataZone("history", "Protection History")
int loadHistory() {
    return queryEvents();
}
@loadStep("Query events")
int queryEvents() {
    return 10; // initial
}
`;
    const srcCommentOnly = `
module sample;
@dataZone("history", "Protection History")
int loadHistory() {
    // just a comment added
    return queryEvents();
}
@loadStep("Query events")
int queryEvents() {
    return 10;   // reformatted comment
}
`;
    const srcDescendantEdited = `
module sample;
@dataZone("history", "Protection History")
int loadHistory() {
    return queryEvents();
}
@loadStep("Query events")
int queryEvents() {
    return 10 + fetchExtraRows();
}
`;
    const g1 = scanDSourceForLoadGraph(srcV1, "source/sample.d");
    const gComment = scanDSourceForLoadGraph(srcCommentOnly, "source/sample.d");
    const gEdited = scanDSourceForLoadGraph(srcDescendantEdited, "source/sample.d");

    assert(g1.length == 2);
    assert(g1[0].callees.canFind("queryEvents"));

    // Comment/whitespace changes keep identical subtree fingerprint!
    assert(computeSubtreeFingerprint("history", g1) == computeSubtreeFingerprint("history", gComment));
    // Editing descendant body changes parent subtree fingerprint!
    assert(computeSubtreeFingerprint("history", g1) != computeSubtreeFingerprint("history", gEdited));
}

unittest
{
    // 3-level transitive unannotated callee invalidation: loadHistory -> readEventLog -> parseXml
    const t1 = `
module deep;
@dataZone("history", "Protection History")
int loadHistory() {
    return readEventLog();
}
int readEventLog() {
    return parseXml();
}
int parseXml() {
    return 1; // v1
}
`;
    const tComment = `
module deep;
@dataZone("history", "Protection History")
int loadHistory() {
    return readEventLog();
}
int readEventLog() {
    return parseXml();
}
int parseXml() {
    /* formatting only */
    return 1;
}
`;
    const tLeafEdited = `
module deep;
@dataZone("history", "Protection History")
int loadHistory() {
    return readEventLog();
}
int readEventLog() {
    return parseXml();
}
int parseXml() {
    return 2 + extraScan();
}
`;
    const g1 = scanDSourceForLoadGraph(t1, "source/deep.d");
    const gC = scanDSourceForLoadGraph(tComment, "source/deep.d");
    const g2 = scanDSourceForLoadGraph(tLeafEdited, "source/deep.d");
    assert(g1.length == 3);
    assert(computeSubtreeFingerprint("history", g1) == computeSubtreeFingerprint("history", gC));
    assert(computeSubtreeFingerprint("history", g1) != computeSubtreeFingerprint("history", g2));
}

unittest
{
    // Multi-VCS discovery: Mercurial `.hg/hgrc` with Bitbucket remote
    import std.exception : collectException;
    import std.file : rmdirRecurse, tempDir;
    import std.process : thisProcessID;
    import std.conv : to;

    const root = buildPath(tempDir, "dui_hg_test_" ~ to!string(thisProcessID));
    scope (exit)
    {
        if (exists(root))
            collectException(rmdirRecurse(root));
    }
    mkdirRecurse(buildPath(root, ".hg"));
    mkdirRecurse(buildPath(root, "source"));
    write(buildPath(root, ".hg", "hgrc"), "[paths]\ndefault = ssh://hg@bitbucket.org/acme/hg-app\n");
    write(buildPath(root, "source", "app.d"), "@dataZone(\"home\", \"Home\")\nvoid loadHome() {}\n");

    auto res = analyzeProjectLoadMetrics(root, "source", true, false);
    assert(res.vcs.vcsKind == VcsKind.mercurial);
    assert(res.vcs.hostKind == "bitbucket");
    assert(res.vcs.repoUrl == "https://bitbucket.org/acme/hg-app");
    assert(res.vcs.issuesUrl == "https://bitbucket.org/acme/hg-app/issues");
}
