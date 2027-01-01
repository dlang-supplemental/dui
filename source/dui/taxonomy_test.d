/// Automated taxonomy, DAG acyclicity, and layer-boundary checks for `dui`.
module dui.taxonomy_test;

version (unittest):

import std.algorithm : canFind, endsWith, sort;
import std.file : dirEntries, exists, readText, SpanMode;
import std.path : baseName, buildNormalizedPath;
import std.regex : matchAll, regex;
import std.string : indexOf, replace, splitLines, startsWith, strip;

private enum string[] allowedRootModules = [
    "anim.d",
    "app.d",
    "backdrop_settings.d",
    "caret.d",
    "cli_launch.d",
    "clipboard.d",
    "color.d",
    "color_settings.d",
    "conformance.d",
    "engine_defaults.d",
    "focus.d",
    "gesture.d",
    "hybrid.d",
    "icons.d",
    "icons_lucide.d",
    "ink.d",
    "load_catalog.d",
    "load_flight_recorder.d",
    "load_introspect.d",
    "load_metrics.d",
    "lottie.d",
    "package.d",
    "probe.d",
    "render_settings.d",
    "settings_shell.d",
    "state.d",
    "taxonomy_test.d",
    "text_edit.d",
    "theme.d",
    "theme_paint.d",
    "undo.d",
    "updates_diagnostics.d",
    "whats_new.d",
];

private enum string[] widgetPackages = [
    "dui.controls",
    "dui.display",
    "dui.layout",
    "dui.navigation",
    "dui.overlays",
];

private enum string[] leafCoreModules = [
    "dui.anim",
    "dui.caret",
    "dui.clipboard",
    "dui.color",
    "dui.icons",
    "dui.icons_lucide",
    "dui.ink",
    "dui.load_catalog",
    "dui.load_flight_recorder",
    "dui.load_metrics",
    "dui.state",
    "dui.text_edit",
    "dui.theme",
    "dui.theme_paint",
    "dui.undo",
];

/// Strip `unittest { ... }` blocks by simple brace counting so only production imports are checked.
private string stripUnittestBlocks(string src) @safe
{
    auto lines = src.splitLines();
    string[] outLines;
    bool inTest = false;
    int depth = 0;

    foreach (line; lines)
    {
        auto s = line.strip();
        if (!inTest)
        {
            if (s == "unittest" || s.startsWith("unittest {") || s.startsWith("unittest{")
                || s.startsWith("unittest //") || s.startsWith("unittest/*"))
            {
                inTest = true;
                depth = 0;
                foreach (ch; line)
                {
                    if (ch == '{')
                        depth++;
                    else if (ch == '}')
                        depth--;
                }
                if (depth == 0 && line.indexOf('{') >= 0)
                    inTest = false;
                continue;
            }
            outLines ~= line;
        }
        else
        {
            bool sawOpen = false;
            foreach (ch; line)
            {
                if (ch == '{')
                {
                    depth++;
                    sawOpen = true;
                }
                else if (ch == '}')
                    depth--;
            }
            if (depth <= 0 && (sawOpen || line.indexOf('}') >= 0))
                inTest = false;
        }
    }
    return outLines.join("\n");
}

private import std.array : join;

private string moduleNameFromRelPath(string rel) @safe
{
    auto norm = rel.replace("\\", "/");
    if (norm.startsWith("source/"))
        norm = norm["source/".length .. $];
    if (norm.endsWith("/package.d"))
        norm = norm[0 .. $ - "/package.d".length];
    else if (norm.endsWith(".d"))
        norm = norm[0 .. $ - 2];
    return norm.replace("/", ".");
}

private bool isWidgetImport(string mod) @safe pure nothrow
{
    foreach (wp; widgetPackages)
    {
        if (mod == wp || mod.startsWith(wp ~ "."))
            return true;
    }
    return false;
}

unittest
{
    const srcRoot = buildNormalizedPath("source", "dui");
    if (!exists(srcRoot))
        return;

    // 1. No new widget files dumped flat at source/dui/*.d
    foreach (entry; dirEntries(srcRoot, SpanMode.shallow))
    {
        if (!entry.isFile)
            continue;
        auto name = baseName(entry.name);
        if (!name.endsWith(".d"))
            continue;
        assert(allowedRootModules.canFind(name),
            "Unexpected flat module source/dui/" ~ name
            ~ " — place widgets inside dui.controls, dui.display, dui.layout, dui.navigation, or dui.overlays.");
    }

    // 2. Collect production import graph (excluding package.d facades and unittest blocks)
    string[][string] graph;
    auto modRe = regex(`^module\s+([A-Za-z0-9_.]+)\s*;`, "m");
    auto impRe = regex(`^\s*(?:public\s+)?import\s+(dui(?:\.[A-Za-z0-9_]+)*)\s*(?::|;)`, "m");

    foreach (entry; dirEntries(srcRoot, SpanMode.depth))
    {
        if (!entry.isFile || !entry.name.endsWith(".d"))
            continue;
        auto normFull = entry.name.replace("\\", "/");
        auto idx = normFull.indexOf("source/dui/");
        auto rel = idx >= 0 ? normFull[idx .. $] : normFull;
        if (rel.endsWith("package.d") || rel.endsWith("taxonomy_test.d"))
            continue;

        auto text = stripUnittestBlocks(readText(entry.name));
        string modName = moduleNameFromRelPath(rel);
        foreach (m; matchAll(text, modRe))
        {
            modName = m[1];
            break;
        }

        string[] deps;
        foreach (m; matchAll(text, impRe))
        {
            auto dep = m[1];
            if (dep == modName)
                continue;
            if (!deps.canFind(dep))
                deps ~= dep;

            // 3. Leaf core modules must never import widget packages
            assert(!(leafCoreModules.canFind(modName) && isWidgetImport(dep)),
                "Layer violation: leaf core module " ~ modName ~ " must not import widget module " ~ dep);
        }
        graph[modName] = deps;
    }

    // 4. Strict DAG check (DFS cycle detection)
    enum Color : ubyte { unvisited, visiting, done }
    Color[string] color;
    string[] stack;

    void dfs(string node) @safe
    {
        color[node] = Color.visiting;
        stack ~= node;
        if (auto deps = node in graph)
        {
            foreach (dep; *deps)
            {
                if (dep !in graph)
                    continue;
                auto c = color.get(dep, Color.unvisited);
                if (c == Color.visiting)
                {
                    assert(false, "Import cycle detected: " ~ stack.join(" -> ") ~ " -> " ~ dep);
                }
                if (c == Color.unvisited)
                    dfs(dep);
            }
        }
        stack = stack[0 .. $ - 1];
        color[node] = Color.done;
    }

    auto keys = graph.keys;
    keys.sort();
    foreach (k; keys)
        if (color.get(k, Color.unvisited) == Color.unvisited)
            dfs(k);

    // 5. Display readouts and layout containers must NOT live in dui.controls
    import dui.controls;
    static assert(!__traits(compiles, dui.controls.MeterBar));
    static assert(!__traits(compiles, dui.controls.ProgressBar));
    static assert(!__traits(compiles, dui.controls.IndeterminateBar));
    static assert(!__traits(compiles, dui.controls.Label));
    static assert(!__traits(compiles, dui.controls.Badge));
    static assert(!__traits(compiles, dui.controls.Chart));
    static assert(!__traits(compiles, dui.controls.DataTable));
    static assert(!__traits(compiles, dui.controls.TreeView));
    static assert(!__traits(compiles, dui.controls.StatusIcon));
    static assert(!__traits(compiles, dui.controls.PlaceholderBar));
    static assert(!__traits(compiles, dui.controls.GroupBox));
    static assert(!__traits(compiles, dui.controls.SettingRow));
    static assert(!__traits(compiles, dui.controls.Expander));
}
