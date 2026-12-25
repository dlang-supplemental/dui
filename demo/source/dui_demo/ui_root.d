/// Top-level root composition for pure DUI Demo: top chrome bar with Local Version Switcher,
/// cross-launch button to DUI Designer, Component Showcase shell, and What's New dialog.
module dui_demo.ui_root;

import dui;
import dui_demo.demo_pages : buildDemoShell, buildWhatsNewCards;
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

    auto versionBtn = StyledButton(
        "v" ~ duiVersion,
        ButtonVariant.bordered,
        () @safe {
            st.versionMenuOpen = !st.versionMenuOpen.value;
            rebuild();
        }
    ).anchorId("top.version_switcher");

    Widget[] leftBar = [
        VectorIcon(lucideLayers(), 18),
        Label("DUI Demo", LabelStyle.title3).margin(0),
        versionBtn,
    ];

    Widget[] rightBar = [
        IconLabelButton(lucideWrench(), "DUI Designer", () @safe {
            if (st.onOpenDesigner !is null)
                st.onOpenDesigner();
        }, ButtonVariant.bordered).anchorId("top.open_designer"),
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

    const string leftStatus = st.statusNote.length
        ? st.statusNote
        : ("Pure stock import dui; · " ~ to!string(st.localVersions.length ? st.localVersions.length : 1) ~ " local version(s)");

    Widget statusBar = StatusBar(
        HStack(
            StatusLed(UiStatus.ready),
            Label(leftStatus, LabelStyle.tertiary)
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
        buildDemoShell(app, st),
        Separator(false),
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
        return wnDialog;
    }

    return frame;
}
