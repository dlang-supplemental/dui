/// Entry point for DUI Demo — official stock DUI component showcase & Craft-style Builder.
module app;

import app_essentials;
import dew;
import dew.inspect : auditLayout, LayoutIssue;
import dui;
import dui.probe : DuiProbeBridge;
import dui.updates_diagnostics : UpdatesDiagnosticsModel;
import dui_demo.builder_io : inferDocFormat, loadDocumentFromFile, saveDocumentToFile;
import dui_demo.builder_model : BuilderDocument, makeTemplateDocument;
import dui_demo.builder_rpc;
import dui_demo.demo_splash : makeDuiDemoSplashConfig;
import dui_demo.state;
import dui_demo.ui_root : buildDemoRoot;
import std.conv : to;
import std.file : exists, mkdirRecurse, write;
import std.path : buildPath;
import std.stdio : stderr, writeln;
import std.string : startsWith, strip, toLower;
import tgc.gcobj;

version (Windows)
{
    version (DuiDemoWindowed)
    {
        import dui_demo.win32_host : attachParentConsoleForCli, renderOffscreenPng, Win32DemoHost;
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
    info.wingetId = "DlangSupplemental.DuiDemo";
    info.feedUrl = "https://github.com/dlang-supplemental/dui/releases/latest/download/latest.json";

    auto mgr = new AppEssentials(info, st.verboseLogging.value);
    mgr.extraDebugFieldsProvider = () {
        string[string] extra;
        extra["Mode"] = to!string(st.mode);
        extra["RPC Endpoint"] = st.rpcEndpoint.length ? st.rpcEndpoint : "disabled";
        extra["Builder Nodes"] = to!string(st.builder.doc.nodes.length);
        extra["Save Prompt Silenced"] = st.builder.silenceSavePrompt ? "true" : "false";
        return extra;
    };
    auto snap = mgr.snapshot();
    projectSnapshot(&st.updatesModel, snap);

    st.onCopyText = (string text) @trusted {
        copyTextToClipboard(text);
    };
    st.onOpenExternal = (string urlOrPath) @trusted {
        openPathExternal(urlOrPath);
    };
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
    st.onOpenLogFile = () @trusted {
        mgr.openLogFile();
    };
    st.onOpenLogsFolder = () @trusted {
        mgr.openLogsFolder();
    };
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
    writeln("DUI Demo ", duiVersion, " — Official stock DUI component showcase & Craft-style Builder");
    writeln();
    writeln("Usage:");
    writeln("  dui-demo [options]");
    writeln("  dui-demo rpc <verb> [--endpoint=<uri>] [--json] ...");
    writeln();
    writeln("Options:");
    writeln("  --mode=ask|demo|builder   Launch mode (default: ask — polls user at launch)");
    writeln("  --open=<path>             Open .dui.kdl, .kdl, .json, or .d file directly in Builder");
    writeln("  --no-save-prompt          Silence the >6-edit save prompt on new unsaved designs");
    writeln("  --no-splash               Skip the artistic launch splash overlay at startup");
    writeln("  --splash-ms=<ms>          Minimum visible duration for launch splash (default: 950)");
    writeln("  --rpc=<uri>               Builder RPC endpoint (default: ", defaultBuilderEndpoint, ")");
    writeln("  --no-rpc                  Disable background Builder RPC listener");
    writeln("  --self-test               Run headless UI + layout audit + RPC smoke test");
    writeln("  --dump-shots=<dir>        Render Light/Dark PNG screenshots and exit");
    writeln("  --version                 Print version and exit");
    writeln("  --help                    Show this help text and exit");
}

private int runSelfTest() @trusted
{
    writeln("DUI Demo ", duiVersion, " self-test (headless, 1280x820)");
    auto st = new DemoAppState(true);
    st.builder.silenceSavePrompt = false;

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

    // 1. Launcher chooser
    st.mode = AppMode.launcher;
    checkScreen("Launcher (light)");
    app.theme.reset(ThemeMode.dark);
    st.isDark = true;
    checkScreen("Launcher (dark)");
    app.theme.reset(ThemeMode.light);
    st.isDark = false;

    // 2. All 9 Pure Stock Demo sections
    st.mode = AppMode.demo;
    foreach (i; 0 .. demoSectionLabels.length)
    {
        st.goSection(cast(DemoSection) i);
        checkScreen("Demo › " ~ demoSectionLabels[i]);
    }

    // 3. Settings deep-link
    st.deepLinkToSetting("updates", "settings.updates");
    checkScreen("Demo › Settings (deep-link updates)");

    // 4. Sandbox Builder Edit, Preview, Code
    st.mode = AppMode.builder;
    st.builder.initWithTemplate("settings_form", true);
    checkScreen("Builder › Edit (settings_form)");
    st.builder.previewMode = true;
    checkScreen("Builder › Preview");
    st.builder.previewMode = false;
    st.builder.stageTab = "code";
    checkScreen("Builder › Code (.dui.kdl)");
    st.builder.stageTab = "canvas";

    // 5. Live RPC mutations + >6-edit save prompt trigger
    auto svc = new BuilderRpcService(st, &app);
    DuiProbeBridge probe;
    probe.app = &app;
    auto rpcHost = new DuiDemoRpcHost(svc, probe.makeService());
    rpcHost.start("mem://dui-demo-selftest");
    scope (exit) rpcHost.stop();
    st.rpcEndpoint = "mem://dui-demo-selftest";

    auto client = new BuilderRpcClient("mem://dui-demo-selftest");
    foreach (i; 0 .. 7)
    {
        AddNodeRequest req;
        req.parentId = "ROOT";
        req.type = i == 0 ? "Badge" : "Label";
        req.props = [PropEntry("text", "RPC Node " ~ to!string(i))];
        BuilderMutationResponse mr;
        auto r = client.addNode(req, mr);
        if (!r.isOk || !mr.ok)
        {
            writeln("FAIL  RPC AddNode ", i, ": ", r.message, " ", mr.message);
            failures++;
        }
    }
    if (!st.builder.savePromptOpen)
    {
        writeln("FAIL  Save prompt did not open after 7 edits on new unsaved design");
        failures++;
    }
    else
    {
        checkScreen("Builder › Save Prompt (>6 edits)");
    }

    // 6. Silenced save prompt check
    st.builder.silenceSavePrompt = true;
    st.builder.initWithTemplate("dashboard", true);
    foreach (i; 0 .. 8)
        st.builder.addNode("ROOT", "Badge");
    if (st.builder.savePromptOpen)
    {
        writeln("FAIL  --no-save-prompt failed to suppress save prompt");
        failures++;
    }
    checkScreen("Builder › Dashboard (silenced prompt)");

    st.builder.initWithTemplate("splash", true);
    checkScreen("Builder › Splash");

    writeln("SELF-TEST DONE: ", failures, " failure(s), ", layoutIssues, " layout issue(s)");
    return (failures == 0 && layoutIssues == 0) ? 0 : 1;
}

private int runDumpShots(string outDir) @trusted
{
    if (!exists(outDir))
        mkdirRecurse(outDir);

    auto st = new DemoAppState(true);
    DuiApp app;
    st.bindAll(app);
    app.init((ref UiBuilder ui) @safe => buildDemoRoot(app, st), new SoftwareBackend(1280, 820));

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
                stderr.writeln("failed ", path);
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

    st.mode = AppMode.launcher;
    shoot("01-launcher", false);
    shoot("01-launcher", true);

    st.mode = AppMode.demo;
    st.goSection(DemoSection.overview);
    shoot("02-demo-overview", false);
    shoot("02-demo-overview", true);

    st.goSection(DemoSection.buttons);
    shoot("03-demo-buttons", false);

    st.goSection(DemoSection.display);
    shoot("04-demo-display", false);

    st.goSection(DemoSection.collectionsCharts);
    shoot("05-demo-charts", false);
    shoot("05-demo-charts", true);

    st.mode = AppMode.builder;
    st.builder.initWithTemplate("settings_form", true);
    shoot("06-builder-edit", false);
    shoot("06-builder-edit", true);

    st.mode = AppMode.demo;
    st.showcase.splashAnimated = false;
    st.showcase.splashCustomMode = true;
    st.showcase.splashShapeIdx = 0; // puzzleTile
    st.showcase.splashFinishIdx = 2; // moltenCrimson
    st.goSection(DemoSection.navOverlays);
    shoot("07-demo-splash-overlays", false);
    shoot("07-demo-splash-overlays", true);

    st.mode = AppMode.builder;
    st.builder.initWithTemplate("splash", true);
    if (auto p = "node-3" in st.builder.doc.nodes)
        p.props["animated"] = "false";
    shoot("08-builder-splash", false);
    shoot("08-builder-splash", true);

    return 0;
}

int main(string[] args)
{
    static if (useWin32Host)
    {
        if (args.length > 1)
            attachParentConsoleForCli();
    }

    if (args.length > 1 && args[1] == "rpc")
        return runRpcCli(args[2 .. $]);

    string modeArg = "ask";
    string openPath;
    string rpcUri = defaultBuilderEndpoint;
    bool disableRpc;
    bool noSavePrompt;
    bool noSplash;
    uint splashMinMs = 950;
    bool selfTest;
    string dumpShotsDir;

    foreach (a; args[1 .. $])
    {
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
        else if (a == "--no-save-prompt")
            noSavePrompt = true;
        else if (a == "--no-splash")
            noSplash = true;
        else if (a.startsWith("--splash-ms="))
        {
            try splashMinMs = to!uint(a[12 .. $].strip);
            catch (Exception) {}
        }
        else if (a == "--no-rpc")
            disableRpc = true;
        else if (a.startsWith("--mode="))
            modeArg = a[7 .. $].toLower.strip;
        else if (a.startsWith("--open="))
            openPath = a[7 .. $].strip;
        else if (a.startsWith("--rpc="))
            rpcUri = a[6 .. $].strip;
        else if (a.startsWith("--dump-shots="))
            dumpShotsDir = a[13 .. $].strip;
        else
        {
            stderr.writeln("Unknown argument: ", a);
            printHelp();
            return 1;
        }
    }

    if (selfTest)
        return runSelfTest();

    if (dumpShotsDir.length)
        return runDumpShots(dumpShotsDir);

    auto st = new DemoAppState(false);
    st.builder.silenceSavePrompt = noSavePrompt;

    if (openPath.length)
    {
        BuilderDocument loaded;
        string fmt, err;
        if (loadDocumentFromFile(openPath, loaded, fmt, err))
        {
            st.builder.doc = loaded;
            st.builder.history.clear();
            st.builder.selectedId = loaded.rootId;
            st.builder.filePath = openPath;
            st.builder.isNewUnsaved = false;
            st.builder.unsavedChangeCount = 0;
            st.builder.statusMessage = "Opened " ~ openPath;
            st.mode = AppMode.builder;
        }
        else
        {
            stderr.writeln("Failed to open ", openPath, ": ", err);
            st.mode = AppMode.builder;
            st.builder.statusMessage = err;
        }
    }
    else if (modeArg == "demo")
        st.mode = AppMode.demo;
    else if (modeArg == "builder")
        st.mode = AppMode.builder;
    else
        st.mode = AppMode.launcher;

    DuiApp app;
    st.bindAll(app);

    // Determine initial theme before launching the artistic startup splash so finishes match.
    if (st.config.lastThemeMode == "dark")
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

    updateLaunchSplash(0.35f, "Building stock UI tree…");
    app.init((ref UiBuilder ui) @safe => buildDemoRoot(app, st));
    app.theme.reset(st.isDark ? ThemeMode.dark : ThemeMode.light);

    auto rpcSvc = new BuilderRpcService(st, &app);
    DuiProbeBridge probe;
    probe.app = &app;
    DuiDemoRpcHost rpcHost;

    if (!disableRpc)
    {
        updateLaunchSplash(0.65f, "Starting Builder RPC…");
        try
        {
            rpcHost = new DuiDemoRpcHost(rpcSvc, probe.makeService());
            st.rpcEndpoint = rpcHost.start(rpcUri);
            ess.logger.info("Builder RPC listening on " ~ st.rpcEndpoint);
        }
        catch (Exception ex)
        {
            ess.logger.warn("Builder RPC failed to start on " ~ rpcUri ~ ": " ~ ex.msg);
            st.rpcEndpoint = "";
        }
    }
    scope (exit)
    {
        if (rpcHost !is null)
            rpcHost.stop();
        st.persistConfig();
    }

    static if (useWin32Host)
    {
        auto host = new Win32DemoHost(&app);
        rpcSvc.uiMarshal = &host.marshalSync;
        st.onThemeSync = () @trusted { host.syncThemeChrome(); st.persistConfig(); };
        st.onRequestRebuild = () @trusted { app.requestRebuild(); host.invalidate(); };
        st.onTestBusyOverlay = () @trusted { host.flashBusyOverlay(800); };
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
        st.onRequestOpenFile = () @trusted {
            const path = host.openFileDialog();
            if (!path.length) return;
            BuilderDocument doc;
            string fmt, err;
            if (loadDocumentFromFile(path, doc, fmt, err))
            {
                st.builder.doc = doc;
                st.builder.history.clear();
                st.builder.selectedId = doc.rootId;
                st.builder.filePath = path;
                st.builder.isNewUnsaved = false;
                st.builder.unsavedChangeCount = 0;
                st.builder.savePromptOpen = false;
                st.builder.statusMessage = "Opened " ~ path;
                st.mode = AppMode.builder;
            }
            else
                st.builder.statusMessage = err;
            app.requestRebuild();
            host.invalidate();
        };
        st.onRequestSaveFile = () @trusted {
            string path = st.builder.filePath;
            if (!path.length)
                path = host.saveFileDialog("design.dui.kdl");
            if (!path.length) return;
            string err;
            if (saveDocumentToFile(st.builder.doc, path, inferDocFormat(path), err))
                st.builder.markSaved(path);
            else
                st.builder.statusMessage = err;
            app.requestRebuild();
            host.invalidate();
        };
        st.onRequestSaveFileAs = () @trusted {
            const path = host.saveFileDialog("design.dui.kdl");
            if (!path.length) return;
            string err;
            if (saveDocumentToFile(st.builder.doc, path, inferDocFormat(path), err))
                st.builder.markSaved(path);
            else
                st.builder.statusMessage = err;
            app.requestRebuild();
            host.invalidate();
        };
        st.onRequestExportD = () @trusted {
            const path = host.saveFileDialog("screen.d", "Export Pure D Source");
            if (!path.length) return;
            string err;
            if (saveDocumentToFile(st.builder.doc, path, "d", err))
                st.builder.statusMessage = "Exported Pure D to " ~ path;
            else
                st.builder.statusMessage = err;
            app.requestRebuild();
            host.invalidate();
        };
        host.onSaveShortcut = st.onRequestSaveFile;
        host.onUndoShortcut = () @trusted { st.builder.undo(); app.requestRebuild(); };
        host.onRedoShortcut = () @trusted { st.builder.redo(); app.requestRebuild(); };
        host.onNavBack = () @trusted {
            if (st.mode == AppMode.demo) { st.nav.back(); app.requestRebuild(); }
        };
        host.onNavForward = () @trusted {
            if (st.mode == AppMode.demo) { st.nav.forward(); app.requestRebuild(); }
        };

        updateLaunchSplash(0.92f, "Presenting window…");
        if (!host.create("DUI Demo " ~ duiVersion, 1280, 820))
        {
            endLaunchSplash(0);
            stderr.writeln("Failed to create Win32 window.");
            return 1;
        }
        if (!noSplash)
            endLaunchSplash(splashMinMs);
        return host.runMessageLoop();
    }
    else
    {
        writeln("DUI Demo ", duiVersion, " (headless build). Use --self-test, --dump-shots=<dir>, or `rpc`.");
        return 0;
    }
}
