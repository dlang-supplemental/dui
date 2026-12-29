/// Standalone local stats & hang/crash flight-recorder daemon prototype for DUI apps.
///
/// Usage:
///   dui-statsd [--live-dir=<dir>] [--out-dir=<dir>] [--hang-ms=3000]
///              [--slow-ms=1000] [--cooldown-sec=300] [--interval-ms=500]
///              [--format=zip|tar.zst] [--notify-cmd=<cmd>] [--once]
///
/// Watches per-process `.ring` memory-mapped flight recorders without requiring RPC from
/// a frozen app and without debugger/ptrace attachment:
/// - Dead PID + active traces  -> `crashWhileLoading` incident + redacted bundle + cleanup
/// - Live PID + stalled UI heartbeat -> `uiHang` incident (cooldown-gated) + redacted bundle
/// - Completed slow trace -> `chronicSlow` incident + immutable JSONL log + redacted bundle
module dui_statsd;

import core.thread : Thread;
import core.time : msecs;
import dui.load_flight_recorder;
import dui.load_metrics;
import std.conv : to;
import std.file : dirEntries, exists, isDir, mkdirRecurse, remove, SpanMode;
import std.path : baseName, buildPath;
import std.process : Config, execute, spawnProcess;
import std.stdio : writeln;
import std.string : endsWith, startsWith;

private struct StatsdConfig
{
    string liveDir;
    string outDir;
    uint hangMs = 3000;
    uint slowMs = 1000;
    uint cooldownSec = 300;
    uint intervalMs = 500;
    bool once;
    bool preferZstd;
    string notifyCmd;
}

private void notifyIncident(const ref StatsdConfig cfg, const ref SlowLoadIncident inc, string bundlePath)
{
    if (!cfg.notifyCmd.length)
        return;
    try
    {
        execute([cfg.notifyCmd, inc.appName, inc.zoneId, anomalyKindName(inc.anomalyKind),
            bundlePath, buildPrefilledIssueUrl(inc)], null, Config.suppressConsole);
    }
    catch (Exception)
    {
    }
}

private void emitAndBundle(
    const ref StatsdConfig cfg,
    const ref LiveRingSnapshot snap,
    SlowLoadIncident inc,
    ref ulong[string] lastEmitSec,
    ulong nowSec)
{
    const key = snap.appName ~ ":" ~ inc.zoneId ~ ":" ~ anomalyKindName(inc.anomalyKind);
    if (cfg.cooldownSec > 0)
    {
        if (auto p = key in lastEmitSec)
            if (nowSec >= *p && (nowSec - *p) < cfg.cooldownSec)
                return;
    }
    lastEmitSec[key] = nowSec;

    LoadMetricsStore store;
    store.appName = snap.appName;
    store.vcs = inc.vcs;
    SlowLoadPolicy pol;
    pol.slowThresholdMs = cfg.slowMs;
    store.recordSample(inc.zoneId, inc.totalMs, inc.steps, inc.subtreeHash, false, inc.title, pol);

    // Append immutable JSONL event record.
    LoadTraceSample sample;
    sample.zoneId = inc.zoneId;
    sample.timestampUnix = nowSec;
    sample.totalMs = inc.totalMs;
    sample.subtreeHash = inc.subtreeHash;
    sample.steps = inc.steps;
    sample.completed = (inc.anomalyKind != AnomalyKind.crashWhileLoading && inc.anomalyKind != AnomalyKind.uiHang);
    appendLoadSampleJsonl(buildPath(cfg.outDir, "events.jsonl"), sample, true);

    const slug = (inc.appName.length ? inc.appName : "app") ~ "-" ~ inc.zoneId
        ~ "-" ~ anomalyKindName(inc.anomalyKind) ~ "-" ~ to!string(nowSec);
    const outBase = buildPath(cfg.outDir, "bundles", slug);
    auto exp = exportLoadIncidentBundle(inc, store, outBase, cfg.preferZstd, &snap);

    writeln("[dui-statsd] INCIDENT ", anomalyKindName(inc.anomalyKind),
        " app=", inc.appName, " zone=", inc.zoneId,
        " elapsed=", formatLoadElapsed(inc.totalMs),
        " bundle=", exp.ok ? exp.path : ("ERROR:" ~ exp.error));

    notifyIncident(cfg, inc, exp.path);
}

private uint sweepOnce(const ref StatsdConfig cfg, ref ulong[string] lastEmitSec, ref ulong[string] lastCompletedSeq)
{
    uint incidents = 0;
    if (!exists(cfg.liveDir) || !isDir(cfg.liveDir))
        return 0;

    const ulong nowMs = currentUnixMs();
    const ulong nowSec = nowMs / 1000;

    foreach (entry; dirEntries(cfg.liveDir, SpanMode.shallow))
    {
        if (!entry.isFile || !entry.name.endsWith(".ring"))
            continue;

        auto snap = readLiveRingSnapshot(entry.name, nowMs, cfg.hangMs);
        if (!snap.valid)
            continue;

        VcsRepoMetadata vcs;
        vcs.allowed = snap.repoUrl.length > 0;
        vcs.repoUrl = snap.repoUrl;
        vcs.issuesUrl = snap.issuesUrl;
        vcs.hostKind = classifyVcsHost(snap.repoUrl);
        vcs.source = snap.repoUrl.length ? "ring-header" : "none";

        const bool alive = isProcessAlive(snap.pid);

        // 1. Dead PID with active in-flight traces -> crashWhileLoading
        if (!alive && snap.activeTraces.length > 0)
        {
            foreach (ref tr; snap.activeTraces)
            {
                SlowLoadIncident inc;
                inc.appName = snap.appName;
                inc.zoneId = tr.zoneId;
                inc.title = tr.title;
                inc.subtreeHash = tr.subtreeHash;
                inc.anomalyKind = AnomalyKind.crashWhileLoading;
                inc.totalMs = tr.elapsedMs > 0 ? tr.elapsedMs : snap.uiStallMs;
                inc.timestampUnix = nowSec;
                inc.uiHung = snap.uiHung;
                inc.steps = tr.steps.dup;
                inc.vcs = vcs;
                inc.reportUrl = vcs.issuesUrl.length ? vcs.issuesUrl : vcs.repoUrl;
                inc.summary = inc.title ~ " exited unexpectedly while loading (" ~ formatLoadElapsed(inc.totalMs) ~ ").";
                emitAndBundle(cfg, snap, inc, lastEmitSec, nowSec);
                incidents++;
            }
            try remove(entry.name); catch (Exception) {}
            continue;
        }

        // 2. Live PID with stalled UI heartbeat -> uiHang
        if (alive && snap.uiHung && snap.activeTraces.length > 0)
        {
            foreach (ref tr; snap.activeTraces)
            {
                SlowLoadIncident inc;
                inc.appName = snap.appName;
                inc.zoneId = tr.zoneId;
                inc.title = tr.title;
                inc.subtreeHash = tr.subtreeHash;
                inc.anomalyKind = AnomalyKind.uiHang;
                inc.totalMs = snap.uiStallMs;
                inc.timestampUnix = nowSec;
                inc.uiHung = true;
                inc.steps = tr.steps.dup;
                inc.vcs = vcs;
                inc.reportUrl = vcs.issuesUrl.length ? vcs.issuesUrl : vcs.repoUrl;
                inc.summary = inc.title ~ " stalled the UI thread for " ~ formatLoadElapsed(snap.uiStallMs) ~ ".";
                emitAndBundle(cfg, snap, inc, lastEmitSec, nowSec);
                incidents++;
            }
        }

        // 3. Completed slow traces
        const string ringKey = baseName(entry.name);
        const ulong prevSeq = lastCompletedSeq.get(ringKey, 0);
        if (snap.lastSeq > prevSeq)
        {
            foreach (ref tr; snap.completedTraces)
            {
                if (tr.elapsedMs >= cfg.slowMs)
                {
                    SlowLoadIncident inc;
                    inc.appName = snap.appName;
                    inc.zoneId = tr.zoneId;
                    inc.title = tr.title;
                    inc.subtreeHash = tr.subtreeHash;
                    inc.anomalyKind = AnomalyKind.chronicSlow;
                    inc.totalMs = tr.elapsedMs;
                    inc.timestampUnix = nowSec;
                    inc.steps = tr.steps.dup;
                    inc.vcs = vcs;
                    inc.reportUrl = vcs.issuesUrl.length ? vcs.issuesUrl : vcs.repoUrl;
                    inc.summary = inc.title ~ " took " ~ formatLoadElapsed(tr.elapsedMs) ~ ".";
                    emitAndBundle(cfg, snap, inc, lastEmitSec, nowSec);
                    incidents++;
                }
            }
            lastCompletedSeq[ringKey] = snap.lastSeq;
        }
    }
    return incidents;
}

int main(string[] args)
{
    StatsdConfig cfg;
    cfg.liveDir = defaultLiveRingDir();
    cfg.outDir = buildPath(cfg.liveDir, "incidents");

    foreach (arg; args[1 .. $])
    {
        if (arg == "--once") cfg.once = true;
        else if (arg == "--format=tar.zst") cfg.preferZstd = true;
        else if (arg == "--format=zip") cfg.preferZstd = false;
        else if (arg.startsWith("--live-dir=")) cfg.liveDir = arg["--live-dir=".length .. $];
        else if (arg.startsWith("--out-dir=")) cfg.outDir = arg["--out-dir=".length .. $];
        else if (arg.startsWith("--hang-ms=")) cfg.hangMs = to!uint(arg["--hang-ms=".length .. $]);
        else if (arg.startsWith("--slow-ms=")) cfg.slowMs = to!uint(arg["--slow-ms=".length .. $]);
        else if (arg.startsWith("--cooldown-sec=")) cfg.cooldownSec = to!uint(arg["--cooldown-sec=".length .. $]);
        else if (arg.startsWith("--interval-ms=")) cfg.intervalMs = to!uint(arg["--interval-ms=".length .. $]);
        else if (arg.startsWith("--notify-cmd=")) cfg.notifyCmd = arg["--notify-cmd=".length .. $];
        else if (arg == "--help" || arg == "-h")
        {
            writeln("Usage: dui-statsd [--live-dir=<dir>] [--out-dir=<dir>] [--hang-ms=3000] "
                ~ "[--slow-ms=1000] [--cooldown-sec=300] [--interval-ms=500] [--format=zip|tar.zst] "
                ~ "[--notify-cmd=<cmd>] [--once]");
            return 0;
        }
    }

    if (!exists(cfg.outDir))
        mkdirRecurse(cfg.outDir);

    ulong[string] lastEmitSec;
    ulong[string] lastCompletedSeq;

    if (cfg.once)
    {
        const n = sweepOnce(cfg, lastEmitSec, lastCompletedSeq);
        writeln("[dui-statsd] sweep complete incidents=", n);
        return 0;
    }

    writeln("[dui-statsd] watching ", cfg.liveDir, " -> ", cfg.outDir);
    while (true)
    {
        sweepOnce(cfg, lastEmitSec, lastCompletedSeq);
        Thread.sleep(cfg.intervalMs.msecs);
    }
}
