/// Entry point for pure DUI Demo — official stock DUI component showcase
/// with local-only Docker-safe version switching, deep-link CLI flags, and DUI Designer cross-launch.
module app;

import app_essentials;
import dew;
import dew.inspect : auditLayout;
import dui;
import dui.updates_diagnostics : UpdatesDiagnosticsModel;
import dui.window.demo_registry : currentDuiPlatformTriplet, discoverLocalDemoVersions,
    launchDemoVersion, launchDuiDesigner, RegisteredDemoVersion, registerLocalDemoVersion;
import dui_demo.demo_pages : presentDemoWhatsNewWindow;
import dui_demo.demo_splash : makeDuiDemoSplashConfig;
import dui_demo.state;
import dui_demo.ui_root : buildDemoRoot;
import std.conv : to;
import std.file : exists, mkdirRecurse, thisExePath, write;
import std.json : JSONValue;
import std.path : buildPath;
import std.stdio : stderr, writeln;
import std.string : startsWith, strip, toLower;
import tgc.gcobj;

version (Windows)
{
    version (DuiDemoWindowed)
    {
        import dui_demo.win32_host : attachParentConsoleForCli, installDemoStartMenuShortcut,
            removeDemoStartMenuShortcut, renderOffscreenPng, Win32DemoHost;
        import dui_demo.history_window : openHistoryNavigationDemoWindow;
        enum bool useWin32Host = true;
    }
    else
        enum bool useWin32Host = false;
}
else
    enum bool useWin32Host = false;

private void projectSnapshot(UpdatesDiagnosticsModel* model, const ref UpdatesDiagnosticsSnapshot snap) @safe
{
    model.appName = snap.appName;
    model.currentVersion = snap.currentVersion;
    model.buildId = snap.buildId;
    model.installChannel = snap.installChannel;
    model.updatePolicy = snap.updatePolicy;
    model.updateStatus = snap.updateStatus;
    model.statusMessage = snap.statusMessage;
    model.latestVersion = snap.latestVersion;
    model.managedCommand = snap.managedCommand;
    model.releaseNotesUrl = snap.releaseNotesUrl;
    model.canApply = snap.canApply;
    model.busy = snap.busy;
    model.osVersion = snap.osVersion;
    model.toolkit = snap.toolkit;
    model.daemonStatus = snap.daemonStatus;
    model.configDir = snap.configDir;
    model.dataDir = snap.dataDir;
    model.executablePath = snap.executablePath;
    model.logFilePath = snap.logFilePath;
    model.logsDir = snap.logsDir;
}

private AppEssentials initEssentials(DemoAppState st) @trusted
{
    BuildInfo info;
    info.appId = "dui-demo";
    info.appName = "DUI Demo";
    info.appVersion = duiVersion;
    info.buildId = duiVersion;
    info.toolkit = "dui " ~ duiVersion ~ " / dew " ~ dewVersion;
    info.repoSlug = "dlang-supplemental/dui";
    info.wingetId = "DlangSupplemental.DuiDesigner";
    info.feedUrl = "https://github.com/dlang-supplemental/dui/releases/latest/download/latest.json";

    auto mgr = new AppEssentials(info, st.verboseLogging.value);
    mgr.extraDebugFieldsProvider = () {
        string[string] extra;
        extra["Section"] = demoSectionIds[cast(size_t) st.currentSection()];
        extra["Local Versions"] = to!string(st.localVersions.length);
        extra["Platform"] = currentDuiPlatformTriplet();
        return extra;
    };
    auto snap = mgr.snapshot();
    projectSnapshot(&st.updatesModel, snap);

    st.onCopyText = (string text) @trusted { copyTextToClipboard(text); };
    st.onOpenExternal = (string urlOrPath) @trusted { openPathExternal(urlOrPath); };
    st.onCopyDebugInfo = () @trusted {
        const ok = mgr.copyDebugInfo();
        st.updatesModel.feedbackMessage = ok ? "Copied redacted debug report to clipboard." : "Clipboard copy failed.";
        if (st.onRequestRebuild !is null) st.onRequestRebuild();
    };
    st.onExportDebugDump = () @trusted {
        try
        {
            const path = mgr.exportDebugDumpFile();
            st.updatesModel.feedbackMessage = "Exported debug dump: " ~ path;
        }
        catch (Exception ex)
        {
            st.updatesModel.feedbackMessage = "Debug dump failed: " ~ ex.msg;
        }
        if (st.onRequestRebuild !is null) st.onRequestRebuild();
    };
    st.onOpenLogFile = () @trusted { mgr.openLogFile(); };
    st.onOpenLogsFolder = () @trusted { mgr.openLogsFolder(); };
    st.onOpenUpdaterGui = () @trusted { mgr.openUpdaterWindow(); };
    st.onCheckUpdates = () @trusted {
        import core.thread : Thread;
        st.updatesModel.busy = true;
        st.updatesModel.statusMessage = "Checking release feed…";
        if (st.onRequestRebuild !is null) st.onRequestRebuild();
        auto t = new Thread(() @trusted {
            auto s = mgr.checkForUpdates();
            projectSnapshot(&st.updatesModel, s);
            if (st.onRequestRebuild !is null) st.onRequestRebuild();
        });
        t.isDaemon = true;
        t.start();
    };
    st.onInstallUpdate = () @trusted {
        import core.thread : Thread;
        auto t = new Thread(() @trusted {
            auto s = mgr.installUpdate();
            projectSnapshot(&st.updatesModel, s);
            if (st.onRequestRebuild !is null) st.onRequestRebuild();
        });
        t.isDaemon = true;
        t.start();
    };
    st.onVerboseChanged = () @trusted {
        mgr.setVerboseLogging(st.verboseLogging.value);
        st.persistConfig();
    };
    return mgr;
}

private void printHelp() @trusted
{
    writeln("DUI Demo ", duiVersion, " — Official pure-stock DUI component showcase");
    writeln();
    writeln("Usage:");
    writeln("  dui-demo [options]");
    writeln();
    writeln("Options:");
    writeln("  --section=<id>       Open directly to a showcase section (overview, buttons, inputs,");
    writeln("                       selects, display, collections-charts, layout, nav-overlays, settings)");
    writeln("  --anchor=<id>        Highlight a deep-link anchor inside the target section");
    writeln("  --theme=light|dark   Override initial theme mode");
    writeln("  --no-splash          Skip the artistic launch splash overlay at startup");
    writeln("  --splash-ms=<ms>     Minimum visible duration for launch splash (default: 850)");
    writeln("  --list-versions      List locally installed/cached dui-demo versions (add --json for JSON)");
    writeln("  --register-version   Register this binary in the local version registry and exit");
    writeln("  --snapshot           With --register-version: cache binary & share Google Sans fonts");
    writeln("  --install-shortcut   Create Windows Start Menu shortcut (DUI Demo.lnk) and exit");
    writeln("  --remove-shortcut    Remove Windows Start Menu shortcut (DUI Demo.lnk) and exit");
    writeln("  --self-test          Run headless UI + layout audit smoke test");
    writeln("  --dump-shots=<dir>   Render Light/Dark PNG screenshots and exit");
    writeln("  --version            Print version and exit");
    writeln("  --help               Show this help text and exit");
}

private int runSelfTest() @trusted
{
    writeln("DUI Demo ", duiVersion, " self-test (headless, 1280x820)");
    auto st = new DemoAppState(true);
    st.localVersions = [
        RegisteredDemoVersion(duiVersion, duiVersion, currentDuiPlatformTriplet(), "dui-demo", true, "current"),
        RegisteredDemoVersion("0.6.2", "0.6.2", currentDuiPlatformTriplet(), "dui-demo-0.6.2", false, "snapshot"),
    ];

    DuiApp app;
    st.bindAll(app);
    app.init((ref UiBuilder ui) @safe => buildDemoRoot(app, st), new SoftwareBackend(1280, 820));
    app.dew.resize(1280, 820);

    size_t failures = 0;
    size_t layoutIssues = 0;

    void checkScreen(string label) @trusted
    {
        app.requestRebuild();
        app.frame();
        auto issues = auditLayout(app.dew.ui.store, app.dew.root, app.dew.list);
        if (issues.length)
        {
            writeln("WARN  ", label, " (", app.dew.ui.store.length, " nodes, ", issues.length, " layout issue(s))");
            foreach (ref iss; issues)
                writeln("      - ", iss.kind, " [", iss.nodeKind, "] \"", iss.text, "\" overflow=", iss.overflowPx, "px ", iss.detail);
            layoutIssues += issues.length;
        }
        else
        {
            writeln("ok    ", label, " (", app.dew.ui.store.length, " nodes)");
        }
    }

    // All 9 Pure Stock Demo sections (light & dark overview)
    st.goSection(DemoSection.overview);
    checkScreen("Demo › Overview (light)");
    app.theme.reset(ThemeMode.dark);
    st.isDark = true;
    checkScreen("Demo › Overview (dark)");
    app.theme.reset(ThemeMode.light);
    st.isDark = false;

    foreach (i; 1 .. demoSectionLabels.length)
    {
        st.goSection(cast(DemoSection) i);
        checkScreen("Demo › " ~ demoSectionLabels[i]);
    }

    // Settings deep-link
    st.deepLinkToSetting("updates", "settings.updates");
    checkScreen("Demo › Settings (deep-link updates)");

    // Local Version Switcher popup open
    st.goSection(DemoSection.overview);
    st.versionMenuOpen = true;
    checkScreen("Demo › Version Switcher Menu");
    st.versionMenuOpen = false;

    writeln("SELF-TEST DONE: ", failures, " failure(s), ", layoutIssues, " layout issue(s)");
    return (failures == 0 && layoutIssues == 0) ? 0 : 1;
}

private int runDumpShots(string outDir) @trusted
{
    if (!exists(outDir))
        mkdirRecurse(outDir);

    auto st = new DemoAppState(true);
    st.localVersions = [
        RegisteredDemoVersion(duiVersion, duiVersion, currentDuiPlatformTriplet(), "dui-demo", true, "current"),
    ];
    DuiApp app;
    st.bindAll(app);
    app.init((ref UiBuilder ui) @safe => buildDemoRoot(app, st), new SoftwareBackend(1280, 820));

    bool ok = true;
    void shoot(string name, bool dark) @trusted
    {
        st.isDark = dark;
        app.theme.reset(dark ? ThemeMode.dark : ThemeMode.light);
        const path = buildPath(outDir, name ~ (dark ? "-dark.png" : "-light.png"));
        static if (useWin32Host)
        {
            if (renderOffscreenPng(app, 1280, 820, path))
                writeln("wrote ", path);
            else
            {
                stderr.writeln("failed ", path);
                ok = false;
            }
        }
        else
        {
            import dew.screenshot : encodeRgbaToPng;
            app.dew.resize(1280, 820);
            app.requestRebuild();
            app.frame();
            auto sw = cast(SoftwareBackend) app.dew.backend;
            ubyte[] rgba;
            uint w, h;
            if (sw !is null && sw.captureRgba(rgba, w, h))
            {
                write(path, encodeRgbaToPng(rgba, w, h));
                writeln("wrote ", path);
            }
        }
    }

    st.goSection(DemoSection.overview);
    shoot("01-demo-overview", false);
    shoot("01-demo-overview", true);

    st.goSection(DemoSection.buttons);
    shoot("02-demo-buttons", false);
    shoot("02-demo-buttons", true);

    st.goSection(DemoSection.glassMotion);
    st.showcase.splashAnimated = false;
    st.lottieLoop = false;
    shoot("03-demo-glass-motion", false);
    shoot("03-demo-glass-motion", true);

    st.goSection(DemoSection.display);
    shoot("04-demo-display", false);

    st.deepLinkToSetting("rendering", "settings.rendering");
    shoot("05-demo-settings-rendering", false);
    shoot("05-demo-settings-rendering", true);
    st.nav.up();
    shoot("08-demo-after-settings-back", false);
    shoot("08-demo-after-settings-back", true);

    st.deepLinkToSetting("whats-new", "settings.updates");
    shoot("06-demo-whats-new-settings", false);
    shoot("06-demo-whats-new-settings", true);

    st.displayProfile = probeWindowDisplayColorProfile(null, true);
    st.deepLinkToSetting("rendering", "settings.color");
    st.renderPolicy.color.mode = ColorManagementMode.forceTargetSpace;
    st.renderPolicy.color.targetSpaceOverride = ColorSpace.srgb;
    app.dew.renderPolicy = st.renderPolicy;
    shoot("07-demo-color-settings", false);
    shoot("07-demo-color-settings", true);

    return ok ? 0 : 1;
}

int main(string[] args)
{
    static if (useWin32Host)
    {
        if (args.length > 1)
            attachParentConsoleForCli();
    }

    string sectionArg;
    string anchorArg;
    string themeArg;
    bool noSplash;
    uint splashMinMs = 850;
    bool selfTest;
    bool listVersions;
    bool jsonOut;
    bool registerVer;
    bool snapshot;
    bool installShortcut;
    bool removeShortcut;
    string dumpShotsDir;

    for (size_t i = 1; i < args.length; i++)
    {
        const a = args[i];
        if (a == "--version" || a == "-V")
        {
            writeln("dui-demo ", duiVersion, " (dui ", duiVersion, ", dew ", dewVersion, ")");
            return 0;
        }
        else if (a == "--help" || a == "-h")
        {
            printHelp();
            return 0;
        }
        else if (a == "--self-test")
            selfTest = true;
        else if (a == "--no-splash")
            noSplash = true;
        else if (a.startsWith("--splash-ms="))
        {
            try splashMinMs = to!uint(a[12 .. $].strip);
            catch (Exception) {}
        }
        else if (a.startsWith("--section="))
            sectionArg = a[10 .. $].strip;
        else if (a.startsWith("--anchor="))
            anchorArg = a[9 .. $].strip;
        else if (a.startsWith("--theme="))
            themeArg = a[8 .. $].toLower.strip;
        else if (a == "--list-versions")
            listVersions = true;
        else if (a == "--json")
            jsonOut = true;
        else if (a == "--register-version")
            registerVer = true;
        else if (a == "--snapshot")
            snapshot = true;
        else if (a == "--install-shortcut")
            installShortcut = true;
        else if (a == "--remove-shortcut")
            removeShortcut = true;
        else if (a.startsWith("--dump-shots="))
            dumpShotsDir = a[13 .. $].strip;
        else if (a == "--dump-shots" && i + 1 < args.length)
            dumpShotsDir = args[++i].strip;
        else
        {
            stderr.writeln("Unknown argument: ", a);
            printHelp();
            return 1;
        }
    }

    if (installShortcut)
    {
        static if (useWin32Host)
            return installDemoStartMenuShortcut() ? 0 : 1;
        else
            return 0;
    }
    if (removeShortcut)
    {
        static if (useWin32Host)
            return removeDemoStartMenuShortcut() ? 0 : 1;
        else
            return 0;
    }
    if (registerVer)
    {
        const ok = registerLocalDemoVersion(duiVersion, thisExePath(), true, "installed", snapshot, true);
        if (jsonOut)
            writeln(JSONValue(["ok": JSONValue(ok), "version": JSONValue(duiVersion), "snapshot": JSONValue(snapshot)]).toString());
        else
            writeln(ok ? ("Registered dui-demo " ~ duiVersion) : "Registration skipped/failed");
        return ok ? 0 : 1;
    }
    if (listVersions)
    {
        auto list = discoverLocalDemoVersions(duiVersion);
        if (jsonOut)
        {
            JSONValue[] arr;
            foreach (ref v; list)
            {
                JSONValue[string] obj;
                obj["version"] = JSONValue(v.version_);
                obj["duiVersion"] = JSONValue(v.duiVersion_);
                obj["platform"] = JSONValue(v.platform);
                obj["exePath"] = JSONValue(v.exePath);
                obj["supportsDeepLinks"] = JSONValue(v.supportsDeepLinks);
                obj["source"] = JSONValue(v.source);
                arr ~= JSONValue(obj);
            }
            writeln(JSONValue(arr).toPrettyString());
        }
        else
        {
            foreach (ref v; list)
                writeln(v.version_, "\t", v.source, "\tdeepLinks=", v.supportsDeepLinks, "\t", v.exePath);
        }
        return 0;
    }
    if (selfTest)
        return runSelfTest();
    if (dumpShotsDir.length)
        return runDumpShots(dumpShotsDir);

    auto st = new DemoAppState(false);
    // Best-effort offline registration (no-ops in CI / read-only containers / DUI_NO_REGISTER=1).
    registerLocalDemoVersion(duiVersion, thisExePath(), true, "installed", false, false);
    st.localVersions = discoverLocalDemoVersions(duiVersion);

    DuiApp app;
    st.bindAll(app);

    if (themeArg == "dark")
        st.isDark = true;
    else if (themeArg == "light")
        st.isDark = false;
    else if (st.config.lastThemeMode == "dark")
        st.isDark = true;
    else if (st.config.lastThemeMode == "light")
        st.isDark = false;
    else
        st.isDark = systemPrefersDark();

    static if (useWin32Host)
    {
        if (!noSplash)
        {
            loadDuiDefaultFonts();
            beginLaunchSplash(makeDuiDemoSplashConfig(st.isDark));
        }
    }

    auto ess = initEssentials(st);

    if (sectionArg.length)
    {
        const sec = parseDemoSection(sectionArg);
        if (sec == DemoSection.settings && anchorArg.length)
            st.deepLinkToSetting(anchorArg.startsWith("settings.updates") ? "updates" : "rendering", anchorArg);
        else
            st.goSection(sec);
    }

    updateLaunchSplash(0.55f, "Building stock UI showcase…");
    app.init((ref UiBuilder ui) @safe => buildDemoRoot(app, st));
    app.dew.renderPolicy = st.renderPolicy;
    app.theme.reset(st.isDark ? ThemeMode.dark : ThemeMode.light);

    scope (exit)
        st.persistConfig();

    static if (useWin32Host)
    {
        auto host = new Win32DemoHost(&app);
        host.activeBackdrop = st.backdrop;
        host.onDisplayProfileChanged = (DisplayColorProfile p) @trusted {
            st.displayProfile = p;
        };
        st.onSectionChanged = (int oldIdx, int newIdx) @safe {
            app.anims.setImmediate("demo.section.page.dir", newIdx > oldIdx ? 1.0f : -1.0f);
            app.anims.restartTo("demo.section.page", 0.0f, 1.0f, 220f, EasingCurve.winuiDecelerate);
        };
        st.onThemeSync = () @trusted { host.syncBackdrop(st.backdrop, st.isDark); st.persistConfig(); };
        st.onBackdropSync = () @trusted { host.syncBackdrop(st.backdrop, st.isDark); st.persistConfig(); };
        st.onOpenBackdropExample = (BackdropMaterial mat) @trusted { host.openBackdropExample(mat, st.isDark); };
        st.onRequestRebuild = () @trusted { app.requestRebuild(); host.invalidate(); };
        st.onTestBusyOverlay = () @trusted { host.flashBusyOverlay(800); };
        st.onCloseWindow = () @trusted { host.closeWindow(); };
        st.onSwitchDemoVersion = (RegisteredDemoVersion target) @trusted {
            const secId = demoSectionIds[cast(size_t) st.currentSection()];
            const themeStr = st.isDark ? "dark" : "light";
            if (launchDemoVersion(target, secId, "", themeStr, true))
                host.closeWindow();
            else
            {
                st.statusNote = "Could not launch dui-demo " ~ target.version_;
                app.requestRebuild();
                host.invalidate();
            }
        };
        st.onOpenDesigner = () @trusted {
            if (!launchDuiDesigner())
            {
                st.statusNote = "DUI Designer not installed — get it from dlang-supplemental/dui-designer";
                app.requestRebuild();
                host.invalidate();
            }
        };
        st.onLaunchSplashDemo = (LaunchSplashConfig cfg) @trusted {
            import core.thread : Thread;
            import core.time : msecs;
            auto runCfg = cfg;
            runCfg.maxLifetimeMs = 4500;
            beginLaunchSplash(runCfg);
            auto t = new Thread(() @trusted {
                Thread.sleep(750.msecs);
                updateLaunchSplash(cfg.progress >= 0 ? 0.35f : -1.0f, "Loading resources…");
                Thread.sleep(850.msecs);
                updateLaunchSplash(cfg.progress >= 0 ? 0.78f : -1.0f, "Finalizing view…");
                Thread.sleep(850.msecs);
                updateLaunchSplash(1.0f, "Ready");
                Thread.sleep(250.msecs);
                endLaunchSplash(0);
            });
            t.isDaemon = true;
            t.start();
        };
        host.onNavBack = () @trusted { st.nav.up(); app.requestRebuild(); };
        host.onNavForward = () @trusted { st.nav.down(); app.requestRebuild(); };

        updateLaunchSplash(0.92f, "Presenting window…");
        if (!host.create("DUI Demo " ~ duiVersion, 1280, 820))
        {
            endLaunchSplash(0);
            stderr.writeln("Failed to create Win32 window.");
            return 1;
        }
        app.hostHwnd = cast(void*) host.hwnd;
        st.hostHwnd = app.hostHwnd;
        st.onOpenHistoryDemo = () @trusted {
            openHistoryNavigationDemoWindow(cast(void*) host.hwnd);
        };
        st.onShowWhatsNew = () @trusted { presentDemoWhatsNewWindow(st, cast(void*) host.hwnd); };
        if (st.whatsNewOpen.value)
            presentDemoWhatsNewWindow(st, cast(void*) host.hwnd);
        if (!noSplash)
            endLaunchSplash(splashMinMs);
        return host.runMessageLoop();
    }
    else
    {
        writeln("DUI Demo ", duiVersion, " (headless build). Use --self-test, --dump-shots=<dir>, or --list-versions.");
        return 0;
    }
}
