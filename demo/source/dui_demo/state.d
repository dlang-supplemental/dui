/// Application state, navigation, local version registry state, and persistent settings for DUI Demo.
module dui_demo.state;

import dui;
import dui.settings_shell : SettingsShellState;
import dui.updates_diagnostics : UpdatesDiagnosticsModel;
import dui_demo.changelog_data : activeChangelogVersion;
import std.file : exists, mkdirRecurse, readText, write;
import std.json : JSONType, JSONValue, parseJSON;
import std.path : buildPath, dirName;
import std.process : environment;
import std.string : strip, toLower;

/// Sections in the Pure Stock DUI Component Showcase.
enum DemoSection : ubyte
{
    overview,
    buttons,
    inputs,
    selects,
    display,
    collectionsCharts,
    layout,
    navOverlays,
    glassMotion,
    settings,
}

static immutable string[10] demoSectionLabels = [
    "Overview",
    "Buttons & Actions",
    "Inputs & Toggles",
    "Selects & Pickers",
    "Display & Status",
    "Collections & Charts",
    "Layout & Containers",
    "Nav & Overlays",
    "Glass & Motion",
    "Settings",
];

static immutable string[10] demoSectionIds = [
    "overview",
    "buttons",
    "inputs",
    "selects",
    "display",
    "collections-charts",
    "layout",
    "nav-overlays",
    "glass-motion",
    "settings",
];

/// Parse a CLI/deep-link section identifier into `DemoSection` (supports friendly widget aliases).
DemoSection parseDemoSection(string rawId) @safe pure nothrow
{
    auto trimmed = rawId.strip;
    char[] buf = new char[trimmed.length];
    foreach (i, char c; trimmed)
        buf[i] = (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
    const id = buf.idup;
    switch (id)
    {
    case "buttons":
    case "button":
    case "actions":
    case "controls":
        return DemoSection.buttons;
    case "inputs":
    case "input":
    case "toggles":
    case "slider":
    case "switch":
    case "textfield":
        return DemoSection.inputs;
    case "selects":
    case "select":
    case "pickers":
    case "picker":
    case "dropdown":
        return DemoSection.selects;
    case "display":
    case "status":
    case "badge":
    case "badges":
    case "meter":
    case "progress":
    case "label":
        return DemoSection.display;
    case "collections-charts":
    case "collections":
    case "charts":
    case "chart":
    case "sparkline":
    case "table":
    case "tree":
        return DemoSection.collectionsCharts;
    case "layout":
    case "containers":
    case "card":
    case "stack":
    case "split":
    case "expander":
        return DemoSection.layout;
    case "nav-overlays":
    case "nav":
    case "navigation":
    case "overlays":
    case "overlay":
    case "splash":
    case "tabs":
    case "breadcrumb":
    case "dialog":
        return DemoSection.navOverlays;
    case "glass-motion":
    case "glass":
    case "motion":
    case "lottie":
    case "backdrop":
        return DemoSection.glassMotion;
    case "settings":
    case "rendering":
    case "updates":
        return DemoSection.settings;
    default:
        return DemoSection.overview;
    }
}

/// Interactive widget state used by the Pure Stock DUI Component Showcase.
struct ShowcaseState
{
    State!size_t clickCount = State!size_t(0);
    State!bool recording = State!bool(false);
    State!bool splitMenuOpen = State!bool(false);
    State!bool swA = State!bool(true);
    State!bool swB = State!bool(false);
    State!bool chkA = State!bool(true);
    State!bool chkB = State!bool(false);
    TriState triState = TriState.indeterminate;
    State!string textInput = State!string("Hello DUI");
    State!string fieldBoxText = State!string("");
    State!string searchText = State!string("");
    State!string areaText = State!string("Multi-line editable text area\nrendering pure stock DUI styling.");
    string renameTitle = "Editable Document Title";
    bool renamingTitle;
    State!float sliderVal = State!float(45f);
    int stepperVal = 4;
    float rangeVal = 60f;
    State!size_t radioIdx = State!size_t(0);

    State!size_t segIdx = State!size_t(0);
    State!size_t comboIdx = State!size_t(1);
    State!bool comboOpen = State!bool(false);
    State!bool selectOpen = State!bool(false);
    size_t selectIdx = 0;
    size_t compoundIdx = 0;
    size_t modeIdx = 1;
    bool modeSliderOn = false;
    bool chipSelectedA = true;
    bool chipSelectedB = false;
    size_t pickedTag = 0;
    bool accentEnabled = false;
    ColorRgba pickedColor = ColorRgba.rgb(0xB0, 0x39, 0x31);
    ColorPickerState colorWheelState = new ColorPickerState();
    FontSizePickerState fontSizeState = new FontSizePickerState();
    int previewFontSize = 14;
    string activeIconChoice = "current";

    State!size_t listIdx = State!size_t(1);
    State!size_t tableRow = State!size_t(0);
    string selectedTreeId = "controls";
    string[] expandedTreeIds = ["controls", "display"];
    State!bool expOpenA = State!bool(true);
    State!bool expOpenB = State!bool(false);
    State!size_t accIdx = State!size_t(0);
    State!float splitSize = State!float(210f);
    float threeLeft = 170f;
    float threeRight = 180f;
    State!float scrollY = State!float(0f);

    State!size_t tabIdx = State!size_t(0);
    State!size_t animTabIdx = State!size_t(0);
    State!bool dialogOpen = State!bool(false);
    State!bool popupOpen = State!bool(false);
    bool companionDetached = false;
    bool sidebarCollapsed = false;
    State!float sidebarWidth = State!float(224f);
    AccentEdge accentEdgeDemo = AccentEdge.left;
    bool accentEdgeTouching = false;
    bool topGlowEnabled = false;
    bool splashCustomMode = true;
    size_t splashShapeIdx = 0;
    size_t splashFinishIdx = 2; /// moltenCrimson
    bool splashCheckerboard = true;
    bool splashAnimated = true;
    bool splashDeterminate = false;
    size_t loadDemoModeIdx = 0; /// 0 = Auto-Warning, 1 = Explicit Dev Loader, 2 = Microservice Slot
    size_t loadDemoStepIdx = 2; /// Active step index inside the simulated Protection History load
    string lastAction = "Ready.";

    void bindAll(ref DuiApp app) @safe
    {
        app.bind(clickCount);
        app.bind(recording);
        app.bind(splitMenuOpen);
        app.bind(swA);
        app.bind(swB);
        app.bind(chkA);
        app.bind(chkB);
        app.bind(textInput);
        app.bind(fieldBoxText);
        app.bind(searchText);
        app.bind(areaText);
        app.bind(sliderVal);
        app.bind(radioIdx);
        app.bind(segIdx);
        app.bind(comboIdx);
        app.bind(comboOpen);
        app.bind(selectOpen);
        app.bind(listIdx);
        app.bind(tableRow);
        app.bind(expOpenA);
        app.bind(expOpenB);
        app.bind(accIdx);
        app.bind(splitSize);
        app.bind(sidebarWidth);
        app.bind(scrollY);
        app.bind(tabIdx);
        app.bind(animTabIdx);
        app.bind(dialogOpen);
        app.bind(popupOpen);
    }
}

/// Persisted user preferences (`%LOCALAPPDATA%\dlang-supplemental\dui-demo\config.json`).
struct DemoConfig
{
    string lastSeenChangelogVersion;
    bool showWhatsNewAfterUpdate = true;
    bool autoCheckUpdates = true;
    bool verboseLogging = false;
    string lastThemeMode = ""; /// "" = follow OS / default light
    string backdropMaterial = "solid";
    bool inAppGlass = true;
    string colorManagementMode = "auto";
    string appColorSpace = "srgb";
    string targetSpaceOverride = "srgb";
    string gamutMapping = "oklch-css4";
    bool softProofOutOfGamut = false;
}

string demoConfigDir() @safe
{
    version (Windows)
    {
        auto base = environment.get("LOCALAPPDATA", "");
        if (!base.length)
            base = environment.get("USERPROFILE", ".");
        return buildPath(base, "dlang-supplemental", "dui-demo");
    }
    else
    {
        auto xdg = environment.get("XDG_CONFIG_HOME", "");
        if (xdg.length)
            return buildPath(xdg, "dlang-supplemental", "dui-demo");
        auto home = environment.get("HOME", ".");
        return buildPath(home, ".config", "dlang-supplemental", "dui-demo");
    }
}

string demoConfigPath() @safe
{
    return buildPath(demoConfigDir(), "config.json");
}

DemoConfig loadDemoConfig() @trusted
{
    DemoConfig cfg;
    const p = demoConfigPath();
    if (!exists(p))
    {
        cfg.lastSeenChangelogVersion = activeChangelogVersion();
        saveDemoConfig(cfg);
        return cfg;
    }
    try
    {
        auto j = parseJSON(readText(p));
        if (j.type == JSONType.object)
        {
            if (auto v = "lastSeenChangelogVersion" in j.object)
                if (v.type == JSONType.string)
                    cfg.lastSeenChangelogVersion = v.str;
            if (auto v = "showWhatsNewAfterUpdate" in j.object)
                if (v.type == JSONType.true_ || v.type == JSONType.false_)
                    cfg.showWhatsNewAfterUpdate = v.boolean;
            if (auto v = "autoCheckUpdates" in j.object)
                if (v.type == JSONType.true_ || v.type == JSONType.false_)
                    cfg.autoCheckUpdates = v.boolean;
            if (auto v = "verboseLogging" in j.object)
                if (v.type == JSONType.true_ || v.type == JSONType.false_)
                    cfg.verboseLogging = v.boolean;
            if (auto v = "lastThemeMode" in j.object)
                if (v.type == JSONType.string)
                    cfg.lastThemeMode = v.str;
            if (auto v = "backdropMaterial" in j.object)
                if (v.type == JSONType.string)
                    cfg.backdropMaterial = v.str;
            if (auto v = "inAppGlass" in j.object)
                if (v.type == JSONType.true_ || v.type == JSONType.false_)
                    cfg.inAppGlass = v.boolean;
            if (auto v = "colorManagementMode" in j.object)
                if (v.type == JSONType.string)
                    cfg.colorManagementMode = v.str;
            if (auto v = "appColorSpace" in j.object)
                if (v.type == JSONType.string)
                    cfg.appColorSpace = v.str;
            if (auto v = "targetSpaceOverride" in j.object)
                if (v.type == JSONType.string)
                    cfg.targetSpaceOverride = v.str;
            if (auto v = "gamutMapping" in j.object)
                if (v.type == JSONType.string)
                    cfg.gamutMapping = v.str;
            if (auto v = "softProofOutOfGamut" in j.object)
                if (v.type == JSONType.true_ || v.type == JSONType.false_)
                    cfg.softProofOutOfGamut = v.boolean;
        }
    }
    catch (Exception)
    {
    }
    return cfg;
}

void saveDemoConfig(const ref DemoConfig cfg) @trusted
{
    try
    {
        const p = demoConfigPath();
        const dir = dirName(p);
        if (!exists(dir))
            mkdirRecurse(dir);
        JSONValue[string] jm;
        jm["lastSeenChangelogVersion"] = JSONValue(cfg.lastSeenChangelogVersion);
        jm["showWhatsNewAfterUpdate"] = JSONValue(cfg.showWhatsNewAfterUpdate);
        jm["autoCheckUpdates"] = JSONValue(cfg.autoCheckUpdates);
        jm["verboseLogging"] = JSONValue(cfg.verboseLogging);
        jm["lastThemeMode"] = JSONValue(cfg.lastThemeMode);
        jm["backdropMaterial"] = JSONValue(cfg.backdropMaterial);
        jm["inAppGlass"] = JSONValue(cfg.inAppGlass);
        jm["colorManagementMode"] = JSONValue(cfg.colorManagementMode);
        jm["appColorSpace"] = JSONValue(cfg.appColorSpace);
        jm["targetSpaceOverride"] = JSONValue(cfg.targetSpaceOverride);
        jm["gamutMapping"] = JSONValue(cfg.gamutMapping);
        jm["softProofOutOfGamut"] = JSONValue(cfg.softProofOutOfGamut);
        write(p, JSONValue(jm).toPrettyString() ~ "\n");
    }
    catch (Exception)
    {
    }
}

/// Complete mutable state for a running DUI Demo instance.
final class DemoAppState
{
    TreeNavigator!DemoSection nav;
    DeepLinkController deepLink;
    SettingsShellState settingsShell;
    RenderPolicy renderPolicy;
    BackdropSettings backdrop;
    DisplayColorProfile displayProfile;
    ShowcaseState showcase;
    DemoConfig config;
    LottieAnimation lottieCheck;
    LottieAnimation lottieGear;
    LottieAnimation lottieBell;
    State!bool lottieLoop = State!bool(true);
    State!bool lottieThemeTint = State!bool(true);
    int lastSectionIdx = 0;
    State!bool autoCheckUpdates = State!bool(true);
    State!bool verboseLogging = State!bool(false);
    State!bool showWhatsNewAfterUpdate = State!bool(true);
    State!bool whatsNewOpen = State!bool(false);
    State!bool versionMenuOpen = State!bool(false);
    State!bool helpOpen = State!bool(false);
    State!string helpQuery = State!string("");
    UpdatesDiagnosticsModel updatesModel;
    RegisteredDemoVersion[] localVersions;
    string statusNote;
    bool isDark;

    /// Host callbacks populated by `win32_host.d` or headless tests.
    void delegate(string text) @trusted onCopyText;
    void delegate(string urlOrPath) @trusted onOpenExternal;
    void delegate() @trusted onCheckUpdates;
    void delegate() @trusted onInstallUpdate;
    void delegate() @trusted onCopyDebugInfo;
    void delegate() @trusted onExportDebugDump;
    void delegate() @trusted onOpenLogFile;
    void delegate() @trusted onOpenLogsFolder;
    void delegate() @trusted onTestBusyOverlay;
    void delegate(LaunchSplashConfig cfg) @trusted onLaunchSplashDemo;
    void delegate(RegisteredDemoVersion target) @trusted onSwitchDemoVersion;
    void delegate() @trusted onOpenDesigner;
    void delegate() @trusted onOpenUpdaterGui;
    void delegate() @trusted onCloseWindow;
    void delegate() @trusted onVerboseChanged;
    void delegate() @trusted onThemeSync;
    void delegate() @trusted onBackdropSync;
    void delegate(BackdropMaterial) @trusted onOpenBackdropExample;
    void delegate(int oldIdx, int newIdx) @safe onSectionChanged;
    void delegate() @trusted onRequestRebuild;
    void delegate() @trusted onShowWhatsNew;
    void delegate() @trusted onOpenHistoryDemo;
    void* hostHwnd;

    this(bool skipConfigDisk = false) @safe
    {
        nav.initRoot(DemoSection.overview, "Showcase");
        settingsShell.activeCategoryId = "rendering";
        lottieCheck = parseLottieJson(lottieCheckmarkJson);
        lottieGear = parseLottieJson(lottieGearJson);
        lottieBell = parseLottieJson(lottieBellJson);
        if (!skipConfigDisk)
        {
            config = loadDemoConfig();
            autoCheckUpdates = config.autoCheckUpdates;
            verboseLogging = config.verboseLogging;
            showWhatsNewAfterUpdate = config.showWhatsNewAfterUpdate;
            backdrop.material = parseBackdropMaterial(config.backdropMaterial, BackdropMaterial.solid);
            backdrop.inAppGlass = config.inAppGlass;
            renderPolicy.color.mode = parseColorManagementMode(config.colorManagementMode);
            renderPolicy.color.appSourceSpace = parseColorSpace(config.appColorSpace);
            renderPolicy.color.targetSpaceOverride = parseColorSpace(config.targetSpaceOverride);
            renderPolicy.color.gamutMapping = parseGamutMapping(config.gamutMapping);
            renderPolicy.color.softProofOutOfGamutWarning = config.softProofOutOfGamut;
            const curVer = activeChangelogVersion();
            if (config.lastSeenChangelogVersion.length
                && config.lastSeenChangelogVersion != curVer
                && config.showWhatsNewAfterUpdate)
            {
                whatsNewOpen = true;
                config.lastSeenChangelogVersion = curVer;
                saveDemoConfig(config);
            }
        }
        else
        {
            config.lastSeenChangelogVersion = activeChangelogVersion();
        }
        updatesModel.appName = "DUI Demo";
        updatesModel.currentVersion = duiVersion;
        updatesModel.buildId = duiVersion;
        updatesModel.toolkit = "dui " ~ duiVersion ~ " / dew " ~ dewVersion;
        updatesModel.daemonStatus = "standalone";
        updatesModel.releaseNotesUrl = "https://github.com/dlang-supplemental/dui/releases/tag/v" ~ duiVersion;
    }

    void bindAll(ref DuiApp app) @safe
    {
        showcase.bindAll(app);
        app.bind(autoCheckUpdates);
        app.bind(verboseLogging);
        app.bind(showWhatsNewAfterUpdate);
        app.bind(whatsNewOpen);
        app.bind(versionMenuOpen);
        app.bind(helpOpen);
        app.bind(helpQuery);
        app.bind(settingsShell.globalSearch);
        app.bind(settingsShell.pageSearch);
        app.bind(showcase.scrollY);
        app.bind(lottieLoop);
        app.bind(lottieThemeTint);
        onRequestRebuild = () @trusted { app.requestRebuild(); };
        nav.attach(app, (DemoSection sec) @safe {
            const int oldIdx = lastSectionIdx;
            const int newIdx = cast(int) sec;
            lastSectionIdx = newIdx;
            if (onSectionChanged !is null && oldIdx != newIdx)
                onSectionChanged(oldIdx, newIdx);
            if (onRequestRebuild !is null)
                onRequestRebuild();
        });
    }

    DemoSection currentSection() const @safe @nogc pure nothrow
    {
        return nav.currentRoute();
    }

    void goSection(DemoSection sec) @safe
    {
        const int oldIdx = cast(int) nav.currentRoute();
        const int newIdx = cast(int) sec;
        lastSectionIdx = oldIdx;
        nav.selectBranch(sec, sec == DemoSection.overview ? "Showcase" : demoSectionLabels[cast(size_t) sec]);
        if (nav.onNodeChanged is null)
        {
            lastSectionIdx = newIdx;
            if (onSectionChanged !is null && oldIdx != newIdx)
                onSectionChanged(oldIdx, newIdx);
            if (onRequestRebuild !is null)
                onRequestRebuild();
        }
    }

    void deepLinkToSetting(string catId, string anchorId) @safe
    {
        deepLink.jumpTo(anchorId, () @safe {
            settingsShell.selectCategory(catId);
            nav.selectBranch(DemoSection.settings, "Settings");
        });
        if (onRequestRebuild !is null)
            onRequestRebuild();
    }

    void persistConfig() @safe
    {
        config.autoCheckUpdates = autoCheckUpdates.value;
        config.verboseLogging = verboseLogging.value;
        config.showWhatsNewAfterUpdate = showWhatsNewAfterUpdate.value;
        config.lastThemeMode = isDark ? "dark" : "light";
        config.backdropMaterial = backdropMaterialId(backdrop.material);
        config.inAppGlass = backdrop.inAppGlass;
        config.colorManagementMode = colorManagementModeId(renderPolicy.color.mode);
        config.appColorSpace = colorSpaceId(renderPolicy.color.appSourceSpace);
        config.targetSpaceOverride = colorSpaceId(renderPolicy.color.targetSpaceOverride);
        config.gamutMapping = gamutMappingId(renderPolicy.color.gamutMapping);
        config.softProofOutOfGamut = renderPolicy.color.softProofOutOfGamutWarning;
        saveDemoConfig(config);
    }
}
