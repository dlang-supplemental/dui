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
}
