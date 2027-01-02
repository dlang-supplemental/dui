/// Structured in-app changelog highlights for DUI Demo ("What's new").
module dui_demo.changelog_data;

import dui : duiVersion;
public import dui.whats_new : WhatsNewHighlight, WhatsNewRelease;

alias ChangelogHighlight = WhatsNewHighlight;
alias ChangelogRelease = WhatsNewRelease;

static immutable ChangelogRelease[] demoChangelogReleases = [
    ChangelogRelease(
        "0.8.39",
        "Dragging or resizing the demo window keeps the current page tree and reuses the GDI bitmap.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.39",
        [
            ChangelogHighlight(
                "sparkles",
                "Resize no longer rebuilds the page",
                "Caption drag and edge resize keep the current widget tree. The window reuses a bucketed GDI bitmap and paints immediately while each frame stays cheap.",
                "",
                ""
            ),
            ChangelogHighlight(
                "layers",
                "Splash preview reuses its last frame",
                "The Nav and Overlays launch-splash preview keeps its raster and GDI text scratch across paints instead of recreating them every frame.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.38",
        "The sidebar collapse control moved into the top bar, and Help can spotlight a control with a short tour.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.38",
        [
            ChangelogHighlight(
                "layers",
                "Collapse sits in the top bar",
                "The sidebar collapse button is in the top row with Help search and the theme switch. Back and Forward for visit history open in their own window.",
                "",
                ""
            ),
            ChangelogHighlight(
                "sparkles",
                "Spotlight tour and Help search",
                "A tour dims the window, circles one control, and uses Prev and Next. Help search highlights a matching control. Desktop spotlight dims the display around the app and still lets clicks reach other apps.",
                "",
                ""
            ),
            ChangelogHighlight(
                "layers",
                "Helper windows keep a themed frame",
                "History, backdrop previews, and other in-process windows drop the standard OS caption. They use a dark-grey rim that stays distinct from the window background and follows dark mode.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.37",
        "Dropdowns and overlays now absorb clicks so the controls underneath stay still.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.37",
        [
            ChangelogHighlight(
                "layers",
                "Menus block the controls underneath",
                "Opening a dropdown no longer lets the first click reach the button or row painted under the menu.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.36",
        "Clicking the main window while What's new is open no longer draws a dark frame around the contents.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.36",
        [
            ChangelogHighlight(
                "layers",
                "No dark frame after What's new loses focus",
                "What's new still dims the main window while the popup is focused. Clicking the main window clears that dim. The window no longer paints a dark band around its edges.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.35",
        "Confirmation and message dialogs now use a themed DUI window instead of native OS chrome.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.35",
        [
            ChangelogHighlight(
                "layers",
                "Themed confirmation windows",
                "Yes/No and OK dialogs follow the app theme and DUI buttons. They still block until dismissed.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.34",
        "What's new cards in Settings stay a readable width and sit in the center of a wide pane.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.34",
        [
            ChangelogHighlight(
                "layout",
                "What's new cards stop stretching",
                "On a wide Settings page the What's new cards keep a readable column and sit in the center. A narrow pane still fills the available width.",
                "settings.whats-new",
                "Open What's new"
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.33",
        "What's new dims the parent with a dark overlay while it is focused.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.33",
        [
            ChangelogHighlight(
                "layers",
                "Parent dims under What's new",
                "The main window darkens while What's new is focused, so the popup stands out. Clicking the parent clears the dim even if What's new is still open.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.32",
        "Alert cards keep the left accent bar inside the rounded card.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.32",
        [
            ChangelogHighlight(
                "square",
                "Alert accent stays inside the card",
                "The bold left bar on alert cards follows the rounded corner instead of sticking out past the card edge.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.31",
        "What's new marks the hero under the card, the demo sidebar can be resized, and compact icons mark selection underneath.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.31",
        [
            ChangelogHighlight(
                "sparkles",
                "What's new hero mark sits under the card",
                "The What's new hero card now draws its accent bar along the bottom of the card.",
                "",
                ""
            ),
            ChangelogHighlight(
                "layout",
                "Demo left panel can be resized",
                "Drag the bar between the demo sidebar and the page to change the panel width.",
                "",
                ""
            ),
            ChangelogHighlight(
                "layers",
                "Compact icons mark selection underneath",
                "When the left panel is compact, the selected icon shows the accent line under the icon.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.30",
        "The Overview button uses the same Home glyph as DevCentr Home.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.30",
        [
            ChangelogHighlight(
                "sparkles",
                "Overview uses the DevCentr Home glyph",
                "The left-panel Overview button now draws the same Home mark as DevCentr Home, including the accent door.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.29",
        "Sidebar icons fade into the chin as they scroll under it.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.29",
        [
            ChangelogHighlight(
                "layers",
                "Icons fade above the sidebar chin",
                "Icons fade in the scrolling rail just above the chin, so they dissolve before they disappear underneath.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.28",
        "What's new fades the parent while it is focused. Clicking the parent restores it and paints a shadow overlay even if What's new is still open.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.28",
        [
            ChangelogHighlight(
                "sparkles",
                "Parent fade while What's new is focused",
                "The main window fades when What's new opens to grab attention.",
                "",
                ""
            ),
            ChangelogHighlight(
                "layers",
                "Clicking the parent restores the shadow overlay",
                "Clicking the main window brings it back, even if What's new is still open, and paints the shadow overlay.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.27",
        "The sidebar chin covers icons that scroll underneath. The compact rail still scrolls and hides its scrollbar. Settings stays on the chin, with DUI Designer above it.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.27",
        [
            ChangelogHighlight(
                "layout",
                "Chin covers scrolling rail icons",
                "The sidebar footer overlays the bottom of the left panel so icons that scroll underneath disappear behind it.",
                "",
                ""
            ),
            ChangelogHighlight(
                "settings",
                "Settings stays on the chin",
                "Settings lives on the sidebar chin. DUI Designer sits above it when that launcher is included.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.26",
        "Primary buttons use the quiet muted fill. Dark mode stays dark, light mode stays light, and secondary buttons sit on a darker fill.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.26",
        [
            ChangelogHighlight(
                "square",
                "Low-contrast primary buttons",
                "The default primary button uses the muted fill and normal label color. Dark mode no longer paints a near-white primary.",
                "",
                ""
            ),
            ChangelogHighlight(
                "layers",
                "Darker secondary buttons",
                "Secondary buttons keep the quiet outline and use a darker fill than the primary.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.25",
        "Collapsed sidebar group menus join the hovered icon, drop the repeated icon, and keep their text steady while they fade in.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.25",
        [
            ChangelogHighlight(
                "layout",
                "Group flyout joins the rail icon",
                "Hovering a collapsed group outlines that button and connects the outline to the menu.",
                "",
                ""
            ),
            ChangelogHighlight(
                "layers",
                "Steady flyout text",
                "The hover menu keeps the same lettering while it fades in, and the title no longer repeats the group icon.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.24",
        "Back from Settings returns to a fully painted Overview, and the bottom-bar version is an underlined App Updater link.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.24",
        [
            ChangelogHighlight(
                "layout",
                "Home stays visible after Settings",
                "Pressing Back from Rendering settings returns to Overview at full brightness.",
                "",
                ""
            ),
            ChangelogHighlight(
                "settings",
                "Underlined version link",
                "The bottom bar shows the current version as an underlined link. Click it to open App Updater.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.23",
        "The left panel uses the stock DevHome chrome icons without tint, category cards fill their row, and the bottom bar version opens App Updater.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.23",
        [
            ChangelogHighlight(
                "layers",
                "Stock chrome icons",
                "Showcase navigation uses the DevHome sidebar drawings in a single foreground color.",
                "",
                ""
            ),
            ChangelogHighlight(
                "settings",
                "Version opens App Updater",
                "The bottom bar shows the current version. Click it to open the App Updater window.",
                "",
                ""
            ),
            ChangelogHighlight(
                "layout",
                "Category cards fill the row",
                "Browse by Category cards in a row share the same height. A short last row stretches to fill leftover width.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.22",
        "Helper windows follow the parent theme, close-button hover is solid red, sidebar rows keep hover fill, and Settings sits at the bottom of the sidebar.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.22",
        [
            ChangelogHighlight(
                "palette",
                "What's new follows the parent theme",
                "What's new and other helper windows stay in sync when you switch the parent window between light and dark.",
                "",
                ""
            ),
            ChangelogHighlight(
                "layers",
                "Settings lives at the bottom of the sidebar",
                "Settings is in the customary bottom-left footer, with DUI Designer above it. The current version is in Settings, not the top bar.",
                "settings.updates",
                "Open this setting"
            ),
            ChangelogHighlight(
                "sparkles",
                "Sidebar hover and close-button red",
                "Sidebar rows keep their hover fill, and the close control paints a solid red on hover.",
                "",
                ""
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.6",
        "Adds perceptual OKLCH color math, animated state layers with radial InkRipple and procedural InkSparkle, native radial top tint glow, spring SwitchControl and SegmentedControl, rounded clipping, blurred elevation shadows, and the DuiThemePack catalog.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.6",
        [
            ChangelogHighlight(
                "sparkles",
                "InkSparkle, InkRipple, and animated state layers",
                "Buttons and interactive rows now support smooth hover/press state layers and clipped expanding radial ripples or procedural golden-angle sparkle bursts via dui.ink.",
                "",
                "",
                "inksparkle-inkripple-and-animated-state-layers"
            ),
            ChangelogHighlight(
                "palette",
                "OKLCH color math and DuiThemePack catalog",
                "Built-in perceptual OKLCH tonal stops and the global DuiThemePack registry let external theme packages like dui-material plug directly into ThemeController.",
                "",
                "",
                "oklch-color-math-and-duithmepack-catalog"
            ),
            ChangelogHighlight(
                "layers",
                "Rounded clips, radial glow, and spring controls",
                "TopTintGlowConfig now renders natively with radial gradients, SwitchControl and SegmentedControl glide on closed-form springs, and rounded containers clip children smoothly.",
                "",
                "",
                "rounded-clips-radial-glow-and-spring-controls"
            ),
        ]
    ),
    ChangelogRelease(
        "0.8.0",
        "Adds EdgeAccentCard, KeyCombo search hints, collapsible icon-only sidebars with 0.5s hover flyouts, top oval tint glow, live split-pane drag updates, and improved What's new popups.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.8.0",
        [
            ChangelogHighlight(
                "layers",
                "EdgeAccentCard with configurable edge offset",
                "Place an accent bar on any edge (left, right, top, or bottom), flush against rounded corners or detached, with automatic inner content clearance.",
                "",
                "",
                "edgeaccentcard-with-configurable-edge-offset"
            ),
            ChangelogHighlight(
                "layout",
                "Collapsible icon-only sidebar with hover flyouts",
                "Collapse navigation groups to single icons. Hovering for half a second fades in a scrollable section overlay or item label.",
                "",
                "",
                "collapsible-icon-only-sidebar-with-hover-flyouts"
            ),
            ChangelogHighlight(
                "sparkles",
                "What's new inherits theme and scrolls with middle-click",
                "Standalone What's new windows automatically inherit the active theme and tint, support middle-click autoscroll, and include an Open in Settings button.",
                "settings.updates",
                "Open this setting",
                "whats-new-inherits-theme-and-scrolls-with-middle-click"
            ),
        ]
    ),
    ChangelogRelease(
        "0.7.3",
        "The launch What's new view now opens in its own edgeless rounded window, and each highlight card jumps to that item in the full release notes.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.7.3",
        [
            ChangelogHighlight(
                "sparkles",
                "What's new opens in its own window",
                "After an update, DUI Demo shows the same highlight cards in a separate rounded window with a close button. Settings still keeps What's new for later visits.",
                "",
                "",
                "whats-new-opens-in-its-own-window"
            ),
            ChangelogHighlight(
                "layers",
                "Highlight cards open the matching notes",
                "Click a card to open that item in the full release notes. Open this setting still jumps straight to the control named on the card.",
                "settings.updates",
                "Open this setting",
                "highlight-cards-open-the-matching-notes"
            ),
        ]
    ),
    ChangelogRelease(
        "0.7.1",
        "Preserves pre-initialized theme tokens and chroma tinting across DuiApp.init() and ensures Alert, UpdatesDiagnostics, CardHeader, SettingRow, PageHeader, NavRow, and single-line text labels wrap or clip cleanly under Overflow.auto_.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.7.1",
        [
            ChangelogHighlight(
                "palette",
                "Preserve launch theme tint",
                "ThemeController.initialized prevents DuiApp.init() from resetting pre-configured theme mode or chroma tints, and setTokens now accepts an explicit ThemeMode.",
            ),
            ChangelogHighlight(
                "layers",
                "Text wrapping & Overflow.auto_ clipping",
                "Core display widgets wrap cleanly inside narrow containers and single-line text under default Overflow.auto_ clips instead of bleeding past its box.",
            ),
        ]
    ),
    ChangelogRelease(
        "0.7.0",
        "DUI Demo is now a focused pure-stock Component Showcase inside dlang-supplemental/dui, with offline local version switching, deep-link CLI flags, and one-click launch to the standalone DUI Designer.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.7.0",
        [
            ChangelogHighlight(
                "layers",
                "Local-only version switcher & deep links",
                "Switch cleanly between locally installed, snapshotted, DUB-cached, or $DUI_DEMO_PATHS builds offline and Docker-safely, preserving your active section and theme.",
            ),
            ChangelogHighlight(
                "sparkles",
                "Separated from DUI Designer",
                "The Craft-style visual UI builder now lives in its own repository (dlang-supplemental/dui-designer) and ships both apps together in one combined installer.",
            ),
        ]
    ),
    ChangelogRelease(
        "0.6.2",
        "Introduces a reusable Riot-launcher-style transparent launch splash overlay with a tesselatable puzzle-piece silhouette, animated metallic finishes, and interactive demos in both Showcase and Sandbox Builder.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.6.2",
        [
            ChangelogHighlight(
                "sparkles",
                "Artistic Launch Splash Overlay",
                "Generic, minimal-boilerplate layered transparent splash window in dui.window.launch_splash featuring a tesselatable puzzle-piece silhouette, four animated metallic finishes, machined bevels, drop shadow, version pill, and alpha-safe Google Sans text.",
            ),
            ChangelogHighlight(
                "layers",
                "Live demos in Showcase and Builder",
                "Explore Generic Stock vs DUI Demo Custom splashes in Nav & Overlays, compose them with the new LaunchSplash component and Splash template in the Sandbox Builder, and launch the real floating window from either surface.",
            ),
        ]
    ),
    ChangelogRelease(
        "0.6.1",
        "Fixes inverted native window frame colors when toggling themes and switches DUI's stock default typeface to open-source Google Sans (SIL OFL 1.1) with crisp GDI+ smoothing.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.6.1",
        [
            ChangelogHighlight(
                "palette",
                "Fixed inverted light/dark window frame",
                "syncNativeWindowFrame now applies the target theme's DWM caption, border, and title text colors immediately on mode toggle instead of the stale pre-transition colors.",
            ),
            ChangelogHighlight(
                "sparkles",
                "Google Sans is now the default DUI font",
                "Open-source Google Sans (SIL OFL 1.1) ships bundled with DUI and DUI Demo, with ClearType Natural rendering and GDI+ smooth text for large variable-font headings.",
                "settings.rendering",
                "Open this setting"
            ),
        ]
    ),
    ChangelogRelease(
        "0.6.0",
        "First standalone release of DUI Demo — a pure stock showcase of every DUI widget paired with a Craft.js-inspired visual UI builder and live Protobuf/gRPC editor RPC.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.6.0",
        [
            ChangelogHighlight(
                "layers",
                "Pure stock component showcase",
                "Browse all five DUI widget packages (controls, display, layout, navigation, overlays) plus charts, waveforms, and app-kit shells with zero consumer styling applied.",
                "settings.rendering",
                "Open this setting"
            ),
            ChangelogHighlight(
                "sparkles",
                "Craft-style interactive sandbox builder",
                "Drag or add widgets from the Toolbox into nested canvas containers, reorder layers, inspect live properties, undo/redo, toggle Edit vs Preview, and open existing .dui.kdl, .json, or .d files.",
                "settings.updates",
                "Open this setting"
            ),
            ChangelogHighlight(
                "terminal",
                "Live Protobuf/gRPC editor RPC",
                "Agents and CLI tools can inspect and edit the live in-memory builder tree over pipe://, unix://, grpc://, or mem:// with zero disk round-trips using dui-demo rpc.",
            ),
            ChangelogHighlight(
                "code",
                "Launch chooser and agentic save-prompt control",
                "Choose between Pure Demo and Sandbox Builder at launch. Unsaved new designs prompt to save after 6 edits, or pass --no-save-prompt to silence the dialog in automated sessions.",
            ),
            ChangelogHighlight(
                "palette",
                "2D rendering policy and diagnostics built in",
                "Tune ClearType font smoothing and vector AA live, inspect redacted debug reports, view rotating logs, and check for updates directly in Settings.",
                "settings.logs",
                "Open this setting"
            ),
        ]
    ),
];

string activeChangelogVersion() @safe pure nothrow
{
    return duiVersion;
}
