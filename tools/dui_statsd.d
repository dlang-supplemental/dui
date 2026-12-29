/// Standalone local stats & hang/crash flight-recorder daemon prototype for DUI apps.
///
/// Usage:
///   dui-statsd [--live-dir=<dir>] [--out-dir=<dir>] [--catalog=<path>] [--identity=<path>]
///              [--pressure-file=<path>] [--hang-ms=3000] [--slow-ms=1000] [--cooldown-sec=300]
///              [--interval-ms=500] [--format=zip|tar.zst] [--auto-submit] [--screenshot=<path>]
///              [--ambient-stress] [--notify-cmd=<cmd>] [--once]
///              [--catalog-list] [--approve-screenshot=<id>] [--reject-screenshot=<id>]
///              [--augment=<id>:<note>] [--resync-gh]
///              [--associate-gh=<id>:<handle>] [--associate-glab=<id>:<handle>]
///
/// Clean ecosystem boundary:
/// - `dui-statsd`: app-semantic traces, quarantined post-clear screenshots, dual machine
///   identity (`installId` + `hardwareProfileHash`), local report catalog, and forge sync.
/// - `win-perf-sentinel`: ambient OS-wide lag / disk / commit pressure (`--ambient-stress`).
/// - `perfalyzer`: deep display/GPU/WHEA hardware forensics (recommended on cross-app shifts).
module dui_statsd;

import core.thread : Thread;
import core.time : msecs;
import dui.load_catalog;
import dui.load_flight_recorder;
import dui.load_metrics;
import std.conv : to;
import std.file : dirEntries, exists, isDir, mkdirRecurse, remove, SpanMode;
import std.path : baseName, buildPath;
import std.process : Config, execute;
import std.stdio : writeln;
import std.string : endsWith, indexOf, startsWith;

private struct StatsdConfig
{
    string liveDir;
    string outDir;
    string catalogPath;
    string identityPath;
    string pressureFile;
    string screenshotPath;
    uint hangMs = 3000;
    uint slowMs = 1000;
    uint cooldownSec = 300;
    uint intervalMs = 500;
    bool once;
    bool preferZstd;
    bool autoSubmit;
    bool ambientStress;
    bool catalogList;
    string approveShotId;
    string rejectShotId;
    string augmentArg;
    bool resyncGh;
    string assocGhArg;
    string assocGlabArg;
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
    const ref MachineIdentity identity,
    ref ReportCatalog catalog,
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

    const amb = readAmbientPressureSignal(cfg.pressureFile);
    const bool effectiveStress = cfg.ambientStress || (amb.fresh && amb.underPressure);
    const attribution = attributeIncidentFault(inc, identity, catalog.entries, effectiveStress);

    CachedReportEntry entry;
    entry.reportId = slug;
    entry.appName = inc.appName;
    entry.zoneId = inc.zoneId;
    entry.title = inc.title;
    entry.subtreeHash = inc.subtreeHash;
    entry.anomalyKind = inc.anomalyKind;
    entry.totalMs = inc.totalMs;
    entry.baselineMedianMs = inc.baselineMedianMs;
    entry.baselineP95Ms = inc.baselineP95Ms;
    entry.timestampUnix = nowSec;
    entry.installId = identity.installId;
    entry.hardwareProfileHash = identity.currentHardware.profileHash;
    entry.hardwareChangedFields = identity.changedFields.dup;
    entry.attribution = attribution;
    entry.submissionStatus = "local-only";
    entry.forgeProvider = inc.vcs.hostKind;
    entry.repoUrl = inc.vcs.repoUrl;
    entry.bundlePath = exp.ok ? exp.path : "";
    entry.summary = inc.summary;
    if (cfg.screenshotPath.length)
    {
        entry.screenshotPath = cfg.screenshotPath;
        entry.screenshotState = ScreenshotApprovalState.pendingApproval;
    }
    catalog.upsert(entry);
    saveReportCatalog(catalog, cfg.catalogPath, true);

    writeln("[dui-statsd] INCIDENT ", anomalyKindName(inc.anomalyKind),
        " id=", entry.reportId,
        " app=", inc.appName, " zone=", inc.zoneId,
        " elapsed=", formatLoadElapsed(inc.totalMs),
        " attribution=", faultAttributionName(attribution),
        " install=", identity.installId.length > 8 ? identity.installId[0 .. 8] : identity.installId,
        " hw=", identity.currentHardware.profileHash.length > 8 ? identity.currentHardware.profileHash[0 .. 8] : identity.currentHardware.profileHash,
        " bundle=", exp.ok ? exp.path : ("ERROR:" ~ exp.error));

    if (attribution == FaultAttribution.likelyHardwareOrDriver)
        writeln("[dui-statsd] HARDWARE_REGRESSION_DETECTED recommend=perfalyzer changed=",
            identity.changedFields);

    if (entry.screenshotState == ScreenshotApprovalState.pendingApproval)
        writeln("[dui-statsd] NOTIFY_SCREENSHOT_APPROVAL id=", entry.reportId,
            " path=", entry.screenshotPath,
            " note=\"Screenshot quarantined locally until explicitly approved.\"");

    if (cfg.autoSubmit)
    {
        const payload = buildPrivacySafeSubmitPayload(entry);
        writeln("[dui-statsd] AUTO_SUBMIT_PREPARED id=", payload.reportId,
            " marker=", payload.telemetryMarker,
            " screenshotAttached=", payload.approvedScreenshotPath.length > 0 ? "true" : "false");
    }

    notifyIncident(cfg, inc, exp.path);
}

private uint sweepOnce(
    const ref StatsdConfig cfg,
    const ref MachineIdentity identity,
    ref ReportCatalog catalog,
    ref ulong[string] lastEmitSec,
    ref ulong[string] lastCompletedSeq)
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
                emitAndBundle(cfg, snap, identity, catalog, inc, lastEmitSec, nowSec);
                incidents++;
            }
            try remove(entry.name); catch (Exception) {}
            continue;
        }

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
                emitAndBundle(cfg, snap, identity, catalog, inc, lastEmitSec, nowSec);
                incidents++;
            }
        }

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
                    emitAndBundle(cfg, snap, identity, catalog, inc, lastEmitSec, nowSec);
                    incidents++;
                }
            }
            lastCompletedSeq[ringKey] = snap.lastSeq;
        }
    }
    return incidents;
}

private bool splitPair(string arg, out string a, out string b)
{
    const colon = arg.indexOf(':');
    if (colon <= 0 || colon + 1 >= arg.length)
        return false;
    a = arg[0 .. colon];
    b = arg[colon + 1 .. $];
    return true;
}

int main(string[] args)
{
    StatsdConfig cfg;
    cfg.liveDir = defaultLiveRingDir();
    cfg.outDir = buildPath(cfg.liveDir, "incidents");
    cfg.catalogPath = defaultReportCatalogPath();
    cfg.identityPath = defaultMachineIdentityPath();
    cfg.pressureFile = defaultAmbientPressurePath();

    foreach (arg; args[1 .. $])
    {
        if (arg == "--once") cfg.once = true;
        else if (arg == "--auto-submit") cfg.autoSubmit = true;
        else if (arg == "--ambient-stress") cfg.ambientStress = true;
        else if (arg == "--catalog-list") cfg.catalogList = true;
        else if (arg == "--resync-gh") cfg.resyncGh = true;
        else if (arg == "--format=tar.zst") cfg.preferZstd = true;
        else if (arg == "--format=zip") cfg.preferZstd = false;
        else if (arg.startsWith("--live-dir=")) cfg.liveDir = arg["--live-dir=".length .. $];
        else if (arg.startsWith("--out-dir=")) cfg.outDir = arg["--out-dir=".length .. $];
        else if (arg.startsWith("--catalog=")) cfg.catalogPath = arg["--catalog=".length .. $];
        else if (arg.startsWith("--identity=")) cfg.identityPath = arg["--identity=".length .. $];
        else if (arg.startsWith("--pressure-file=")) cfg.pressureFile = arg["--pressure-file=".length .. $];
        else if (arg.startsWith("--screenshot=")) cfg.screenshotPath = arg["--screenshot=".length .. $];
        else if (arg.startsWith("--hang-ms=")) cfg.hangMs = to!uint(arg["--hang-ms=".length .. $]);
        else if (arg.startsWith("--slow-ms=")) cfg.slowMs = to!uint(arg["--slow-ms=".length .. $]);
        else if (arg.startsWith("--cooldown-sec=")) cfg.cooldownSec = to!uint(arg["--cooldown-sec=".length .. $]);
        else if (arg.startsWith("--interval-ms=")) cfg.intervalMs = to!uint(arg["--interval-ms=".length .. $]);
        else if (arg.startsWith("--approve-screenshot=")) cfg.approveShotId = arg["--approve-screenshot=".length .. $];
        else if (arg.startsWith("--reject-screenshot=")) cfg.rejectShotId = arg["--reject-screenshot=".length .. $];
        else if (arg.startsWith("--augment=")) cfg.augmentArg = arg["--augment=".length .. $];
        else if (arg.startsWith("--associate-gh=")) cfg.assocGhArg = arg["--associate-gh=".length .. $];
        else if (arg.startsWith("--associate-glab=")) cfg.assocGlabArg = arg["--associate-glab=".length .. $];
        else if (arg.startsWith("--notify-cmd=")) cfg.notifyCmd = arg["--notify-cmd=".length .. $];
        else if (arg == "--help" || arg == "-h")
        {
            writeln("Usage: dui-statsd [--live-dir=<dir>] [--out-dir=<dir>] [--catalog=<path>] [--identity=<path>] "
                ~ "[--hang-ms=3000] [--slow-ms=1000] [--cooldown-sec=300] [--interval-ms=500] "
                ~ "[--format=zip|tar.zst] [--auto-submit] [--screenshot=<path>] [--ambient-stress] "
                ~ "[--catalog-list] [--approve-screenshot=<id>] [--reject-screenshot=<id>] "
                ~ "[--augment=<id>:<note>] [--resync-gh] [--associate-gh=<id>:<handle>] "
                ~ "[--associate-glab=<id>:<handle>] [--notify-cmd=<cmd>] [--once]");
            return 0;
        }
    }

    auto identity = loadOrCreateMachineIdentity(cfg.identityPath);
    auto catalog = loadReportCatalog(cfg.catalogPath);

    if (cfg.approveShotId.length)
    {
        if (!catalog.approveScreenshot(cfg.approveShotId))
        {
            writeln("[dui-statsd] report or screenshot not found: ", cfg.approveShotId);
            return 1;
        }
        saveReportCatalog(catalog, cfg.catalogPath, true);
        writeln("[dui-statsd] screenshot approved id=", cfg.approveShotId);
        return 0;
    }

    if (cfg.rejectShotId.length)
    {
        if (!catalog.rejectScreenshot(cfg.rejectShotId, true))
        {
            writeln("[dui-statsd] report not found: ", cfg.rejectShotId);
            return 1;
        }
        saveReportCatalog(catalog, cfg.catalogPath, true);
        writeln("[dui-statsd] screenshot discarded id=", cfg.rejectShotId);
        return 0;
    }

    if (cfg.augmentArg.length)
    {
        string rid, note;
        if (!splitPair(cfg.augmentArg, rid, note) || !catalog.appendUserNote(rid, note))
        {
            writeln("[dui-statsd] invalid augment argument or unknown report id");
            return 1;
        }
        saveReportCatalog(catalog, cfg.catalogPath, true);
        writeln("[dui-statsd] note appended id=", rid);
        return 0;
    }

    if (cfg.resyncGh)
    {
        auto sr = resyncFromGitHubCli(catalog);
        saveReportCatalog(catalog, cfg.catalogPath, true);
        writeln("[dui-statsd] resync-gh matched=", sr.matchedExisting,
            " imported=", sr.importedNew, " associated=", sr.associated,
            " errors=", sr.errors.length);
        return sr.errors.length ? 1 : 0;
    }

    if (cfg.assocGhArg.length)
    {
        string rid, handle;
        if (!splitPair(cfg.assocGhArg, rid, handle) || !associateReportViaGitHubCli(catalog, rid, handle))
        {
            writeln("[dui-statsd] associate-gh failed");
            return 1;
        }
        saveReportCatalog(catalog, cfg.catalogPath, true);
        writeln("[dui-statsd] associated gh report id=", rid, " handle=", handle);
        return 0;
    }

    if (cfg.assocGlabArg.length)
    {
        string rid, handle;
        if (!splitPair(cfg.assocGlabArg, rid, handle) || !associateReportViaGitLabCli(catalog, rid, handle))
        {
            writeln("[dui-statsd] associate-glab failed");
            return 1;
        }
        saveReportCatalog(catalog, cfg.catalogPath, true);
        writeln("[dui-statsd] associated glab report id=", rid, " handle=", handle);
        return 0;
    }

    if (cfg.catalogList)
    {
        writeln("[dui-statsd] installId=", identity.installId,
            " hwHash=", identity.currentHardware.profileHash,
            " changedFields=", identity.changedFields.length,
            " reports=", catalog.entries.length,
            " pendingScreenshots=", catalog.pendingScreenshotCount());
        foreach (ref e; catalog.entries)
        {
            writeln("  - ", e.reportId,
                " app=", e.appName,
                " anomaly=", anomalyKindName(e.anomalyKind),
                " attribution=", faultAttributionName(e.attribution),
                " status=", e.submissionStatus,
                " screenshot=", screenshotApprovalName(e.screenshotState),
                " notes=", e.userNotes.length);
        }
        return 0;
    }

    if (!exists(cfg.outDir))
        mkdirRecurse(cfg.outDir);

    ulong[string] lastEmitSec;
    ulong[string] lastCompletedSeq;

    if (cfg.once)
    {
        const n = sweepOnce(cfg, identity, catalog, lastEmitSec, lastCompletedSeq);
        writeln("[dui-statsd] sweep complete incidents=", n);
        return 0;
    }

    writeln("[dui-statsd] watching ", cfg.liveDir, " -> ", cfg.outDir);
    while (true)
    {
        sweepOnce(cfg, identity, catalog, lastEmitSec, lastCompletedSeq);
        Thread.sleep(cfg.intervalMs.msecs);
    }
}
