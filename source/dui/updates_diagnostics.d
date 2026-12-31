/// Standardized Settings -> Updates & Diagnostics 3-card layout for dui applications.
module dui.updates_diagnostics;

import dew;
import dui.controls.button : StyledButton;
import dui.controls.toggle : SwitchControl;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.meter : ProgressBar;
import dui.display.status : Alert, AlertVariant;
import dui.display.text : Label;
import dui.layout.stack : ButtonWrap, Card;
import dui.navigation.deep_link;
import dui.state;
import dui.theme;
import dui.theme_paint : hintSurface, hintTooltip, SurfaceRole;

/// Immutable UI snapshot projected into `UpdatesDiagnosticsSection`.
struct UpdatesDiagnosticsModel
{
    string appName;
    string currentVersion;
    string buildId;
    string installChannel = "direct";
    string updatePolicy = "auto";
    string updateStatus = "idle";
    string statusMessage;
    string latestVersion;
    string managedCommand;
    string releaseNotesUrl;
    string lastKnownGoodRepoUrl;
    string[] cascadeTrace;
    bool canApply;
    bool busy;
    float downloadProgress = -1f;
    string osVersion;
    string toolkit = "dui / dew";
    string daemonStatus = "standalone";
    string configDir;
    string dataDir;
    string executablePath;
    string logFilePath;
    string logsDir;
    string debugPreview;
    string feedbackMessage;
}

/// Callback hooks wired by the host application (e.g. via `app-essentials` or `configui-dui`).
struct UpdatesDiagnosticsActions
{
    void delegate() @safe onCheckForUpdates;
    void delegate() @safe onInstallUpdate;
    void delegate() @safe onOpenReleaseNotes;
    void delegate() @safe onCopyDebugInfo;
    void delegate() @safe onExportDebugDump;
    void delegate() @safe onOpenLogFile;
    void delegate() @safe onOpenLogsFolder;
    void delegate() @safe onSendFeedback;
}

private Widget maybeAnchor(DeepLinkController* dl, string id, Widget content) @safe
{
    if (dl !is null)
        return settingAnchor(*dl, id, content);
    return content;
}

private Widget kvLine(string key, string val) @safe
{
    return HStack(
        Label(key ~ ":", LabelStyle.headline).width(145),
        Label(val.length ? val : "—", LabelStyle.secondary).wrap(true).flexGrow(1).minWidth(0)
    ).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Start);
}

private string stripLeadingV(string v) @safe pure nothrow
{
    return (v.length && (v[0] == 'v' || v[0] == 'V')) ? v[1 .. $] : v;
}

/**
 * Render the standardized 3-card Settings Updates & Diagnostics layout:
 * 1. Version & Updates
 * 2. Debug Information
 * 3. Application Logs
 */
Widget UpdatesDiagnosticsSection(
    in UpdatesDiagnosticsModel m,
    in UpdatesDiagnosticsActions actions,
    ref State!bool autoCheckEnabled,
    ref State!bool verboseLogging,
    DeepLinkController* deepLink = null
) @trusted
{
    auto cleanVer = stripLeadingV(m.currentVersion);
    auto effBuild = m.buildId.length ? m.buildId : cleanVer;
    auto effChannel = m.installChannel.length ? m.installChannel : "direct";
    auto effPolicy = m.updatePolicy.length ? m.updatePolicy : "auto";

    // Band 1: Version & Updates
    Widget[] updateKids;
    updateKids ~= HStack(
        Label("Version & Updates", LabelStyle.title3),
        Spacer(),
        Badge("v" ~ cleanVer, BadgeVariant.accent),
        Badge("build " ~ effBuild, BadgeVariant.secondary),
        Badge(effChannel, BadgeVariant.outline)
    ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center);

    auto statusTxt = m.statusMessage.length
        ? m.statusMessage
        : "Check for newer releases or verify installation channel.";
    updateKids ~= Label(statusTxt, LabelStyle.secondary).wrap(true).width(Length.percent(100));

    if (m.downloadProgress >= 0f && m.downloadProgress <= 1f)
        updateKids ~= ProgressBar(m.downloadProgress, 6);

    if (m.managedCommand.length)
        updateKids ~= Label("Upgrade command: " ~ m.managedCommand, LabelStyle.caption).wrap(true).width(Length.percent(100));

    if (m.cascadeTrace.length)
    {
        string joined;
        foreach (i, step; m.cascadeTrace)
            joined ~= (i ? " -> " : "") ~ step;
        updateKids ~= Label("Sources: " ~ joined, LabelStyle.caption).wrap(true).width(Length.percent(100));
    }

    if (m.updateStatus == "error" && m.lastKnownGoodRepoUrl.length)
    {
        updateKids ~= Alert(
            "Autoupdate failed",
            "Could not update automatically. Download manually from: " ~ m.lastKnownGoodRepoUrl,
            AlertVariant.warning
        );
    }

    Widget[] updateBtns;
    updateBtns ~= StyledButton(
        m.busy ? "Checking..." : "Check for updates",
        ButtonVariant.accent,
        actions.onCheckForUpdates,
        m.busy || actions.onCheckForUpdates is null
    );
    if (m.canApply && actions.onInstallUpdate !is null)
    {
        updateBtns ~= StyledButton(
            m.busy ? "Installing..." : "Install update & restart",
            ButtonVariant.secondary,
            actions.onInstallUpdate,
            m.busy
        );
    }
    if (m.releaseNotesUrl.length && actions.onOpenReleaseNotes !is null)
    {
        updateBtns ~= StyledButton("View release", ButtonVariant.plain, actions.onOpenReleaseNotes);
    }
    else if (m.updateStatus == "error" && m.lastKnownGoodRepoUrl.length && actions.onOpenReleaseNotes !is null)
    {
        updateBtns ~= StyledButton("Open repository", ButtonVariant.bordered, actions.onOpenReleaseNotes);
    }
    updateKids ~= ButtonWrap(updateBtns, null, 0f, 8f);
    updateKids ~= SwitchControl(autoCheckEnabled, "Check automatically on startup");

    auto updatesCard = maybeAnchor(deepLink, "settings.updates", Card(updateKids));

    // Band 2: Debug Information
    Widget[] debugKids;
    debugKids ~= Label("Debug Information", LabelStyle.title3);
    debugKids ~= kvLine("OS / Arch", m.osVersion);
    debugKids ~= kvLine("Toolkit", m.toolkit.length ? m.toolkit : "dui / dew");
    debugKids ~= kvLine("Channel / Policy", effChannel ~ " / " ~ effPolicy);
    debugKids ~= kvLine("Companion Daemon", m.daemonStatus.length ? m.daemonStatus : "standalone");
    debugKids ~= kvLine("Config Dir", m.configDir);
    if (m.executablePath.length)
        debugKids ~= kvLine("Executable", m.executablePath);
    if (m.debugPreview.length)
        debugKids ~= Label(m.debugPreview, LabelStyle.caption).wrap(true).width(Length.percent(100));

    Widget[] debugBtns;
    debugBtns ~= StyledButton(
        "Copy debug info",
        ButtonVariant.secondary,
        actions.onCopyDebugInfo,
        actions.onCopyDebugInfo is null
    );
    if (actions.onExportDebugDump !is null)
        debugBtns ~= StyledButton("Export debug dump...", ButtonVariant.bordered, actions.onExportDebugDump);
    debugKids ~= ButtonWrap(debugBtns, null, 0f, 8f);

    if (m.feedbackMessage.length)
        debugKids ~= Alert("Diagnostics", m.feedbackMessage, AlertVariant.info);

    auto debugCard = maybeAnchor(deepLink, "settings.debug", Card(debugKids));

    // Band 3: Application Logs
    Widget[] logKids;
    logKids ~= Label("Application Logs", LabelStyle.title3);
    logKids ~= kvLine("Active Log File", m.logFilePath);
    logKids ~= kvLine("Logs Folder", m.logsDir);

    Widget[] logBtns;
    logBtns ~= StyledButton(
        "Open log file",
        ButtonVariant.bordered,
        actions.onOpenLogFile,
        actions.onOpenLogFile is null
    );
    logBtns ~= StyledButton(
        "Open logs folder",
        ButtonVariant.bordered,
        actions.onOpenLogsFolder,
        actions.onOpenLogsFolder is null
    );
    if (actions.onSendFeedback !is null)
        logBtns ~= StyledButton("Report issue...", ButtonVariant.plain, actions.onSendFeedback);

    logKids ~= ButtonWrap(logBtns, null, 0f, 8f);
    logKids ~= SwitchControl(verboseLogging, "Debug logging (verbose)");

    auto logsCard = maybeAnchor(deepLink, "settings.logs", Card(logKids));

    return VStack(updatesCard, debugCard, logsCard)
        .spacing(12)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

/**
 * Clickable toolbar/header status button for autoupdate states.
 * Returns `Widget.init` (check `.id.valid`) when there is nothing actionable to surface.
 * Zero-network pure UI scaffolding — pair with an external updater such as `app-essentials`.
 */
Widget UpdateStatusButton(
    in UpdatesDiagnosticsModel m,
    ClickHandler onClick,
    bool compact = false
) @trusted
{
    auto latest = stripLeadingV(m.latestVersion);
    switch (m.updateStatus)
    {
    case "update_available":
    case "managed_externally":
        {
            auto lbl = latest.length
                ? (compact ? ("v" ~ latest) : ("Update v" ~ latest))
                : (compact ? "Update" : "Update available");
            auto tip = latest.length
                ? ("Click to update to v" ~ latest)
                : "Click to install the available update";
            return hintTooltip(
                StyledButton(lbl, ButtonVariant.accent, onClick, onClick is null),
                tip
            );
        }
    case "downloading":
    case "ready_to_apply":
        return hintTooltip(
            StyledButton(compact ? "Updating…" : "Updating…", ButtonVariant.secondary, null, true),
            m.statusMessage.length ? m.statusMessage : "Downloading and verifying update…"
        );
    case "error":
        {
            auto tip = m.lastKnownGoodRepoUrl.length
                ? ("Autoupdate failed. Open " ~ m.lastKnownGoodRepoUrl ~ " or Updates & Diagnostics.")
                : "Autoupdate failed. Click to open Updates & Diagnostics.";
            return hintTooltip(
                StyledButton(compact ? "Update err" : "Update failed", ButtonVariant.bordered, onClick, onClick is null),
                tip
            );
        }
    default:
        return Widget.init;
    }
}

/**
 * Actionable notification banner for available updates or autoupdate failures (with repo fallback).
 * Returns `Widget.init` (check `.id.valid`) when no banner should be shown.
 * Zero-network pure UI scaffolding — pair with an external updater such as `app-essentials`.
 */
Widget UpdateNotificationBanner(
    in UpdatesDiagnosticsModel m,
    ClickHandler onInstall,
    ClickHandler onOpenRepo = null,
    ClickHandler onDismiss = null
) @trusted
{
    if (m.updateStatus != "update_available"
        && m.updateStatus != "managed_externally"
        && m.updateStatus != "error")
        return Widget.init;

    const appLabel = m.appName.length ? m.appName : "Application";
    const curVer = stripLeadingV(m.currentVersion);
    const latVer = stripLeadingV(m.latestVersion);

    if (m.updateStatus == "error")
    {
        auto target = m.lastKnownGoodRepoUrl.length ? m.lastKnownGoodRepoUrl : "the project repository";
        Widget[] rowKids = [
            Label("Autoupdate failed — download manually from " ~ target, LabelStyle.headline)
                .wrap(true).flexGrow(1).minWidth(0),
        ];
        if (onOpenRepo !is null)
            rowKids ~= StyledButton("Open repository", ButtonVariant.bordered, onOpenRepo).margin(0);
        if (onInstall !is null)
            rowKids ~= StyledButton("Retry", ButtonVariant.secondary, onInstall).margin(0);
        if (onDismiss !is null)
            rowKids ~= StyledButton("Dismiss", ButtonVariant.plain, onDismiss).margin(0);
        return hintSurface(
            HStack(rowKids).spacing(8).paddingXY(14, 8).alignItems(AlignItems.Center).width(Length.percent(100)),
            SurfaceRole.alertWarning,
            true
        );
    }

    auto headline = latVer.length
        ? (appLabel ~ " v" ~ latVer ~ " is available (you have v" ~ curVer ~ ").")
        : (appLabel ~ " update is available.");
    Widget[] rowKids = [
        Label(headline, LabelStyle.headline).wrap(true).flexGrow(1).minWidth(0),
    ];
    if (onInstall !is null)
        rowKids ~= StyledButton("Update…", ButtonVariant.accent, onInstall).margin(0);
    if (onOpenRepo !is null)
        rowKids ~= StyledButton("Release notes", ButtonVariant.bordered, onOpenRepo).margin(0);
    if (onDismiss !is null)
        rowKids ~= StyledButton("Dismiss", ButtonVariant.plain, onDismiss).margin(0);
    return hintSurface(
        HStack(rowKids).spacing(8).paddingXY(14, 8).alignItems(AlignItems.Center).width(Length.percent(100)),
        SurfaceRole.alertInfo,
        true
    );
}

unittest
{
    import dui.app;
    import dui.theme : ThemeMode;

    State!bool autoCheck = State!bool(true);
    State!bool verbose = State!bool(false);
    bool checked = false;
    bool copied = false;
    bool openedLog = false;

    DuiApp app;
    app.bind(autoCheck);
    app.bind(verbose);

    UpdatesDiagnosticsModel model;
    model.appName = "DemoDui";
    model.currentVersion = "0.1.0";
    model.buildId = "0.1.0+test";
    model.statusMessage = "Ready to check.";
    model.osVersion = "Windows (x64)";
    model.configDir = `C:\Users\Demo\AppData\Roaming\DemoDui`;
    model.logFilePath = `C:\Users\Demo\AppData\Local\DemoDui\logs\demo.log`;
    model.logsDir = `C:\Users\Demo\AppData\Local\DemoDui\logs`;

    UpdatesDiagnosticsActions acts;
    acts.onCheckForUpdates = () { checked = true; };
    acts.onCopyDebugInfo = () { copied = true; };
    acts.onOpenLogFile = () { openedLog = true; };

    app.init((ref UiBuilder ui) {
        return UpdatesDiagnosticsSection(model, acts, autoCheck, verbose);
    }, new SoftwareBackend(720, 900));

    app.dew.resize(720, 900);
    app.frame();

    // Verify light mode renders and buttons respond to tap
    bool hitCheck, hitCopy, hitLog;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Button && n.text == "Check for updates")
            hitCheck = app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        else if (n.kind == NodeKind.Button && n.text == "Copy debug info")
            hitCopy = app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        else if (n.kind == NodeKind.Button && n.text == "Open log file")
            hitLog = app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
    }
    assert(hitCheck && checked);
    assert(hitCopy && copied);
    assert(hitLog && openedLog);

    // Verify dark mode renders cleanly
    app.theme.setMode(ThemeMode.dark);
    app.frame(250f);
    assert(app.dew.list.cmds.length > 0);

    // Verify UpdateStatusButton & UpdateNotificationBanner states and callbacks
    {
        UpdatesDiagnosticsModel upToDate;
        upToDate.appName = "DemoDui";
        upToDate.currentVersion = "0.9.6";
        upToDate.updateStatus = "up_to_date";

        UiBuilder ub0;
        beginUi(ub0);
        assert(!UpdateStatusButton(upToDate, () {}).id.valid);
        assert(!UpdateNotificationBanner(upToDate, () {}).id.valid);
        endUi();

        // Available update state
        UpdatesDiagnosticsModel avail;
        avail.appName = "DemoDui";
        avail.currentVersion = "0.9.6";
        avail.latestVersion = "0.9.7";
        avail.updateStatus = "update_available";
        avail.releaseNotesUrl = "https://github.com/dev-centr/demo/releases/tag/v0.9.7";
        bool btnHit, bannerInstall, bannerNotes, bannerDismiss;
        DuiApp availApp;
        availApp.init((ref UiBuilder ui) @trusted {
            return VStack(
                UpdateStatusButton(avail, () @safe { btnHit = true; }),
                UpdateNotificationBanner(avail,
                    () @safe { bannerInstall = true; },
                    () @safe { bannerNotes = true; },
                    () @safe { bannerDismiss = true; })
            ).spacing(8).padding(12).width(Length.percent(100));
        }, new SoftwareBackend(720, 240));
        availApp.dew.resize(720, 240);
        availApp.frame();
        foreach (ref n; availApp.dew.ui.store.nodes)
        {
            if (n.kind != NodeKind.Button) continue;
            const cx = n.x + n.w * 0.5f;
            const cy = n.y + n.h * 0.5f;
            if (n.text == "Update v0.9.7") availApp.tap(cx, cy);
            else if (n.text == "Update…") availApp.tap(cx, cy);
            else if (n.text == "Release notes") availApp.tap(cx, cy);
            else if (n.text == "Dismiss") availApp.tap(cx, cy);
        }
        assert(btnHit && bannerInstall && bannerNotes && bannerDismiss);

        // Error state with fallback repo URL
        UpdatesDiagnosticsModel errM;
        errM.appName = "DemoDui";
        errM.currentVersion = "0.9.6";
        errM.updateStatus = "error";
        errM.lastKnownGoodRepoUrl = "https://github.com/dev-centr/demo/releases";
        bool errBtn, errOpen, errRetry;
        DuiApp errApp;
        errApp.init((ref UiBuilder ui) @trusted {
            return VStack(
                UpdateStatusButton(errM, () @safe { errBtn = true; }),
                UpdateNotificationBanner(errM,
                    () @safe { errRetry = true; },
                    () @safe { errOpen = true; })
            ).spacing(8).padding(12).width(Length.percent(100));
        }, new SoftwareBackend(720, 240));
        errApp.dew.resize(720, 240);
        errApp.frame();
        foreach (ref n; errApp.dew.ui.store.nodes)
        {
            if (n.kind != NodeKind.Button) continue;
            const cx = n.x + n.w * 0.5f;
            const cy = n.y + n.h * 0.5f;
            if (n.text == "Update failed") errApp.tap(cx, cy);
            else if (n.text == "Open repository") errApp.tap(cx, cy);
            else if (n.text == "Retry") errApp.tap(cx, cy);
        }
        assert(errBtn && errOpen && errRetry);
    }
}
