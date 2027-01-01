/// Top-level root composition for pure DUI Demo: brand + theme chrome and Component Showcase shell.
module dui_demo.ui_root;

import dui;
import dui_demo.demo_pages : buildDemoShell;
import dui_demo.state;
import std.conv : to;

/// Build the complete root widget tree for pure `DUI Demo`.
Widget buildDemoRoot(ref DuiApp app, DemoAppState st) @trusted
{
    void rebuild() @safe
    {
        if (st.onRequestRebuild !is null)
            st.onRequestRebuild();
    }

    Widget[] leftBar = [
        VectorIcon(&duiIconEnvironments, 18),
        Label("DUI Demo", LabelStyle.title3).margin(0),
    ];

    Widget[] rightBar = [
        ThemeToggleButton(st.isDark, () @safe {
            app.anims.triggerIconMotion("top.theme.ic", IconMotionKind.bounceScale);
            st.isDark = !st.isDark;
            app.theme.setMode(st.isDark ? ThemeMode.dark : ThemeMode.light);
            if (st.onThemeSync !is null) st.onThemeSync();
            rebuild();
        }).margin(0).anchorId("top.theme_toggle"),
    ];

    auto topBar = hintSurface(
        HStack(
            HStack(leftBar).spacing(8).alignItems(AlignItems.Center),
            Spacer(),
            HStack(rightBar).spacing(6).alignItems(AlignItems.Center)
        ).paddingXY(14, 6).height(StandardTopBarHeight).width(Length.percent(100)).alignItems(AlignItems.Center),
        SurfaceRole.toolbar, false
    );

    const size_t verCount = st.localVersions.length ? st.localVersions.length : 1;
    const string leftStatus = st.statusNote.length
        ? st.statusNote
        : ("Pure stock import dui · " ~ to!string(verCount) ~ (verCount == 1 ? " local version" : " local versions"));

    Widget statusBar = StatusBar(
        HStack(
            StatusLed(UiStatus.ready),
            Label(leftStatus, LabelStyle.tertiary)
        ).spacing(6).alignItems(AlignItems.Center),
        HStack(
            Hyperlink("v" ~ duiVersion, () @safe {
                if (st.onOpenUpdaterGui !is null)
                    st.onOpenUpdaterGui();
            }, LabelStyle.tertiary, true),
            Label("·", LabelStyle.tertiary),
            Label(st.isDark ? "Dark (stock)" : "Light (stock)", LabelStyle.tertiary),
            Label("·", LabelStyle.tertiary),
            Label("dew " ~ dewVersion, LabelStyle.tertiary)
        ).spacing(6).alignItems(AlignItems.Center)
    );

    auto frame = VStack(
        topBar,
        FlushSeparator(false),
        buildDemoShell(app, st),
        FlushSeparator(false),
        statusBar
    ).spacing(0).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch);

    if (st.versionMenuOpen.value)
    {
        Widget[] rows;
        rows ~= Label("Switch between locally installed, snapshotted, DUB-cached, or $DUI_DEMO_PATHS builds offline.",
            LabelStyle.secondary).wrap(true).width(Length.percent(100));

        if (!st.localVersions.length)
        {
            rows ~= Card(HStack(
                Label("v" ~ duiVersion, LabelStyle.headline),
                Badge("running", BadgeVariant.accent)
            ).spacing(8).alignItems(AlignItems.Center));
        }
        else
        {
            foreach (v; st.localVersions)
            {
                const target = v;
                const bool isCurrent = (v.version_ == duiVersion);
                Widget[] rowKids = [
                    VStack(
                        HStack(
                            Label("v" ~ v.version_, LabelStyle.headline).margin(0),
                            Badge(v.source, isCurrent ? BadgeVariant.accent : BadgeVariant.outline),
                            v.supportsDeepLinks
                                ? Badge("deep-links", BadgeVariant.secondary)
                                : Badge("legacy", BadgeVariant.outline)
                        ).spacing(6).alignItems(AlignItems.Center),
                        Label(v.exePath, LabelStyle.caption).wrap(true).width(Length.percent(100))
                    ).spacing(2).flexGrow(1).minWidth(0),
                    isCurrent
                        ? StatusTag("Running", UiStatus.running)
                        : StyledButton("Open", ButtonVariant.bordered, () @safe {
                            st.versionMenuOpen = false;
                            if (st.onSwitchDemoVersion !is null)
                                st.onSwitchDemoVersion(target);
                        })
                ];
                rows ~= Card(HStack(rowKids).spacing(10).width(Length.percent(100)).alignItems(AlignItems.Center));
            }
        }

        auto verDialog = Dialog(
            st.versionMenuOpen,
            "Local DUI Demo Versions",
            ScrollView(VStack(rows).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Stretch))
                .height(260).width(Length.percent(100)).clipContent(true),
            StyledButton("Close", ButtonVariant.bordered, () @safe {
                st.versionMenuOpen = false;
                rebuild();
            })
        );
        return verDialog;
    }

    return frame;
}
