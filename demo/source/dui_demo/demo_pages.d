/// Pure stock DUI component showcase — zero consumer styling or theme overrides.
module dui_demo.demo_pages;

import dui;
import dui.render_settings : RenderingSettingsCard;
import dui.settings_shell : SettingsCategorySpec, SettingsChromeActions, SettingsShell;
import dui.updates_diagnostics : UpdatesDiagnosticsActions, UpdatesDiagnosticsSection;
import dui.whats_new : WhatsNewActions, WhatsNewCards;
import dui.window.whats_new_window : showWhatsNewWindow;
import dui_demo.changelog_data : activeChangelogVersion, demoChangelogReleases;
import dui_demo.demo_splash : drawDuiDemoSplashArtwork;
import dui_demo.state;
import std.conv : to;
import std.format : format;
import std.functional : toDelegate;
import std.math : cos, sin;

private ButtonVariant parseVariantBtn(int i) @safe pure nothrow
{
    final switch (i)
    {
    case 0: return ButtonVariant.accent;
    case 1: return ButtonVariant.secondary;
    case 2: return ButtonVariant.bordered;
    case 3: return ButtonVariant.plain;
    case 4: return ButtonVariant.destructive;
    case 5: return ButtonVariant.link;
    }
}

private void toggleString(ref string[] list, string id) @safe
{
    import std.algorithm : countUntil;
    const pos = list.countUntil(id);
    if (pos >= 0)
        list = list[0 .. pos] ~ list[pos + 1 .. $];
    else
        list ~= id;
}

private bool containsString(const(string)[] list, string id) @safe pure nothrow
{
    foreach (s; list)
        if (s == id)
            return true;
    return false;
}

private const(IconGlyph)* sectionIcon(DemoSection s) @safe
{
    final switch (s)
    {
    case DemoSection.overview:          return &iconHome;
    case DemoSection.buttons:           return &duiIconCheck;
    case DemoSection.inputs:            return &duiIconType;
    case DemoSection.selects:           return &duiIconSliders;
    case DemoSection.display:           return &duiIconActivity;
    case DemoSection.collectionsCharts: return &duiIconChart;
    case DemoSection.layout:            return &duiIconGrid;
    case DemoSection.navOverlays:       return &duiIconEnvironments;
    case DemoSection.glassMotion:       return &duiIconInspect;
    case DemoSection.settings:          return &duiIconSettings;
    }
}

private ClickHandler makeDemoNavClick(DemoAppState st, DemoSection sec) @safe
{
    return () @safe { st.goSection(sec); };
}

/// Build the full Pure Stock DUI Showcase (sidebar + breadcrumbs + active section body).
Widget buildDemoShell(ref DuiApp app, DemoAppState st) @trusted
{
    void rebuild() @safe
    {
        if (st.onRequestRebuild !is null)
            st.onRequestRebuild();
    }

    SidebarActionItem[] coreItems;
    SidebarActionItem[] layoutItems;
    foreach (i, lbl; demoSectionLabels)
    {
        if (i > 8)
            continue;
        auto sec = cast(DemoSection) i;
        auto it = SidebarActionItem(demoSectionIds[i], sectionIcon(sec), lbl, "",
            st.currentSection() == sec,
            makeDemoNavClick(st, sec),
            "demo.nav." ~ demoSectionIds[i]);
        if (i <= 4)
            coreItems ~= it;
        else
            layoutItems ~= it;
    }

    SidebarEntry[] entries = [
        SidebarEntry.item(coreItems[0]),
        SidebarEntry.separator(),
        SidebarEntry.group(SidebarGroup("controls", "Controls & Display", &duiIconSliders, coreItems[1 .. $])),
        SidebarEntry.group(SidebarGroup("surfaces", "Layout & Motion", &duiIconGrid, layoutItems)),
    ];

    auto appPtr = &app;
    app.buildHoverFlyout = (ref UiBuilder ui, float, float) @trusted {
        return buildSidebarHoverFlyout(entries, appPtr.hoverFlyouts.activeId, () @safe {
            appPtr.hoverFlyouts.dismissImmediate();
        });
    };

    Widget[] sidebarHeader;
    Widget[] sidebarFooter = st.showcase.sidebarCollapsed
        ? [
            VStack(
                HStack(VectorIconButton(&duiIconTools, () @safe {
                        if (st.onOpenDesigner !is null) st.onOpenDesigner();
                    }, ButtonVariant.bordered, false, 36, 16, SurfaceRole.listRow, "Open DUI Designer"))
                    .width(Length.percent(100)).justifyContent(JustifyContent.Center),
                HStack(VectorIconButton(&duiIconSettings, () @safe {
                        st.goSection(DemoSection.settings);
                    }, ButtonVariant.plain, false, 36, 16, SurfaceRole.listRow, "Settings",
                        IconMotionKind.spinOnce, &app.anims, "demo.settings.ic"))
                    .width(Length.percent(100)).justifyContent(JustifyContent.Center)
            ).spacing(4).width(Length.percent(100))
        ]
        : [
            VStack(
                Separator(false),
                IconLabelButton(&duiIconTools, "Open DUI Designer", () @safe {
                    if (st.onOpenDesigner !is null) st.onOpenDesigner();
                }, ButtonVariant.bordered, false, 16, IconMotionKind.wiggleLeftRight, &app.anims, "demo.designer.ic")
                    .width(Length.percent(100)).anchorId("demo.open_designer"),
                IconLabelButton(&duiIconSettings, "Settings", () @safe {
                    st.goSection(DemoSection.settings);
                }, ButtonVariant.plain, false, 16, IconMotionKind.spinOnce, &app.anims, "demo.settings.ic")
                    .width(Length.percent(100)).anchorId("demo.settings")
            ).spacing(6).paddingXY(8, 0).width(Length.percent(100))
        ];

    auto sidebar = CollapsibleSidebar(
        entries,
        st.showcase.sidebarCollapsed,
        () @safe {
            st.showcase.sidebarCollapsed = !st.showcase.sidebarCollapsed;
            rebuild();
        },
        st.showcase.sidebarCollapsed ? 56f : st.showcase.sidebarWidth.value,
        56f, sidebarHeader, sidebarFooter, "demo.sidebar.scroll", false
    );

    const cur = st.currentSection();
    if (cur == DemoSection.settings)
        return buildSettingsView(app, st);

    Widget content = AnimatedPageStack(0, &app.anims, "demo.section.page", [buildSectionContent(app, st, cur)], false, 20f);
    Widget[] topKids;
    if (cur != DemoSection.overview)
    {
        const rawCrumbs = st.nav.currentCrumbs();
        const(char)[][] crumbs;
        foreach (c; rawCrumbs)
            crumbs ~= c;
        topKids ~= Breadcrumb(crumbs, (size_t idx) @safe {
            if (st.nav.selectCrumb(idx) && st.onRequestRebuild !is null)
                st.onRequestRebuild();
        });
        topKids ~= FlushSeparator(false);
    }

    topKids ~= ScrollView(
        VStack(content)
            .spacing(14)
            .padding(20)
            .width(Length.percent(100))
            .alignItems(AlignItems.Stretch)
    ).flexGrow(1).width(Length.percent(100)).clipContent(true).middleClickScroll(true)
     .alignItems(AlignItems.Stretch);

    auto mainPane = VStack(topKids).spacing(0).flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
    if (st.showcase.sidebarCollapsed)
        return HStack(
            sidebar,
            Separator(true),
            mainPane
        ).spacing(0).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    return SplitPane("demo.sidebar", sidebar, mainPane, st.showcase.sidebarWidth, false, 188f, 400f);
}

private Widget buildSectionContent(ref DuiApp app, DemoAppState st, DemoSection sec) @trusted
{
    final switch (sec)
    {
    case DemoSection.overview:          return buildOverview(st);
    case DemoSection.buttons:           return buildButtons(app, st);
    case DemoSection.inputs:            return buildInputs(st);
    case DemoSection.selects:           return buildSelects(app, st);
    case DemoSection.display:           return buildDisplay(st);
    case DemoSection.collectionsCharts: return buildCollectionsAndCharts(st);
    case DemoSection.layout:            return buildLayout(st);
    case DemoSection.navOverlays:       return buildNavAndOverlays(app, st);
    case DemoSection.glassMotion:       return buildGlassAndMotion(app, st);
    case DemoSection.settings:          return buildSettingsView(app, st);
    }
}

private Widget buildOverview(DemoAppState st) @trusted
{
    Widget jumpCard(string title, string desc, DemoSection target, const(IconGlyph)* ico) @safe
    {
        return Card(
            HStack(VectorIcon(ico, 18), Label(title, LabelStyle.headline).margin(0))
                .spacing(8).alignItems(AlignItems.Center),
            Label(desc, LabelStyle.secondary).wrap(true).width(Length.percent(100)).margin(0),
            HStack(
                StyledButton("Explore", ButtonVariant.bordered, () @safe { st.goSection(target); })
            ).width(Length.percent(100))
        );
    }

    auto kpis = HStack(
        MetricStatCard("Widget Packages", "5", "controls, display, layout, navigation, overlays").flexGrow(1),
        MetricStatCard("Core Modules", "21", "theme, anim, state, probe, hybrid, defaults").flexGrow(1),
        MetricStatCard("DUI Version", "v" ~ duiVersion, "Built on dew " ~ dewVersion).flexGrow(1)
    ).spacing(12).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    Widget[] cards = [
        jumpCard("Buttons & Actions", "Styled, icon, ghost, soft-close, split, dropdown, record, and links.", DemoSection.buttons, &duiIconCheck),
        jumpCard("Inputs & Toggles", "Text fields, search, text areas, switches, checkboxes, radios, sliders.", DemoSection.inputs, &duiIconType),
        jumpCard("Selects & Pickers", "Segmented groups, combo boxes, tag clouds, color wheel, font size.", DemoSection.selects, &duiIconSliders),
        jumpCard("Display & Status", "Typography, badges, circular checks, LEDs, meters, capacity, skeletons.", DemoSection.display, &duiIconActivity),
        jumpCard("Collections & Charts", "Lists, DataTable, TreeView, 13 chart types, waveforms, SPL card.", DemoSection.collectionsCharts, &duiIconChart),
        jumpCard("Layout & Containers", "Cards, GroupBox, CardGrid expand/contract fill, SplitPane, ThreePane, Expander, Accordion.", DemoSection.layout, &duiIconGrid),
        jumpCard("Nav & Overlays", "Tabs, breadcrumbs, launch splash, dialogs, menus, tooltips, companion.", DemoSection.navOverlays, &duiIconEnvironments),
        jumpCard("Settings & Diagnostics", "Embedded SettingsShell, 2D rendering policy, What's New, updater.", DemoSection.settings, &duiIconSettings),
    ];

    return VStack(
        PageHeader("Stock DUI Component Showcase",
            "Every widget below renders directly from import dui; with zero consumer overrides or custom CSS/theme mods."),
        kpis,
        Card(
            CardHeader("Visual UI Designer",
                "Open the standalone Craft-style DUI Designer to compose layouts, export .dui.kdl/.json/.d, or edit live via Protobuf/gRPC RPC."),
            HStack(
                IconLabelButton(lucideWrench(), "Open DUI Designer", () @safe {
                    if (st.onOpenDesigner !is null) st.onOpenDesigner();
                }, ButtonVariant.accent).anchorId("overview.open_designer"),
                StyledButton("Rendering settings", ButtonVariant.bordered, () @safe {
                    st.deepLinkToSetting("rendering", "settings.rendering");
                })
            ).spacing(8)
        ),
        SectionHeader("Browse by Category"),
        CardGrid(cards, 920f, 250f, 12f),
        Card(
            KeyValueRow("Last action", st.showcase.lastAction),
            KeyValueRow("Local versions", to!string(st.localVersions.length ? st.localVersions.length : 1) ~ " discovered"),
            KeyValueRow("Theme mode", st.isDark ? "Dark (stock DUI darkTokens)" : "Light (stock DUI lightTokens)")
        )
    ).spacing(14).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private Widget buildButtons(ref DuiApp app, DemoAppState st) @trusted
{
    auto sh = &st.showcase;
    auto countBadge = Badge(format("Clicks: %s", sh.clickCount.value), BadgeVariant.secondary);

    Widget[] variantsRow = [
        StyledButton("Primary", ButtonVariant.accent, () @safe { sh.clickCount = sh.clickCount.value + 1; sh.lastAction = "Primary clicked"; }),
        StyledButton("Secondary", ButtonVariant.secondary, () @safe { sh.clickCount = sh.clickCount.value + 1; sh.lastAction = "Secondary clicked"; }),
        StyledButton("Bordered", ButtonVariant.bordered, () @safe { sh.clickCount = sh.clickCount.value + 1; sh.lastAction = "Bordered clicked"; }),
        StyledButton("Plain", ButtonVariant.plain, () @safe { sh.clickCount = sh.clickCount.value + 1; sh.lastAction = "Plain clicked"; }),
        StyledButton("Destructive", ButtonVariant.destructive, () @safe { sh.clickCount = sh.clickCount.value + 1; sh.lastAction = "Destructive clicked"; }),
        StyledButton("Selected", ButtonVariant.secondary, () @safe { sh.lastAction = "Selected clicked"; }, false, true),
        StyledButton("Disabled", ButtonVariant.accent, null, true),
    ];

    SplitMenuAction[] splitActions = [
        SplitMenuAction("Build Debug", lucideWrench(), () @safe { sh.lastAction = "Split: Build Debug"; }),
        SplitMenuAction("Build Release", lucideSparkles(), () @safe { sh.lastAction = "Split: Build Release"; }),
        SplitMenuAction("Clean Output", lucideTrash(), () @safe { sh.lastAction = "Split: Clean Output"; }),
    ];

    return VStack(
        PageHeader("Buttons & Actions", "All interactive button variants from dui.controls.button."),
        Card(
            SectionHeader("StyledButton Variants", countBadge),
            ButtonWrap(variantsRow, null, 0f, 8f),
            HStack(
                Label("Inline link:", LabelStyle.secondary),
                Hyperlink("Open dlang-supplemental/dui on GitHub", () @safe {
                    sh.lastAction = "Hyperlink clicked";
                    if (st.onOpenExternal !is null) st.onOpenExternal("https://github.com/dlang-supplemental/dui");
                }, LabelStyle.body, true)
            ).spacing(6).alignItems(AlignItems.Center)
        ),
        Card(
            SectionHeader("Icon, Ghost, SoftClose, Theme & Record Buttons"),
            HStack(
                IconButton("+", () @safe { sh.clickCount = sh.clickCount.value + 1; }, ButtonVariant.bordered, false, "Increment counter"),
                VectorIconButton(lucideSearch(), () @safe { sh.lastAction = "Search icon"; }, ButtonVariant.bordered, false, 30, 16, SurfaceRole.listRow, "Search"),
                VectorIconButton(lucideSave(), () @safe { sh.lastAction = "Save icon"; }, ButtonVariant.plain, false, 30, 16, SurfaceRole.listRow, "Save"),
                IconLabelButton(lucideCopy(), "Copy", () @safe { sh.lastAction = "Copy icon+label"; }, ButtonVariant.bordered),
                IconLabelButton(lucideRefreshCw(), "Refresh", () @safe { sh.lastAction = "Refresh icon+label"; }, ButtonVariant.secondary),
                GhostIconButton(lucidePin(), () @safe { sh.lastAction = "Ghost pin"; }, true, 28, 15, "Pinned"),
                SoftCloseButton(() @safe { sh.lastAction = "SoftClose clicked"; }, &app.anims),
                ThemeToggleButton(st.isDark, () @safe {
                    st.isDark = !st.isDark;
                    app.theme.setMode(st.isDark ? ThemeMode.dark : ThemeMode.light);
                    if (st.onThemeSync !is null) st.onThemeSync();
                    if (st.onRequestRebuild !is null) st.onRequestRebuild();
                }),
                RecordButton(sh.recording.value, () @safe {
                    sh.recording = !sh.recording.value;
                    sh.lastAction = sh.recording.value ? "Recording ON" : "Recording OFF";
                }, 40f)
            ).spacing(10).flexWrap(FlexWrap.Wrap).alignItems(AlignItems.Center)
        ),
        Card(
            SectionHeader("SplitButton, DropdownButton & ClickRow"),
            HStack(
                SplitButton(lucideWrench(), "Build", () @safe { sh.lastAction = "Split primary Build"; },
                    () @safe { sh.splitMenuOpen = !sh.splitMenuOpen.value; },
                    ButtonVariant.bordered, sh.splitMenuOpen.value),
                DropdownButton(lucidePlus(), "Quick Add", () @safe { sh.lastAction = "DropdownButton clicked"; }, ButtonVariant.accent)
            ).spacing(10).alignItems(AlignItems.Center),
            sh.splitMenuOpen.value
                ? buildSplitDropdownMenu(splitActions, () @safe { sh.splitMenuOpen = false; })
                : Container().height(0),
            Separator(false),
            ClickRow(
                HStack(VectorIcon(lucideFolder(), 16), Label("Clickable list row (ClickRow)", LabelStyle.body), Spacer(), Badge("Stock", BadgeVariant.secondary))
                    .spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center),
                true, () @safe { sh.lastAction = "ClickRow activated"; }
            )
        )
    ).spacing(14).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private Widget buildInputs(DemoAppState st) @trusted
{
    auto sh = &st.showcase;
    State!string renameState = State!string(sh.renameTitle);
    State!bool editingState = State!bool(sh.renamingTitle);

    return VStack(
        PageHeader("Inputs & Toggles", "Text fields, search, text areas, switches, checkboxes, radios, sliders, and steppers."),
        Card(
            SectionHeader("Text Inputs"),
            formRow("TextField", boundTextField(sh.textInput, "Type text…").width(Length.percent(100))),
            formRow("FieldBox", FieldBox(sh.fieldBoxText, "Single-line box input…").width(Length.percent(100))),
            formRow("SearchField (with KeyCombo)", SearchField(sh.searchText, "Filter widgets…", null, 14f, "Ctrl+F").width(Length.percent(100))),
            HStack(
                Label("Standalone KeyCombo:", LabelStyle.caption),
                KeyCombo("Ctrl+F"),
                KeyCombo("Ctrl+Shift+F"),
                KeyCombo("Esc")
            ).spacing(8).alignItems(AlignItems.Center),
            formRow("TextArea", TextArea(sh.areaText, "Multi-line content…", 96f).width(Length.percent(100))),
            Separator(false),
            HStack(
                Label("InlineRenameTitle:", LabelStyle.headline),
                InlineRenameTitle(renameState, editingState, (string val) @safe {
                    sh.renameTitle = val;
                    sh.renamingTitle = false;
                    sh.lastAction = "Renamed to " ~ val;
                    if (st.onRequestRebuild !is null) st.onRequestRebuild();
                })
            ).spacing(10).alignItems(AlignItems.Center)
        ),
        Card(
            SectionHeader("Switches, Checkboxes & Radio Groups"),
            HStack(
                VStack(
                    SwitchControl(sh.swA, "Enable smooth scrolling"),
                    SwitchControl(sh.swB, "Compact toolbar density"),
                    boundCheckBox(sh.chkA, "Show layout borders in audit"),
                    boundCheckBox(sh.chkB, "Auto-save drafts"),
                    TriStateCheckBox("Select all items (TriState)", sh.triState, (TriState next) @safe {
                        sh.triState = next;
                        if (st.onRequestRebuild !is null) st.onRequestRebuild();
                    })
                ).spacing(8).flexGrow(1).alignItems(AlignItems.Start),
                Separator(true).height(130),
                VStack(
                    Label("RadioGroup", LabelStyle.headline),
                    RadioGroup(["System Default", "Light Theme", "Dark Theme"], sh.radioIdx)
                ).spacing(6).flexGrow(1).alignItems(AlignItems.Start)
            ).spacing(16).width(Length.percent(100)).alignItems(AlignItems.Start)
        ),
        Card(
            SectionHeader("Sliders & Numeric Stepper"),
            formRow(format("Slider (%.0f)", sh.sliderVal.value), Slider(sh.sliderVal, 0f, 100f, 5f).width(240)),
            formRow("NumericUpDown", NumericUpDown(sh.stepperVal, 0, 20, 1, (int v) @safe {
                sh.stepperVal = v;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            }, " px")),
            formRow("RangeSlider", RangeSlider(sh.rangeVal, 0f, 100f, 5f, (float v) @safe {
                sh.rangeVal = v;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            }, "%", 220f))
        )
    ).spacing(14).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private Widget buildSelects(ref DuiApp app, DemoAppState st) @trusted
{
    auto sh = &st.showcase;
    TagCloudItem[] tags = [
        TagCloudItem("Dlang", 14, sh.pickedTag == 0),
        TagCloudItem("Dew", 9, sh.pickedTag == 1),
        TagCloudItem("DUI", 22, sh.pickedTag == 2),
        TagCloudItem("Protobuf", 7, sh.pickedTag == 3),
        TagCloudItem("gRPC", 5, sh.pickedTag == 4),
        TagCloudItem("ClearType", 4, sh.pickedTag == 5),
        TagCloudItem("Charts", 13, sh.pickedTag == 6),
    ];

    SegmentItem[] modeItems = [
        SegmentItem("List", lucideList(), true),
        SegmentItem("Grid", lucideLayoutGrid(), true),
        SegmentItem("Code", lucideCode(), true),
    ];
    ModeOption[] throggleOpts = [
        ModeOption("Light", lucideSun()),
        ModeOption("Auto", lucideMonitor()),
        ModeOption("Dark", lucideMoon()),
    ];
    AppIconChoice[] iconChoices = [
        AppIconChoice("current", "Primary Mark", "D-lang crimson tile", "v0.6", lucideLayers(), ""),
        AppIconChoice("mono", "Mono Glyph", "Single-color badge", "mono", lucideSparkles(), ""),
    ];

    return VStack(
        PageHeader("Selects & Pickers", "Dropdowns, chips, tag clouds, compound toggles, color wheel, font-size, and brand icon pickers."),
        Card(
            SectionHeader("Segmented Controls, Dropdowns & Mode Toggles"),
            formRow("SegmentedControl", SegmentedControl(["Day", "Week", "Month", "Year"], sh.segIdx)),
            formRow("ComboBox", ComboBox(["Debug", "Release", "Unittest", "Minimal"], sh.comboIdx, sh.comboOpen)),
            formRow("SelectBox", SelectBox(["Windows x64", "Windows arm64", "Linux x64", "macOS arm64"], sh.selectIdx, sh.selectOpen, (size_t idx) @safe {
                sh.selectIdx = idx;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            })),
            formRow("CompoundModeToggle", CompoundModeToggle("demo-compound", modeItems, sh.compoundIdx, (size_t idx) @safe {
                sh.compoundIdx = idx;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            })),
            formRow("ModeToggleSlider", ModeToggleSlider("demo-slider-toggle", "Edit", lucideWrench(), "Preview", lucideMonitor(), sh.modeSliderOn, (bool r) @safe {
                sh.modeSliderOn = r;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            })),
            formRow("ModeThroggle", ModeThroggle("demo-throggle", throggleOpts, sh.modeIdx, (size_t idx) @safe {
                sh.modeIdx = idx;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            }, &app.anims))
        ),
        Card(
            SectionHeader("Chips & TagCloud"),
            HStack(
                Chip("Selectable A", sh.chipSelectedA, () @safe { sh.chipSelectedA = !sh.chipSelectedA; if (st.onRequestRebuild !is null) st.onRequestRebuild(); }),
                Chip("Selectable B", sh.chipSelectedB, () @safe { sh.chipSelectedB = !sh.chipSelectedB; if (st.onRequestRebuild !is null) st.onRequestRebuild(); }),
                Chip("Removable", true, null, () @safe { sh.lastAction = "Chip remove clicked"; })
            ).spacing(8).flexWrap(FlexWrap.Wrap),
            TagCloud(tags, (size_t idx) @safe {
                sh.pickedTag = idx;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            })
        ),
        Card(
            SectionHeader("Color Picker, Font Size & Accent Color Selector"),
            HStack(
                ColorSwatchSquare(ColorRgba.rgb(0xB0, 0x39, 0x31), 22, true),
                ColorSwatchSquare(ColorRgba.rgb(0x25, 0x63, 0xEB), 22, false),
                ColorSwatchSquare(ColorRgba.rgb(0x16, 0xA3, 0x4A), 22, false),
                ColorSwatchSquare(ColorRgba.rgb(0xEA, 0x58, 0x0C), 22, false),
                ColorSwatchSquare(ColorRgba.rgb(0x7C, 0x3A, 0xED), 22, false),
                ColorPickerTrigger(sh.pickedColor, st.isDark, () @safe { sh.lastAction = "ColorPickerTrigger clicked"; }, "Picked Color"),
                FontSizeControl(sh.previewFontSize, (int sz) @safe {
                    sh.previewFontSize = sz;
                    if (st.onRequestRebuild !is null) st.onRequestRebuild();
                }, () @safe { sh.lastAction = "Font size dropdown toggled"; })
            ).spacing(10).flexWrap(FlexWrap.Wrap).alignItems(AlignItems.Center),
            Separator(false),
            AccentColorSelector(sh.accentEnabled, sh.pickedColor, sh.colorWheelState, (bool en, ColorRgba col) @safe {
                sh.accentEnabled = en;
                sh.pickedColor = col;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            })
        ),
        Card(
            SectionHeader("IconBrandPicker"),
            IconBrandPicker(iconChoices, sh.activeIconChoice, (string id) @safe {
                sh.activeIconChoice = id;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            })
        )
    ).spacing(14).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private Widget buildDisplay(DemoAppState st) @trusted
{
    MeterBarOptions segRound;
    segRound.style = MeterStyle.segmentedRounded;
    segRound.segmentSeverityHue = true;
    segRound.height = 14f;

    MeterBarOptions segSq;
    segSq.style = MeterStyle.segmentedSquared;
    segSq.tone = MeterTone.success;
    segSq.height = 14f;

    MeterBarOptions contSq;
    contSq.style = MeterStyle.continuousSquared;
    contSq.tone = MeterTone.warning;
    contSq.height = 12f;

    CapacitySegment[] capSegs = [
        CapacitySegment("UI Nodes", 0.34),
        CapacitySegment("Charts", 0.22),
        CapacitySegment("Fonts", 0.14),
        CapacitySegment("Free", 0.30),
    ];

    MessageCardAction[] msgActs = [
        MessageCardAction("Retry", () @safe { st.showcase.lastAction = "MessageCard Retry"; }),
    ];

    return VStack(
        PageHeader("Display & Status", "Typography ramp, Lucide vector icons, badges, status visuals, alerts, meters, and placeholders."),
        Card(
            SectionHeader("Typography Scale (LabelStyle)"),
            Label("Large Title — DUI Stock Scale", LabelStyle.largeTitle),
            Label("Title 1 — Section Landmark", LabelStyle.title1),
            Label("Title 2 — Panel Heading", LabelStyle.title2),
            Label("Title 3 — Card Subheading", LabelStyle.title3),
            Label("Headline — Strong inline emphasis", LabelStyle.headline),
            Label("Body — Standard readable interface copy across light and dark modes.", LabelStyle.body),
            Label("Secondary — Supporting metadata and descriptions.", LabelStyle.secondary),
            Label("Tertiary — Subtle footer hints and timestamps.", LabelStyle.tertiary),
            Label("Caption — Compact annotations and key labels.", LabelStyle.caption)
        ),
        Card(
            SectionHeader("Badges, CircularCheck & Status Semantics"),
            HStack(
                Badge("Accent", BadgeVariant.accent),
                Badge("Secondary", BadgeVariant.secondary),
                Badge("Outline", BadgeVariant.outline),
                Badge("Destructive", BadgeVariant.destructive),
                CircularCheck("Cap height", true, CircularCheckAlign.capHeight),
                CircularCheck("x-height", true, CircularCheckAlign.xHeight)
            ).spacing(10).flexWrap(FlexWrap.Wrap).alignItems(AlignItems.Center),
            HStack(
                StatusTag("Neutral", UiStatus.neutral),
                StatusTag("Active", UiStatus.active),
                StatusTag("Running", UiStatus.running),
                StatusTag("Ready", UiStatus.ready),
                StatusTag("OK", UiStatus.success),
                StatusTag("Info", UiStatus.info),
                StatusTag("Warning", UiStatus.warning),
                StatusTag("Error", UiStatus.error),
                StatusTag("Stopped", UiStatus.stopped),
                StatusTag("Pending", UiStatus.pending)
            ).spacing(6).flexWrap(FlexWrap.Wrap),
            LedStatusStrip(
                LedStatusItem(UiStatus.running, "IPC Pipe"),
                LedStatusItem(UiStatus.ready, "Renderer"),
                LedStatusItem(UiStatus.warning, "Cache Warm"),
                LedStatusItem(UiStatus.error, "Offline Node")
            )
        ),
        Card(
            SectionHeader("Alerts & MessageCard"),
            Alert("Information", "Stock DUI alerts tint backgrounds cleanly and draw a crisp left accent bar.", AlertVariant.info),
            Alert("Success", "All taxonomy DAG checks and widget unit tests passed.", AlertVariant.success),
            Alert("Warning", "Unsaved new builder designs prompt after 6 edits unless --no-save-prompt is set.", AlertVariant.warning),
            Alert("Destructive", "Deleting a container node removes all nested descendants.", AlertVariant.destructive),
            MessageCard(UiStatus.warning, "Heads up", "Check layout audit issues before releasing.", msgActs),
            StepFlowArrow(StepArrowAlign.centered, 26f)
        ),
        Card(
            SectionHeader("Meters, Progress & Capacity"),
            Label("Segmented Rounded (severity hue)", LabelStyle.caption),
            MeterBar(0.76f, segRound),
            Label("Segmented Squared (success)", LabelStyle.caption),
            MeterBar(0.58f, segSq),
            Label("Continuous Squared (warning)", LabelStyle.caption),
            MeterBar(0.42f, contSq),
            Label("ProgressBar + IndeterminateBar", LabelStyle.caption),
            ProgressBar(0.64f, 8),
            IndeterminateBar(4),
            Label("CapacityBar", LabelStyle.caption),
            CapacityBar(capSegs, 14f)
        ),
        Card(
            SectionHeader("Placeholders & Lucide Vector Icons"),
            HStack(PlaceholderBar(180, 14), PlaceholderBar(120, 14), PlaceholderPill(80, 22)).spacing(10).alignItems(AlignItems.Center),
            PlaceholderCard("Background check", "Scanning workspace…", 2),
            HStack(
                VectorIcon(lucideHouse(), 18), VectorIcon(lucideSun(), 18), VectorIcon(lucideMoon(), 18),
                VectorIcon(lucideSettings(), 18), VectorIcon(lucideSearch(), 18), VectorIcon(lucideFolder(), 18),
                VectorIcon(lucideSave(), 18), VectorIcon(lucideCopy(), 18), VectorIcon(lucideTrash(), 18),
                VectorIcon(lucideTerminal(), 18), VectorIcon(lucideCode(), 18), VectorIcon(lucideSparkles(), 18),
                VectorIcon(lucideLayers(), 18), VectorIcon(lucidePalette(), 18), VectorIcon(lucideBug(), 18),
                VectorIcon(lucideShield(), 18), VectorIcon(lucideGlobe(), 18), VectorIcon(lucideCpu(), 18),
                VectorIcon(lucideActivity(), 18), VectorIcon(lucideGauge(), 18)
            ).spacing(10).flexWrap(FlexWrap.Wrap).alignItems(AlignItems.Center)
        ),
        buildContextualLoaderDemoCard(st)
    ).spacing(14).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private Widget buildContextualLoaderDemoCard(DemoAppState st) @trusted
{
    auto sh = &st.showcase;
    static immutable string[4] demoStepLabels = [
        "Connecting to security service",
        "Reading protection history log",
        "Grouping recent events",
        "Building timeline view",
    ];
    static immutable uint[4] demoStepMs = [380, 2940, 1850, 920];

    LoadStep[] steps;
    uint elapsed = 0;
    foreach (i, lbl; demoStepLabels)
    {
        LoadStep s;
        s.id = lbl;
        s.label = lbl;
        if (i < sh.loadDemoStepIdx)
        {
            s.state = LoadStepState.done;
            s.elapsedMs = demoStepMs[i];
            elapsed += demoStepMs[i];
        }
        else if (i == sh.loadDemoStepIdx)
        {
            s.state = LoadStepState.active;
            elapsed += demoStepMs[i] / 2;
        }
        else
        {
            s.state = LoadStepState.pending;
        }
        steps ~= s;
    }

    const bool autoWarn = (sh.loadDemoModeIdx == 0);
    const bool microSlot = (sh.loadDemoModeIdx == 2);

    LoadGuardDecision dec;
    dec.showLoader = true;
    dec.predictedSlow = autoWarn;
    dec.showAutoWarning = autoWarn;
    dec.historicalP95Ms = 7100;
    dec.sampleCount = 4;
    if (autoWarn)
    {
        dec.warningHeading = "Performance notice — automatic loading screen";
        dec.warningBody = "This view has taken ~7.1s across recent runs, so DUI added this loading screen automatically so the window does not look frozen. Report this slow load to the developer so they can fix it.";
        dec.repoUrl = "https://github.com/dlang-supplemental/dui";
        dec.reportUrl = "https://github.com/dlang-supplemental/dui/issues";
    }

    ContextualLoadingOptions opts;
    opts.scope_ = microSlot ? LoadingScope.componentSlot : LoadingScope.dataZone;
    opts.maxCardWidth = 480f;
    opts.onOpenReportUrl = (string url) @safe {
        sh.lastAction = "Report URL: " ~ url;
        if (st.onOpenExternal !is null)
            st.onOpenExternal(url);
        if (st.onRequestRebuild !is null)
            st.onRequestRebuild();
    };

    SegmentItem[] modeItems = [
        SegmentItem("Auto-Warning"),
        SegmentItem("Explicit Dev"),
        SegmentItem("Microservice Slot"),
    ];
    auto modeSwitch = SegmentedButtonGroup("load-demo-mode", modeItems, sh.loadDemoModeIdx,
        (size_t idx) @safe {
            sh.loadDemoModeIdx = idx;
            if (st.onRequestRebuild !is null) st.onRequestRebuild();
        });

    auto loaderView = ContextualLoadingScreen(
        microSlot ? "Threat Feed" : "Protection History",
        steps, elapsed, dec, opts
    );

    return Card(
        SectionHeader("Contextual Loading Screens (Slow Data Zones)"),
        Label("Preview concise CLI-like loading steps scoped to a data zone or microservice slot, plus DUI's automatic warning & VCS report link when repeated slow loads go unaddressed.", LabelStyle.secondary).wrap(true).width(Length.percent(100)),
        HStack(
            modeSwitch,
            Spacer(),
            StyledButton("Advance Step", ButtonVariant.bordered, () @safe {
                sh.loadDemoStepIdx = (sh.loadDemoStepIdx + 1) % demoStepLabels.length;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            }).anchorId("display.loader_advance")
        ).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center).flexWrap(FlexWrap.Wrap),
        loaderView
    );
}

private Widget buildCollectionsAndCharts(DemoAppState st) @trusted
{
    auto sh = &st.showcase;
    const(char)[][] listItems = ["Button", "TextField", "Slider", "DataTable", "TreeView"];
    const(char)[][] cols = ["Widget", "Package", "Role"];
    const(char)[][][] rows = [
        ["StyledButton", "dui.controls", "Interactive"],
        ["MetricStatCard", "dui.display", "Projection"],
        ["ThreePane", "dui.layout", "Spatial"],
        ["TreeNavigator", "dui.navigation", "Routing"],
        ["Dialog", "dui.overlays", "Detached Z"],
    ];

    TreeNode[] treeRoots = [
        TreeNode("controls", "dui.controls", lucideSquareCheck(), "7", [
            TreeNode("btn", "button.d", lucideCode(), ""),
            TreeNode("sel", "select.d", lucideCode(), ""),
        ]),
        TreeNode("display", "dui.display", lucideChartLine(), "9", [
            TreeNode("chr", "chart.d", lucideCode(), ""),
            TreeNode("wav", "waveform.d", lucideCode(), ""),
        ]),
        TreeNode("layout", "dui.layout", lucideLayoutGrid(), "6", []),
    ];

    XYPoint[] lineA, lineB;
    double[] histSamples;
    SplBarSample[] waveSamples;
    foreach (i; 0 .. 48)
    {
        const t = i * 0.15;
        lineA ~= XYPoint(t, 6.0 + 1.8 * sin(t) + (i == 22 ? 4.2 : 0));
        lineB ~= XYPoint(t, 7.5 + 1.4 * cos(t * 0.8));
        histSamples ~= 6.5 + 2.1 * sin(i * 1.4) * cos(i * 0.25);
        waveSamples ~= SplBarSample(0.25f + 0.65f * cast(float) (0.5 + 0.5 * sin(i * 0.55)),
                                    0.15f + 0.35f * cast(float) (0.5 + 0.5 * cos(i * 0.4)));
    }

    ChartConfig lineCfg;
    lineCfg.title = "Frame Time (ms)";
    lineCfg.heightPx = 170;
    lineCfg.fillWidth = false;

    ChartConfig barCfg;
    barCfg.title = "Widgets by Package";
    barCfg.xAxis.categories = ["ctrl", "disp", "lay", "nav", "ovl"];
    barCfg.heightPx = 170;
    barCfg.fillWidth = false;

    ChartConfig areaCfg;
    areaCfg.title = "Stacked Area";
    areaCfg.heightPx = 160;
    areaCfg.fillWidth = false;

    ChartConfig histCfg;
    histCfg.title = "Histogram";
    histCfg.heightPx = 160;
    histCfg.fillWidth = false;

    DonutConfig dnCfg;
    dnCfg.title = "Coverage Share";
    dnCfg.centerValue = "100%";
    dnCfg.centerCaption = "stock";
    dnCfg.heightPx = 175;
    dnCfg.fillWidth = false;

    HeatmapConfig hmCfg;
    hmCfg.title = "Latency Heatmap";
    hmCfg.rowLabels = ["us-e", "us-w", "eu-c"];
    hmCfg.colLabels = ["00h", "06h", "12h", "18h"];
    hmCfg.heightPx = 175;
    hmCfg.fillWidth = false;

    ChartConfig bpCfg;
    bpCfg.title = "BoxPlot";
    bpCfg.heightPx = 170;
    bpCfg.fillWidth = false;

    return VStack(
        PageHeader("Collections & Charts", "Lists, ListBox styles, DataTable, TreeView, charts, heatmap, box plot, and audio waveform."),
        Card(
            SectionHeader("ListView"),
            ListView(listItems, sh.listIdx, 28)
        ),
        Card(
            SectionHeader("ListBox (BlendedRuntime)"),
            ListBox(listItems, sh.listIdx, ListBoxStyle.themeBlendedRuntime, 28)
        ),
        Card(
            SectionHeader("TreeView"),
            TreeView(treeRoots, sh.selectedTreeId,
                (string id) @safe => containsString(sh.expandedTreeIds, id),
                (string id) @safe { toggleString(sh.expandedTreeIds, id); if (st.onRequestRebuild !is null) st.onRequestRebuild(); },
                (string id) @safe { sh.selectedTreeId = id; if (st.onRequestRebuild !is null) st.onRequestRebuild(); })
        ),
        Card(
            SectionHeader("DataTable"),
            DataTable(cols, rows, sh.tableRow)
        ),
        HStack(
            LineChart([lineSeries("Baseline", lineA), lineSeries("Candidate", lineB)], lineCfg).flexGrow(1).minWidth(0),
            BarChart([barSeries("Count", [XYPoint(0, 7), XYPoint(1, 9), XYPoint(2, 6), XYPoint(3, 5), XYPoint(4, 4)])], barCfg).flexGrow(1).minWidth(0)
        ).spacing(12).width(Length.percent(100)),
        HStack(
            StackedAreaChart([areaSeries("Heap", lineA[0 .. 24]), areaSeries("Cache", lineB[0 .. 24])], areaCfg).flexGrow(1).minWidth(0),
            HistogramChart(histSamples, 12, histCfg).flexGrow(1).minWidth(0)
        ).spacing(12).width(Length.percent(100)),
        HStack(
            DonutChart([PieSlice("Controls", 28), PieSlice("Display", 34), PieSlice("Layout", 20), PieSlice("Nav", 18)], dnCfg).flexGrow(1).minWidth(0),
            Heatmap([4.2, 6.1, 9.4, 5.1, 5.5, 8.2, 12.1, 6.8, 3.8, 4.9, 7.3, 4.0], 4, hmCfg).flexGrow(1).minWidth(0)
        ).spacing(12).width(Length.percent(100)),
        BoxPlot([BoxGroup("Idle", [2.1, 2.4, 2.6, 2.9, 3.5]), BoxGroup("Drag", [5.2, 6.1, 6.8, 7.9, 11.4])], bpCfg),
        Card(
            SectionHeader("Sparkline"),
            Sparkline(histSamples[0 .. 32], 42, true),
            SectionHeader("WaveformView"),
            WaveformView(waveSamples)
        )
    ).spacing(14).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private Widget buildLayout(DemoAppState st) @trusted
{
    auto sh = &st.showcase;
    AccordionSection[] acc = [
        AccordionSection("First Section", Label("Animated reveal body inside stock Accordion.", LabelStyle.secondary).wrap(true)),
        AccordionSection("Second Section", Label("Click headers to switch open section smoothly.", LabelStyle.secondary).wrap(true)),
    ];

    EdgeAccentStyle demoAccent;
    demoAccent.edge = sh.accentEdgeDemo;
    demoAccent.edgeInset = sh.accentEdgeTouching ? 0f : 6f;
    demoAccent.thickness = 4f;
    demoAccent.contentGap = 12f;

    return VStack(
        PageHeader("Layout & Containers", "Cards, EdgeAccentCard, GroupBox, SplitPane, Expander, Accordion, Toolbar, and StatusBar."),
        Card(
            CardHeader("EdgeAccentCard", "Configurable accent stripe on any edge — flush (clipped to rounded corners) or detached, with baked-in inner spacing."),
            HStack(
                StyledButton("Left", sh.accentEdgeDemo == AccentEdge.left ? ButtonVariant.accent : ButtonVariant.bordered, () @safe {
                    sh.accentEdgeDemo = AccentEdge.left; if (st.onRequestRebuild !is null) st.onRequestRebuild();
                }),
                StyledButton("Right", sh.accentEdgeDemo == AccentEdge.right ? ButtonVariant.accent : ButtonVariant.bordered, () @safe {
                    sh.accentEdgeDemo = AccentEdge.right; if (st.onRequestRebuild !is null) st.onRequestRebuild();
                }),
                StyledButton("Top", sh.accentEdgeDemo == AccentEdge.top ? ButtonVariant.accent : ButtonVariant.bordered, () @safe {
                    sh.accentEdgeDemo = AccentEdge.top; if (st.onRequestRebuild !is null) st.onRequestRebuild();
                }),
                StyledButton("Bottom", sh.accentEdgeDemo == AccentEdge.bottom ? ButtonVariant.accent : ButtonVariant.bordered, () @safe {
                    sh.accentEdgeDemo = AccentEdge.bottom; if (st.onRequestRebuild !is null) st.onRequestRebuild();
                }),
                Spacer(),
                StyledButton(sh.accentEdgeTouching ? "Mode: Touching (0px)" : "Mode: Detached (6px)", ButtonVariant.secondary, () @safe {
                    sh.accentEdgeTouching = !sh.accentEdgeTouching; if (st.onRequestRebuild !is null) st.onRequestRebuild();
                })
            ).spacing(6).flexWrap(FlexWrap.Wrap).width(Length.percent(100)),
            EdgeAccentCard(demoAccent, SurfaceRole.listRowSelected, true, 10f, 12f, 6f,
                Label("Edge-accented card content", LabelStyle.headline),
                Label("Inner clearance adjusts automatically for the chosen edge, bar thickness, and inset offset.", LabelStyle.secondary).wrap(true).width(Length.percent(100))
            )
        ),
        Card(
            CardHeader("Card + CardHeader", "Standard stock Card container with padding(14) and spacing(10)."),
            GroupBox("GroupBox",
                SettingRow("SettingRow Title", "Pairs label + description alongside a control.", SwitchControl(sh.swA, ""))
            )
        ),
        Card(
            SectionHeader("Draggable SplitPane"),
            Container(
                SplitPane("demo-split",
                    hintSurface(VStack(Label("Left Pane", LabelStyle.headline), Label("Drag divider →", LabelStyle.caption)).padding(10), SurfaceRole.muted),
                    hintSurface(VStack(Label("Right Pane", LabelStyle.headline), Label("Expands fluidly with flexGrow(1).", LabelStyle.secondary)).padding(10), SurfaceRole.card),
                    sh.splitSize, false, 120f, 360f)
            ).height(110).width(Length.percent(100))
        ),
        Card(
            SectionHeader("Expander & Accordion"),
            Expander("Expandable details", sh.expOpenA, Label("Smooth reveal animation built into `dui.layout.disclosure`.", LabelStyle.secondary).wrap(true), "Open by default"),
            Expander("Collapsed initially", sh.expOpenB, Label("Hidden until toggled open.", LabelStyle.secondary).wrap(true), "Click to reveal"),
            Accordion(acc, sh.accIdx)
        ),
        Card(
            SectionHeader("Toolbar & StatusBar Preview"),
            Toolbar(
                Label("Toolbar (44px standard)", LabelStyle.headline),
                Spacer(),
                Badge("Stock", BadgeVariant.outline)
            ),
            StatusBar(Label("Ready · 0 issues", LabelStyle.tertiary), Label("v" ~ duiVersion, LabelStyle.tertiary))
        )
    ).spacing(14).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private LaunchSplashConfig buildShowcaseSplashConfig(DemoAppState st) @safe nothrow
{
    auto sh = &st.showcase;
    LaunchSplashConfig cfg;
    if (sh.splashCustomMode)
    {
        cfg.appName = "DUI Demo";
        cfg.versionText = "v" ~ duiVersion;
        cfg.editionTag = "Pure Stock Showcase";
        cfg.statusText = sh.splashDeterminate ? "Loading components…" : "Initializing workspace…";
        cfg.customArtwork = toDelegate(&drawDuiDemoSplashArtwork);
        cfg.accent = ColorRgba.rgb(0xD2, 0x4B, 0x42);
    }
    else
    {
        cfg.appName = "DUI App";
        cfg.versionText = "v" ~ duiVersion;
        cfg.editionTag = "Generic Stock Splash";
        cfg.statusText = "Starting…";
        cfg.accent = ColorRgba.rgb(0x3B, 0x82, 0xF6);
    }
    cfg.shape = cast(SplashShape) (sh.splashShapeIdx % 4);
    cfg.finish = cast(SplashFinish) (sh.splashFinishIdx % 4);
    cfg.progress = sh.splashDeterminate ? 0.68f : -1.0f;
    cfg.animated = sh.splashAnimated;
    cfg.width = 360;
    cfg.height = 360;
    return cfg;
}

/// Help topic that can highlight a control after search.
struct DemoHelpTopic
{
    string title;
    string keywords;
    string anchorId;
    string message;
    DemoSection section;
    bool desktop;
    bool tour;
    bool history;
}

DemoHelpTopic[] demoHelpTopics() @safe
{
    return [
        DemoHelpTopic("Collapse the sidebar", "sidebar collapse panel", "top.sidebar_toggle",
            "This control hides or shows the left sidebar.", DemoSection.overview, false, false, false),
        DemoHelpTopic("Switch light or dark theme", "theme dark light appearance", "top.theme_toggle",
            "Use this button to switch the window between light and dark.", DemoSection.overview, false, false, false),
        DemoHelpTopic("Open DUI Designer", "designer craft", "demo.open_designer",
            "Open the standalone designer from the sidebar footer.", DemoSection.overview, false, false, false),
        DemoHelpTopic("Open Settings", "settings preferences", "demo.settings",
            "Settings live at the bottom of the sidebar.", DemoSection.overview, false, false, false),
        DemoHelpTopic("Search help", "help search", "top.help_search",
            "Type here to find a control and highlight it.", DemoSection.overview, false, false, false),
        DemoHelpTopic("Take a tour", "onboarding tour spotlight", "top.tour",
            "Start the guided tour of the main window.", DemoSection.overview, false, true, false),
        DemoHelpTopic("Desktop spotlight", "desktop overlay dim display", "demo.desktop_spotlight",
            "Dim the whole display around a control. Clicks still reach other apps.", DemoSection.navOverlays, true, false, false),
        DemoHelpTopic("History back and forward", "history browser back forward", "demo.history_window",
            "Open a separate window that uses visit history.", DemoSection.navOverlays, false, false, true),
    ];
}

void startDemoTour(ref DuiApp app, DemoAppState st, bool desktop) @safe
{
    if (st.currentSection() == DemoSection.settings)
        st.goSection(DemoSection.overview);
    SpotlightStep[] steps = [
        SpotlightStep("top.sidebar_toggle", "Sidebar", "Collapse or expand the left panel from this top-row control."),
        SpotlightStep("top.help_search", "Help search", "Search for a control. The match is circled and the rest of the window dims."),
        SpotlightStep("top.theme_toggle", "Theme", "Switch the window between light and dark."),
        SpotlightStep("demo.open_designer", "Designer", "Open DUI Designer from the sidebar footer."),
        SpotlightStep("demo.settings", "Settings", "Open Settings from the sidebar footer."),
    ];
    app.spotlight.start(steps, desktop ? SpotlightScope.desktop : SpotlightScope.inWindow);
    if (st.onRequestRebuild !is null)
        st.onRequestRebuild();
}

void startDemoHelpTopic(ref DuiApp app, DemoAppState st, DemoHelpTopic topic) @safe
{
    if (topic.tour)
    {
        startDemoTour(app, st, false);
        return;
    }
    if (topic.history)
    {
        if (st.onOpenHistoryDemo !is null)
            st.onOpenHistoryDemo();
        return;
    }
    if (topic.desktop)
    {
        startDemoTour(app, st, true);
        return;
    }
    if (topic.section == DemoSection.settings)
        st.deepLinkToSetting("rendering", "settings.rendering");
    else if (st.currentSection() != topic.section)
        st.goSection(topic.section);
    if (topic.section != DemoSection.settings && st.currentSection() == DemoSection.settings)
        st.goSection(topic.section);
    app.spotlight.startOne(topic.anchorId, topic.title, topic.message,
        topic.desktop ? SpotlightScope.desktop : SpotlightScope.inWindow);
    if (st.onRequestRebuild !is null)
        st.onRequestRebuild();
}

private Widget buildNavAndOverlays(ref DuiApp app, DemoAppState st) @trusted
{
    auto sh = &st.showcase;
    const splashCfg = buildShowcaseSplashConfig(st);
    const float shotTime = sh.splashAnimated ? -1.0f : 0.36f;

    Widget[] shapeChips;
    foreach (i; 0 .. splashShapeLabels.length)
    {
        const idx = i;
        shapeChips ~= StyledButton(splashShapeLabels[i],
            sh.splashShapeIdx == i ? ButtonVariant.accent : ButtonVariant.bordered,
            () @safe {
                sh.splashShapeIdx = idx;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            });
    }
    Widget[] finishChips;
    foreach (i; 0 .. splashFinishLabels.length)
    {
        const idx = i;
        finishChips ~= StyledButton(splashFinishLabels[i],
            sh.splashFinishIdx == i ? ButtonVariant.accent : ButtonVariant.bordered,
            () @safe {
                sh.splashFinishIdx = idx;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            });
    }

    auto splashCard = Card(
        CardHeader("Artistic Launch Splash Overlay",
            "Transparent Riot-style launch window with tesselatable puzzle geometry, metallic sheen, and custom artwork."),
        HStack(
            LaunchSplashPreview(splashCfg, 286f, 286f, sh.splashCheckerboard, shotTime),
            VStack(
                Label("Preset", LabelStyle.headline),
                HStack(
                    StyledButton("DUI Demo Custom",
                        sh.splashCustomMode ? ButtonVariant.accent : ButtonVariant.bordered,
                        () @safe {
                            sh.splashCustomMode = true;
                            if (st.onRequestRebuild !is null) st.onRequestRebuild();
                        }),
                    StyledButton("Generic Stock DUI",
                        !sh.splashCustomMode ? ButtonVariant.accent : ButtonVariant.bordered,
                        () @safe {
                            sh.splashCustomMode = false;
                            if (st.onRequestRebuild !is null) st.onRequestRebuild();
                        })
                ).spacing(6).flexWrap(FlexWrap.Wrap),
                Label("Silhouette Shape", LabelStyle.headline).marginTop(4),
                HStack(shapeChips).spacing(6).flexWrap(FlexWrap.Wrap),
                Label("Metallic Finish", LabelStyle.headline).marginTop(4),
                HStack(finishChips).spacing(6).flexWrap(FlexWrap.Wrap),
                HStack(
                    CheckBox("Checkerboard", sh.splashCheckerboard).cursor(CursorShape.Pointer).onClick(() @safe {
                        sh.splashCheckerboard = !sh.splashCheckerboard;
                        if (st.onRequestRebuild !is null) st.onRequestRebuild();
                    }),
                    CheckBox("Animated Sheen", sh.splashAnimated).cursor(CursorShape.Pointer).onClick(() @safe {
                        sh.splashAnimated = !sh.splashAnimated;
                        if (st.onRequestRebuild !is null) st.onRequestRebuild();
                    }),
                    CheckBox("Determinate Bar", sh.splashDeterminate).cursor(CursorShape.Pointer).onClick(() @safe {
                        sh.splashDeterminate = !sh.splashDeterminate;
                        if (st.onRequestRebuild !is null) st.onRequestRebuild();
                    })
                ).spacing(12).flexWrap(FlexWrap.Wrap),
                HStack(
                    IconLabelButton(lucideSparkles(), "Launch Real Transparent Window", () @safe {
                        if (st.onLaunchSplashDemo !is null)
                            st.onLaunchSplashDemo(buildShowcaseSplashConfig(st));
                        else
                            sh.lastAction = "Launch splash window requires windowed host.";
                    }, ButtonVariant.accent).anchorId("demo.launch_splash")
                ).spacing(8).marginTop(6)
            ).spacing(6).flexGrow(1).minWidth(260f).alignItems(AlignItems.Start)
        ).spacing(18).flexWrap(FlexWrap.Wrap).width(Length.percent(100)).alignItems(AlignItems.Start)
    );

    MenuItemSpec[] popupItems = [
        MenuItemSpec("Open in Explorer", () @safe { sh.lastAction = "Popup: Open"; }),
        MenuItemSpec("Duplicate", () @safe { sh.lastAction = "Popup: Duplicate"; }),
        MenuItemSpec("", null, false, false, true),
        MenuItemSpec("Delete", () @safe { sh.lastAction = "Popup: Delete"; }, true),
    ];

    return VStack(
        PageHeader("Navigation & Overlays", "Launch splash overlays, tabs, breadcrumbs, modal Dialog, PopupMenu, Tooltip, and coupled companion chrome."),
        splashCard,
        Card(
            SectionHeader("TabView"),
            TabView(["Overview", "Details", "History"], sh.tabIdx,
                Label("Tab 1 content rendered via TabView + PageStack.", LabelStyle.secondary),
                Label("Tab 2 content — zero custom overrides.", LabelStyle.secondary),
                Label("Tab 3 content — stock DUI surfaces.", LabelStyle.secondary)
            )
        ),
        Card(
            SectionHeader("Breadcrumb"),
            Breadcrumb(["Home", "dlang-supplemental", "dui", "demo"], (size_t idx) @safe {
                sh.lastAction = "Breadcrumb idx " ~ to!string(idx);
            })
        ),
        Card(
            SectionHeader("Spotlight tour and history window"),
            Label("A tour dims the window, circles one control, and walks through Prev and Next. Desktop spotlight dims the monitor that holds the focused control and lets clicks reach other apps. History back and forward open in their own window.",
                LabelStyle.secondary).wrap(true).width(Length.percent(100)),
            HStack(
                StyledButton("Take a tour", ButtonVariant.accent, () @safe {
                    startDemoTour(app, st, false);
                }).anchorId("demo.take_tour"),
                StyledButton("Desktop spotlight", ButtonVariant.bordered, () @safe {
                    startDemoTour(app, st, true);
                }).anchorId("demo.desktop_spotlight"),
                StyledButton("Open history window", ButtonVariant.bordered, () @safe {
                    if (st.onOpenHistoryDemo !is null)
                        st.onOpenHistoryDemo();
                    else
                        sh.lastAction = "History window requires the windowed host.";
                }).anchorId("demo.history_window")
            ).spacing(10).flexWrap(FlexWrap.Wrap)
        ),
        Card(
            SectionHeader("Dialog, PopupMenu & Hover Tooltip"),
            HStack(
                Tooltip(StyledButton("Open Dialog", ButtonVariant.accent, () @safe { sh.dialogOpen = true; }), "Opens modal DUI Dialog overlay"),
                StyledButton("Toggle PopupMenu", ButtonVariant.bordered, () @safe { sh.popupOpen = !sh.popupOpen.value; }),
                StyledButton("Test BusyOverlay (800ms)", ButtonVariant.secondary, () @safe {
                    if (st.onTestBusyOverlay !is null) st.onTestBusyOverlay();
                })
            ).spacing(10).flexWrap(FlexWrap.Wrap),
            sh.popupOpen.value ? PopupMenu(sh.popupOpen, popupItems) : Container().height(0)
        ),
        Card(
            SectionHeader("Coupled Companion & Pipe Bridge"),
            VStack(
                Container(
                    CoupledCompanionChrome("Companion Panel",
                        VStack(Label("Attached utility window chrome.", LabelStyle.secondary).wrap(true).width(Length.percent(100))).padding(10).width(Length.percent(100)),
                        "IPC")
                ).height(96).width(Length.percent(100)),
                HStack(
                    PipeBridgeVisual(20f, 36f, true),
                    DetachToggleButton(sh.companionDetached ? PanelAttachment.detached : PanelAttachment.docked, () @safe {
                        sh.companionDetached = !sh.companionDetached;
                        if (st.onRequestRebuild !is null) st.onRequestRebuild();
                    })
                ).spacing(10).alignItems(AlignItems.Center)
            ).spacing(10).width(Length.percent(100)).alignItems(AlignItems.Stretch)
        ),
        Dialog(sh.dialogOpen, "Stock DUI Dialog",
            Label("Rendered via `dui.overlays.Dialog` over `SurfaceRole.dialogBackdrop`.", LabelStyle.body).wrap(true),
            StyledButton("Close", ButtonVariant.bordered, () @safe { sh.dialogOpen = false; })
        )
    ).spacing(14).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

WhatsNewActions demoWhatsNewActions(DemoAppState st) @trusted
{
    WhatsNewActions acts;
    acts.onOpenUrl = (string url) @safe {
        if (st.onOpenExternal !is null)
            st.onOpenExternal(url);
    };
    acts.onOpenSetting = (string target) @safe {
        st.whatsNewOpen = false;
        const cat = target == "settings.rendering" ? "rendering"
            : target == "whats-new" || target == "settings.whats-new" ? "whats-new"
            : "updates";
        st.deepLinkToSetting(cat, target);
    };
    acts.onOpenInSettings = () @safe {
        st.whatsNewOpen = false;
        st.deepLinkToSetting("whats-new", "settings.whats-new");
    };
    return acts;
}

/// Open the decoupled edgeless What's new window (launch and Settings revisit).
void presentDemoWhatsNewWindow(DemoAppState st, void* parentHwnd = null) @trusted
{
    st.whatsNewOpen = false;
    showWhatsNewWindow(parentHwnd, "DUI Demo", duiVersion, demoChangelogReleases,
        demoWhatsNewActions(st), st.isDark);
}

/// Build the revisitable "What's new" surface (`in-app-changelog` baseline).
Widget buildWhatsNewCards(DemoAppState st) @trusted
{
    return WhatsNewCards("DUI Demo", demoChangelogReleases, demoWhatsNewActions(st));
}

private Widget buildGlassAndMotion(ref DuiApp app, DemoAppState st) @trusted
{
    auto backdropCard = BackdropSettingsCard(st.backdrop, (BackdropSettings next) @safe {
        st.backdrop = next;
        st.persistConfig();
        if (st.onBackdropSync !is null) st.onBackdropSync();
        if (st.onRequestRebuild !is null) st.onRequestRebuild();
    }, (BackdropMaterial mat) @safe {
        if (st.onOpenBackdropExample !is null) st.onOpenBackdropExample(mat);
    }, 720f);

    // Sub-surface frosted glass pill over a vivid gradient band (keeps child text/icons razor sharp).
    auto glassBand = hintCustomPaint(
        VStack(
            GlassSurface([
                HStack(
                    VectorIcon(lucideSparkles(), 18),
                    Label("Floating Frosted Glass Pill", LabelStyle.headline).margin(0),
                    Spacer(),
                    Badge(st.backdrop.inAppGlass ? "Blur Active" : "Card Fallback",
                        st.backdrop.inAppGlass ? BadgeVariant.secondary : BadgeVariant.outline)
                ).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center),
                Label("Only the backdrop pixels beneath this pill are blurred via DrawOp.GlassRegion; text and icons render after the pass so they stay crisp.",
                    LabelStyle.secondary).wrap(true).width(Length.percent(100)),
            ], st.backdrop.inAppGlass, 12f, 0.85f, 0.44f)
        ).padding(22).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe
        {
            const bool dark = tokens.colors.windowBackground.r < 128;
            list.fillGradientRoundedRect(x, y, w, h, 12f,
                dark ? ColorRgba.rgb(42, 68, 122) : ColorRgba.rgb(112, 168, 250),
                dark ? ColorRgba.rgb(118, 48, 110) : ColorRgba.rgb(220, 134, 212),
                125f);
            list.fillCircle(x + w * 0.22f, y + h * 0.35f, 38f,
                dark ? ColorRgba(24, 186, 174, 180) : ColorRgba(255, 224, 120, 210));
            list.fillCircle(x + w * 0.78f, y + h * 0.65f, 44f,
                dark ? ColorRgba(236, 98, 124, 170) : ColorRgba(120, 226, 198, 200));
        }
    );

    auto glassCard = Card(
        CardHeader("In-App Sub-Surface Glass", "Capped to shared toolbar and pill surfaces to keep frame times steady."),
        glassBand
    );

    // Reusable procedural IconMotionKind presets.
    static struct MotionSample { string label; string key; IconMotionKind kind; }
    static immutable MotionSample[] samples = [
        MotionSample("Bounce", "gm.bounce", IconMotionKind.bounceScale),
        MotionSample("Wiggle L-R", "gm.wlr", IconMotionKind.wiggleLeftRight),
        MotionSample("Wiggle R-L", "gm.wrl", IconMotionKind.wiggleRightLeft),
        MotionSample("Nudge Up", "gm.nup", IconMotionKind.nudgeUp),
        MotionSample("Nudge Down", "gm.ndn", IconMotionKind.nudgeDown),
        MotionSample("Nudge Left", "gm.nlt", IconMotionKind.nudgeLeft),
        MotionSample("Nudge Right", "gm.nrt", IconMotionKind.nudgeRight),
        MotionSample("Spin Once", "gm.spin1", IconMotionKind.spinOnce),
        MotionSample("Pulse", "gm.pulse", IconMotionKind.pulse),
    ];
    Widget[] motionBtns;
    foreach (ref ms; samples)
    {
        const sample = ms;
        motionBtns ~= IconLabelButton(
            sample.kind == IconMotionKind.spinOnce ? lucideRefreshCw() : lucideSparkles(),
            sample.label,
            () @safe {
                st.showcase.lastAction = "Triggered icon motion: " ~ sample.label;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            },
            ButtonVariant.bordered, false, 14, sample.kind, &app.anims, sample.key
        );
    }
    auto continuousChip = HStack(
        AnimatedVectorIcon(lucideRefreshCw(), IconMotionKind.spinContinuous, &app.anims, "gm.spinCont", 16),
        Label("Continuous Spin", LabelStyle.secondary).margin(0)
    ).spacing(6).paddingXY(10, 6).alignItems(AlignItems.Center);

    auto motionCard = Card(
        CardHeader("Reusable Icon Motion Presets", "Click any button to trigger its shared procedural IconMotionKind transform."),
        HStack(motionBtns).spacing(8).flexWrap(FlexWrap.Wrap).width(Length.percent(100)).alignItems(AlignItems.Center),
        hintSurface(continuousChip, SurfaceRole.muted, true, 6f)
    );

    // Native D Lottie vector player cards.
    Widget lottieTile(string title, const(LottieAnimation)* anim) @safe
    {
        return hintSurface(
            VStack(
                LottieIcon(anim, 40f, 0.72f, st.lottieLoop.value, st.lottieThemeTint.value, &app.anims),
                Label(title, LabelStyle.headline).margin(0),
                Label(format("%.1fs · %s layer(s)", anim.durationSeconds(), anim.layers.length), LabelStyle.caption).margin(0)
            ).spacing(6).padding(12).width(150).alignItems(AlignItems.Center),
            SurfaceRole.muted, true, 8f);
    }

    auto lottieCard = Card(
        CardHeader("Native Vector Lottie Player (dui.lottie)", "Parses Bodymovin JSON shapes, transforms, trim paths, and cubic easing natively in D."),
        Row(
            SwitchControl(st.lottieLoop, "Loop playback"),
            SwitchControl(st.lottieThemeTint, "Theme tint")
        ),
        HStack(
            lottieTile("Checkmark", &st.lottieCheck),
            lottieTile("Gear", &st.lottieGear),
            lottieTile("Bell", &st.lottieBell)
        ).spacing(12).flexWrap(FlexWrap.Wrap).alignItems(AlignItems.Center)
    );

    // AnimatedTabView with sliding underline & WinUI slide + fade transitions.
    auto animTabCard = Card(
        CardHeader("Animated Tab & Page Transitions", "Sliding RectSpring underline + WinUI-style decelerate slide and cross-fade."),
        AnimatedTabView(
            ["Overview", "Performance", "Accessibility"],
            st.showcase.animTabIdx,
            &app.anims,
            "gm.tabs",
            Card(Label("Tab 1: Consistent spacing and non-bold selected states prevent horizontal jitter.", LabelStyle.body).wrap(true)),
            Card(Label("Tab 2: Closed-form damped springs settle smoothly with clamped 50ms dt steps.", LabelStyle.body).wrap(true)),
            Card(Label("Tab 3: Honors OS reduced-motion preference automatically (SPI_GETCLIENTAREAANIMATION).", LabelStyle.body).wrap(true))
        )
    );

    // Wide-gamut showcase: per-element color space, 5 gamut-mapping strips, and tagged ImageBlit.
    static ubyte[] s_colorTestImg;
    if (!s_colorTestImg.length)
    {
        s_colorTestImg = new ubyte[64 * 24 * 4];
        foreach (y; 0 .. 24)
            foreach (x; 0 .. 64)
            {
                const float t = cast(float) x / 63.0f;
                const size_t i = (y * 64 + x) * 4;
                s_colorTestImg[i + 0] = cast(ubyte)(255 * (1.0f - t) + 20 * t);
                s_colorTestImg[i + 1] = cast(ubyte)(30 * (1.0f - t) + 245 * t);
                s_colorTestImg[i + 2] = cast(ubyte)(35 * (1.0f - t) + 80 * t);
                s_colorTestImg[i + 3] = 255;
            }
    }

    Widget elemSpaceTile(string lbl, ColorSpace cs) @safe
    {
        return VStack(
            Label(lbl, LabelStyle.caption).margin(0),
            hintCustomPaint(
                Container().width(Length.percent(100)).height(28),
                (ref DisplayList list, const ref ThemeTokens, float x, float y, float w, float h) @safe
                {
                    const float sw = (w - 8f) / 3f;
                    if (sw < 8f) return;
                    list.fillRoundedRectWide(x, y, sw, h, 4f, ColorF(1.0f, 0.12f, 0.12f, 1.0f, cs));
                    list.fillRoundedRectWide(x + sw + 4f, y, sw, h, 4f, ColorF(0.08f, 0.96f, 0.22f, 1.0f, cs));
                    list.fillRoundedRectWide(x + (sw + 4f) * 2f, y, sw, h, 4f, ColorF(0.12f, 0.30f, 1.0f, 1.0f, cs));
                }
            )
        ).spacing(4).flexGrow(1).minWidth(0).colorSpace(cs);
    }

    Widget gmStrip(string lbl, GamutMapping gm) @safe
    {
        return VStack(
            Label(lbl, LabelStyle.caption).margin(0),
            hintCustomPaint(
                Container().width(Length.percent(100)).height(22),
                (ref DisplayList list, const ref ThemeTokens, float x, float y, float w, float h) @safe
                {
                    list.fillGradientRoundedRectWide(x, y, w, h, 4f,
                        ColorF.displayP3(1.0f, 0.04f, 0.08f),
                        ColorF.rec2020(0.02f, 0.98f, 0.20f), 90f);
                }
            ).gamutMapping(gm)
        ).spacing(3).flexGrow(1).minWidth(0);
    }

    Widget imgTagCard(string lbl, ColorSpace cs) @safe
    {
        return VStack(
            Label(lbl, LabelStyle.caption).margin(0),
            hintCustomPaint(
                Container().width(Length.percent(100)).height(26),
                (ref DisplayList list, const ref ThemeTokens, float x, float y, float w, float h) @safe
                {
                    list.imageBlit(x, y, w, h, 64, 24, s_colorTestImg, 1.0f,
                        ImageFit.stretch, 0.5f, 0.5f, 1.0f, 4f, cs);
                }
            )
        ).spacing(3).flexGrow(1).minWidth(0);
    }

    auto colorMgmtCard = Card(
        CardHeader("Wide Gamut & Color Management",
            "Per-element color spaces, 5 gamut-mapping algorithms, and tagged ImageBlit LUT conversion."),
        HStack(
            elemSpaceTile("sRGB Element", ColorSpace.srgb),
            elemSpaceTile("Display P3 Element", ColorSpace.displayP3),
            elemSpaceTile("Rec. 2020 Element", ColorSpace.rec2020)
        ).spacing(10).width(Length.percent(100)),
        HStack(
            gmStrip("OKLCH (CSS 4)", GamutMapping.oklchCss4),
            gmStrip("Perceptual", GamutMapping.perceptualSoft),
            gmStrip("Relative", GamutMapping.relativeColorimetric),
            gmStrip("Saturation", GamutMapping.saturation),
            gmStrip("Clip", GamutMapping.clip)
        ).spacing(8).width(Length.percent(100)),
        HStack(
            imgTagCard("ImageBlit tagged sRGB", ColorSpace.srgb),
            imgTagCard("ImageBlit tagged Display P3", ColorSpace.displayP3)
        ).spacing(10).width(Length.percent(100))
    );

    auto appPtr = &app;
    auto glowCard = Card(
        CardHeader("Top Oval Radial Tint Glow",
            "Faint tint-colored oval gradient anchored above the top window edge. Stretches with window width while keeping a fixed vertical blend height."),
        HStack(
            StyledButton(st.showcase.topGlowEnabled ? "Top Glow: On" : "Top Glow: Off",
                st.showcase.topGlowEnabled ? ButtonVariant.accent : ButtonVariant.bordered,
                () @safe {
                    st.showcase.topGlowEnabled = !st.showcase.topGlowEnabled;
                    appPtr.topTintGlow.enabled = st.showcase.topGlowEnabled;
                    if (st.onRequestRebuild !is null) st.onRequestRebuild();
                })
        ).spacing(8)
    );

    return VStack(
        PageHeader("Glass & Motion", "Windows 11 backdrops, top oval tint glow, capped in-app frosted glass, reusable icon motion, native Lottie playback, and WinUI transitions."),
        glowCard,
        backdropCard,
        glassCard,
        colorMgmtCard,
        motionCard,
        lottieCard,
        animTabCard
    ).spacing(14).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

/// Embedded `SettingsShell` with Rendering Policy, What's New, and Updates & Diagnostics.
Widget buildSettingsView(ref DuiApp app, DemoAppState st) @trusted
{
    static immutable SettingsCategorySpec[] cats = [
        SettingsCategorySpec("rendering", "Rendering & Color", "Font smoothing, vector AA, color management & glass.", null, "Filter rendering…"),
        SettingsCategorySpec("whats-new", "What's new", "Highlights and release notes for DUI Demo.", null, "Filter highlights…"),
        SettingsCategorySpec("updates", "Updates & Diagnostics", "Version, updates, debug info, and rotating logs.", null, "Filter diagnostics…"),
    ];
    SettingsCategorySpec[] withIcons = cats.dup;
    withIcons[0].icon = lucidePalette();
    withIcons[1].icon = lucideSparkles();
    withIcons[2].icon = lucideRefreshCw();

    Widget body;
    switch (st.settingsShell.activeCategoryId)
    {
    case "whats-new":
        body = VStack(
            HStack(
                SwitchControl(st.showWhatsNewAfterUpdate, "Show What's new automatically after an update"),
                Spacer(),
                StyledButton("Open What's new window", ButtonVariant.bordered, () @safe {
                    if (st.onShowWhatsNew !is null)
                        st.onShowWhatsNew();
                })
            ).spacing(12).width(Length.percent(100)).alignItems(AlignItems.Center),
            buildWhatsNewCards(st)
        ).spacing(12).width(Length.percent(100)).alignItems(AlignItems.Stretch);
        break;
    case "updates":
        UpdatesDiagnosticsActions acts;
        acts.onCheckForUpdates = st.onCheckUpdates;
        acts.onInstallUpdate = st.onInstallUpdate;
        acts.onOpenReleaseNotes = () @safe {
            if (st.onOpenExternal !is null)
                st.onOpenExternal(st.updatesModel.releaseNotesUrl);
        };
        acts.onCopyDebugInfo = st.onCopyDebugInfo;
        acts.onExportDebugDump = st.onExportDebugDump;
        acts.onOpenLogFile = st.onOpenLogFile;
        acts.onOpenLogsFolder = st.onOpenLogsFolder;
        body = VStack(
            UpdatesDiagnosticsSection(st.updatesModel, acts, st.autoCheckUpdates, st.verboseLogging, &st.deepLink),
            StyledButton("Local demo versions", ButtonVariant.bordered, () @safe {
                st.versionMenuOpen = true;
                if (st.onRequestRebuild !is null)
                    st.onRequestRebuild();
            }).anchorId("settings.local_versions")
        ).spacing(12).width(Length.percent(100)).alignItems(AlignItems.Stretch);
        break;
    default:
        body = VStack(
            RenderingSettingsCard(st.renderPolicy, (RenderPolicy next) @safe {
                st.renderPolicy = next;
                app.dew.renderPolicy = next;
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            }, &st.deepLink, "settings.rendering", 720f),
            ColorManagementSettingsCard(st.renderPolicy.color, st.displayProfile, (ColorManagementPolicy next) @safe {
                st.renderPolicy.color = next;
                app.dew.renderPolicy = st.renderPolicy;
                st.persistConfig();
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            }, &st.deepLink, "settings.color", 720f),
            BackdropSettingsCard(st.backdrop, (BackdropSettings next) @safe {
                st.backdrop = next;
                st.persistConfig();
                if (st.onBackdropSync !is null) st.onBackdropSync();
                if (st.onRequestRebuild !is null) st.onRequestRebuild();
            }, (BackdropMaterial mat) @safe {
                if (st.onOpenBackdropExample !is null) st.onOpenBackdropExample(mat);
            }, 720f)
        ).spacing(12).width(Length.percent(100)).alignItems(AlignItems.Stretch);
        break;
    }

    SettingsChromeActions chrome;
    chrome.title = "Settings";
    chrome.appBadge = "";
    chrome.onBack = () @safe { st.nav.up(); };
    chrome.isDark = st.isDark;
    chrome.onToggleLightDark = null;

    return SettingsShell(withIcons, st.settingsShell, body, chrome,
        (string) @safe { if (st.onRequestRebuild !is null) st.onRequestRebuild(); },
        null, 224f, true, true);
}
