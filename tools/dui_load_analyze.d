/// Build-time CLI analyzer for DUI contextual load metrics & dependency-graph invalidation.
///
/// Usage:
///   dui-load-analyze [project-root] [--source=source] [--no-vcs] [--check] [--json]
///
/// Scans `.d` files for `@dataZone` / `@loadStep` functions and call edges, reconciles
/// `.dui/load-metrics.kdl`, resets metrics when a slow step or any descendant changed,
/// reads sanitized VCS metadata from `.git/config` (unless `--no-vcs`), writes
/// `.dui/load-advisory.kdl`, and emits concise compiler-style advisories.
module dui_load_analyze;

import dui.load_introspect : analyzeProjectLoadMetrics;
import dui.load_metrics : formatLoadElapsed;
import std.stdio : writeln;
import std.string : startsWith;

int main(string[] args)
{
    string root = ".";
    string sourceSubdir = "source";
    bool allowVcs = true;
    bool writeOutputs = true;

    foreach (arg; args[1 .. $])
    {
        if (arg == "--no-vcs")
            allowVcs = false;
        else if (arg == "--check")
            writeOutputs = false;
        else if (arg.startsWith("--source="))
            sourceSubdir = arg["--source=".length .. $];
        else if (arg == "--help" || arg == "-h")
        {
            writeln("Usage: dui-load-analyze [project-root] [--source=source] [--no-vcs] [--check]");
            return 0;
        }
        else if (!arg.startsWith("-"))
            root = arg;
    }

    auto res = analyzeProjectLoadMetrics(root, sourceSubdir, allowVcs, writeOutputs);
    writeln("[DUI LoadGuard] scanned nodes=", res.graph.length,
        " preserved=", res.reconciled.preserved.length,
        " invalidated=", res.reconciled.invalidated.length,
        " activeSlow=", res.reconciled.activeSlowZones.length);

    if (res.vcs.repoUrl.length)
        writeln("[DUI LoadGuard] vcs=", res.vcs.repoUrl, " issues=", res.vcs.issuesUrl);
    else if (!allowVcs)
        writeln("[DUI LoadGuard] vcs=disabled (--no-vcs)");

    foreach (w; res.warnings)
        writeln("[DUI LoadGuard] ", w);

    return 0;
}
