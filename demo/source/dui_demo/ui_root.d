/// Top-level root composition: Launch Mode Chooser, top chrome bar, Demo/Builder routing, and What's New dialog.
module dui_demo.ui_root;

import dui;
import dui_demo.builder_view : buildBuilderView;
import dui_demo.demo_pages : buildDemoShell, buildWhatsNewCards;
import dui_demo.state;

/// Build the complete root widget tree for `DUI Demo`.
Widget buildDemoRoot(ref DuiApp app, DemoAppState st) @trusted
{
    void rebuild() @safe
    {
        if (st.onRequestRebuild !is null)
            st.onRequestRebuild();
    }

    // Standard top bar chrome (44px) with mode switch, light/dark toggle, and Settings shortcut.
    Widget[] leftBar = [
        VectorIcon(lucideLayers(), 18),
        Label("DUI Demo", LabelStyle.title3).margin(0),
        Badge("v" ~ duiVersion, BadgeVariant.outline),
    ];

    if (st.mode != AppMode.launcher)
    {
        leftBar ~= Separator(true).height(20);
        leftBar ~= StyledButton("Pure Demo",
            st.mode == AppMode.demo ? ButtonVariant.accent : ButtonVariant.plain,
            () @safe {
                st.mode = AppMode.demo;
                rebuild();
            }).anchorId("top.mode.demo");
        leftBar ~= StyledButton("Sandbox Builder",
            st.mode == AppMode.builder ? ButtonVariant.accent : ButtonVariant.plain,
            () @safe {
                st.mode = AppMode.builder;
                rebuild();
            }).anchorId("top.mode.builder");
    }

    Widget[] rightBar = [
        ThemeToggleButton(st.isDark, () @safe {
            st.isDark = !st.isDark;
            app.theme.setMode(st.isDark ? ThemeMode.dark : ThemeMode.light);
            if (st.onThemeSync !is null) st.onThemeSync();
            rebuild();
        }).anchorId("top.theme_toggle"),
        VectorIconButton(lucideSettings(), () @safe {
            st.goSection(DemoSection.settings);
        }, ButtonVariant.plain, false, 30, 16, SurfaceRole.listRow, "Settings").anchorId("top.settings"),
    ];

    auto topBar = hintSurface(
        HStack(
            HStack(leftBar).spacing(8).alignItems(AlignItems.Center),
            Spacer(),
            HStack(rightBar).spacing(6).alignItems(AlignItems.Center)
        ).paddingXY(14, 6).height(StandardTopBarHeight).width(Length.percent(100)).alignItems(AlignItems.Center),
        SurfaceRole.toolbar, false
    );

    Widget body;
    final switch (st.mode)
    {
    case AppMode.launcher:
        body = buildLauncher(app, st);
        break;
    case AppMode.demo:
        body = buildDemoShell(app, st);
        break;
    case AppMode.builder:
        body = buildBuilderView(app, st);
        break;
    }

    Widget statusBar = StatusBar(
        HStack(
            StatusLed(st.rpcEndpoint.length ? UiStatus.running : UiStatus.neutral),
            Label(st.rpcEndpoint.length ? ("Builder RPC: " ~ st.rpcEndpoint) : "Builder RPC: disabled", LabelStyle.tertiary),
            st.mode == AppMode.builder && st.builder.statusMessage.length
                ? Label("· " ~ st.builder.statusMessage, LabelStyle.tertiary)
                : Container().width(0)
        ).spacing(6).alignItems(AlignItems.Center),
        HStack(
            Label(st.isDark ? "Dark (stock)" : "Light (stock)", LabelStyle.tertiary),
            Label("·", LabelStyle.tertiary),
            Label("dew " ~ dewVersion, LabelStyle.tertiary)
        ).spacing(6).alignItems(AlignItems.Center)
    );

    auto frame = VStack(
        topBar,
        Separator(false),
        body,
        Separator(false),
        statusBar
    ).spacing(0).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch);

    if (st.whatsNewOpen.value)
    {
        auto wnDialog = Dialog(
            st.whatsNewOpen,
            "What's new in DUI Demo " ~ duiVersion,
            ScrollView(buildWhatsNewCards(st)).height(360).width(Length.percent(100)).clipContent(true),
            StyledButton("View in Settings", ButtonVariant.bordered, () @safe {
                st.whatsNewOpen = false;
                st.deepLinkToSetting("whats-new", "settings.updates");
            }),
            StyledButton("Done", ButtonVariant.accent, () @safe {
                st.whatsNewOpen = false;
                rebuild();
            })
        );
        return VStack(frame, wnDialog).width(Length.percent(100)).height(Length.percent(100));
    }

    return frame;
}

/// Launch Mode Chooser polling the user: Pure Stock Showcase vs Craft.js-style Sandbox Builder.
private Widget buildLauncher(ref DuiApp app, DemoAppState st) @trusted
{
    void rebuild() @safe
    {
        if (st.onRequestRebuild !is null)
            st.onRequestRebuild();
    }

    auto pureDemoCard = Card(
        HStack(
            hintSurface(HStack(VectorIcon(lucideLayoutGrid(), 22)).padding(10), SurfaceRole.listRowSelected, false, 10f),
            VStack(
                Label("Pure Component Showcase", LabelStyle.title2).margin(0),
                Badge("Stock DUI · Zero Mods", BadgeVariant.outline)
            ).spacing(4).alignItems(AlignItems.Start)
        ).spacing(12).alignItems(AlignItems.Center),
        Label("Browse every widget in dui.controls, dui.display, dui.layout, dui.navigation, and dui.overlays rendered strictly with stock import dui; defaults.", LabelStyle.secondary)
            .wrap(true).width(372),
        Label("Includes all 13 chart types, waveforms, meters, TreeView, DataTable, ColorWheel, SettingsShell, and live Light/Dark theme switching.", LabelStyle.caption)
            .wrap(true).width(372),
        Spacer(),
        StyledButton("Launch Pure Demo", ButtonVariant.accent, () @safe {
            st.goSection(DemoSection.overview);
        }).width(372).margin(0).anchorId("launcher.pure_demo")
    ).width(400).height(324).margin(0).flexGrow(0);

    auto builderCard = Card(
        HStack(
            hintSurface(HStack(VectorIcon(lucideSparkles(), 22)).padding(10), SurfaceRole.listRowSelected, false, 10f),
            VStack(
                Label("Sandbox Builder", LabelStyle.title2).margin(0),
                Badge("Craft-style + Protobuf RPC", BadgeVariant.accent)
            ).spacing(4).alignItems(AlignItems.Start)
        ).spacing(12).alignItems(AlignItems.Center),
        Label("Compose stock DUI layouts visually with a Toolbox, Layers tree, Live Stage, and contextual Inspector. Switch between Edit & Preview or export clean .dui.kdl, .json, and Pure D code.", LabelStyle.secondary)
            .wrap(true).width(372),
        Label("Scriptable live in-memory by agents via pipe://, grpc://, or dui-demo rpc. Unsaved new apps prompt to save after 6 edits (silence with --no-save-prompt).", LabelStyle.caption)
            .wrap(true).width(372),
        Spacer(),
        HStack(
            StyledButton("Start New Design", ButtonVariant.accent, () @safe {
                st.mode = AppMode.builder;
                st.builder.initWithTemplate("settings_form", true);
                rebuild();
            }).flexGrow(1).margin(0).anchorId("launcher.builder"),
            IconLabelButton(lucideFolderOpen(), "Open…", () @safe {
                st.mode = AppMode.builder;
                rebuild();
                if (st.onRequestOpenFile !is null) st.onRequestOpenFile();
            }, ButtonVariant.bordered).margin(0).anchorId("launcher.open_existing")
        ).spacing(8).paddingXY(0, 0).height(36).width(372).alignItems(AlignItems.Center)
    ).width(400).height(324).margin(0).flexGrow(0);

    return VStack(
        Spacer(),
        VStack(
            VStack(
                Label("Welcome to DUI Demo", LabelStyle.largeTitle).margin(0),
                Label("Choose whether to inspect stock DUI components as-is or design a layout interactively in the Craft-style sandbox builder.", LabelStyle.secondary)
                    .wrap(true).width(816)
            ).spacing(6).width(816).alignItems(AlignItems.Center),
            HStack(pureDemoCard, builderCard)
                .spacing(16)
                .width(816)
                .alignItems(AlignItems.Stretch),
            HStack(
                Label("CLI shortcuts:", LabelStyle.caption),
                Badge("--mode=demo", BadgeVariant.outline),
                Badge("--mode=builder", BadgeVariant.outline),
                Badge("--open=<file>", BadgeVariant.outline),
                Badge("--no-save-prompt", BadgeVariant.outline)
            ).spacing(6).flexWrap(FlexWrap.Wrap).alignItems(AlignItems.Center)
        ).spacing(20).padding(16).width(848).alignItems(AlignItems.Center),
        Spacer()
    ).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Center);
}
