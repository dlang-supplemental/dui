/// Top-level root composition for pure DUI Demo: sidebar tools, Help search, and showcase shell.
module dui_demo.ui_root;

import dui;
import dui_demo.demo_pages : DemoHelpTopic, buildDemoShell, demoHelpTopics, startDemoHelpTopic, startDemoTour;
import dui_demo.state;
import std.conv : to;
import std.string : indexOf, toLower;

/// Build the complete root widget tree for pure `DUI Demo`.
Widget buildDemoRoot(ref DuiApp app, DemoAppState st) @trusted
{
    void rebuild() @safe
    {
        if (st.onRequestRebuild !is null)
            st.onRequestRebuild();
    }

    const float sidebarRegion = st.currentSection() == DemoSection.settings
        ? 52f
        : (st.showcase.sidebarCollapsed ? 56f : st.showcase.sidebarWidth.value);

    Widget[] sidebarKids;
    if (st.currentSection() != DemoSection.settings)
    {
        sidebarKids ~= SidebarCollapseButton(st.showcase.sidebarCollapsed, () @safe {
            st.showcase.sidebarCollapsed = !st.showcase.sidebarCollapsed;
            rebuild();
        }, "top.sidebar_toggle");
    }

    Widget[] leading = [
        VectorIcon(&duiIconEnvironments, 18),
        VStack(
            Label("Pure Stock DUI", LabelStyle.headline).margin(0),
            Label("No custom CSS/mods", LabelStyle.caption).margin(0)
        ).spacing(0).alignItems(AlignItems.Start)
    ];

    auto appPtr = &app;
    auto stPtr = st;
    Widget[] trailing = [
        SearchField(st.helpQuery, "Search help…", () @safe {
            stPtr.helpOpen = true;
            rebuild();
        }, 14f, null, "top.help_search").width(188).height(30).anchorId("top.help_search"),
        VectorIconButton(lucideBookOpen(), () @safe {
            stPtr.helpOpen = !stPtr.helpOpen.value;
            rebuild();
        }, ButtonVariant.plain, false, 30, 16, SurfaceRole.listRow, "Help").anchorId("top.help"),
        VectorIconButton(lucideSparkles(), () @safe {
            startDemoTour(*appPtr, stPtr, false);
        }, ButtonVariant.plain, false, 30, 16, SurfaceRole.listRow, "Take a tour").anchorId("top.tour"),
        ThemeToggleButton(st.isDark, () @safe {
            app.anims.triggerIconMotion("top.theme.ic", IconMotionKind.bounceScale);
            st.isDark = !st.isDark;
            app.theme.setMode(st.isDark ? ThemeMode.dark : ThemeMode.light);
            if (st.onThemeSync !is null) st.onThemeSync();
            rebuild();
        }).margin(0).anchorId("top.theme_toggle"),
    ];

    auto topBar = AppTopBar(sidebarKids, sidebarRegion, leading, trailing);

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
        buildDemoShell(app, st),
        FlushSeparator(false),
        statusBar
    ).spacing(0).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch);

    if (st.helpQuery.value.length)
        st.helpOpen = true;

    if (st.helpOpen.value)
    {
        const q = st.helpQuery.value.toLower;
        Widget[] rows;
        rows ~= Label("Search help topics, then highlight the matching control.", LabelStyle.secondary)
            .wrap(true).width(Length.percent(100));
        size_t shown;
        ClickHandler helpTopicClick(DemoHelpTopic topic) @safe
        {
            return () @safe {
                stPtr.helpOpen = false;
                stPtr.helpQuery = "";
                startDemoHelpTopic(*appPtr, stPtr, topic);
                rebuild();
            };
        }
        foreach (topic; demoHelpTopics)
        {
            if (q.length && topic.title.toLower.indexOf(q) < 0 && topic.keywords.toLower.indexOf(q) < 0)
                continue;
            rows ~= StyledButton(topic.title, ButtonVariant.plain, helpTopicClick(topic))
                .width(Length.percent(100));
            shown++;
        }
        if (!shown)
            rows ~= Label("No matching help topics.", LabelStyle.tertiary);
        auto helpDialog = Dialog(
            st.helpOpen,
            "Help",
            ScrollView(VStack(rows).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Stretch))
                .height(320).width(Length.percent(100)).clipContent(true),
            StyledButton("Close", ButtonVariant.bordered, () @safe {
                stPtr.helpOpen = false;
                stPtr.helpQuery = "";
                rebuild();
            })
        );
        return VStack(frame, helpDialog)
            .spacing(0)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch)
            .overlayLastChild(true);
    }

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
