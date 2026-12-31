/// Breadcrumb trail and back/forward navigation header (`Breadcrumb`, `BreadcrumbBar`).
module dui.navigation.breadcrumb;

import dew;
import dew.layout : measureText;
import dui.controls.button : StyledButton, VectorIconButton;
import dui.display.text : Label, VectorIcon;
import dui.navigation.router : NavSemantics, isNavController;
import dui.theme : ButtonVariant, LabelStyle;
import dui.theme_paint : SurfaceRole, hintCenteredText, hintSurface;
import std.math : ceil;

private ClickHandler makeBreadcrumbHandler(void delegate(size_t) @safe cb, size_t idx) @safe
{
    return () @safe {
        if (cb !is null)
            cb(idx);
    };
}

/// Clickable breadcrumb trail (`Home / Section / Page`).
Widget Breadcrumb(const(char)[][] crumbs, void delegate(size_t) @safe onSelect = null) @safe
{
    enum float crumbPadX = 6f;
    Widget[] items;
    foreach (idx, crumb; crumbs)
    {
        if (idx > 0)
            items ~= VectorIcon(&iconChevronRight, 13);
        if (idx + 1 == crumbs.length)
            items ~= Label(crumb, LabelStyle.headline).paddingXY(crumbPadX, 0);
        else
        {
            const float btnW = ceil(measureText(crumb, 13, false)) + crumbPadX * 2f;
            items ~= hintCenteredText(
                StyledButton(crumb, ButtonVariant.plain, makeBreadcrumbHandler(onSelect, idx))
                    .height(24).paddingXY(crumbPadX, 2).width(btnW).minWidth(btnW).margin(0),
                true);
        }
    }
    return HStack(items).spacing(0).alignItems(AlignItems.Center);
}

/// Standard page navigation header bar: Back arrow button + optional Forward + clickable breadcrumb trail.
Widget BreadcrumbBar(const(char)[][] crumbs, void delegate(size_t) @safe onSelect,
    ClickHandler onBack, bool canBack, ClickHandler onForward = null, bool canForward = false,
    const(char)[] backTooltip = null, const(char)[] forwardTooltip = null,
    bool alwaysShowForward = false, Widget[] trailing = null, float heightPx = 36f) @trusted
{
    Widget[] items;
    items ~= VectorIconButton(&iconBack, onBack, ButtonVariant.bordered, !canBack, 26, 14,
        SurfaceRole.listRow, backTooltip).margin(0);
    if ((canForward || alwaysShowForward) && onForward !is null)
        items ~= VectorIconButton(&iconForward, onForward, ButtonVariant.plain, !canForward, 26, 14,
            SurfaceRole.listRow, forwardTooltip).margin(0);
    items ~= Breadcrumb(crumbs, onSelect).flexGrow(1);
    if (trailing.length)
        items ~= trailing;
    return hintSurface(
        HStack(items)
            .spacing(8)
            .paddingXY(12, 6)
            .width(Length.percent(100))
            .height(heightPx)
            .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, false);
}

/// Controller-bound `BreadcrumbBar` that reads crumbs, button states, tooltips, and forward-visibility
/// semantics directly from a `TreeNavigator`, `HistoryNavigator`, or `NavStack`.
Widget BreadcrumbBar(Nav)(ref Nav nav, ClickHandler afterNavigate = null,
    Widget[] trailing = null, float heightPx = 36f) @trusted
if (isNavController!Nav)
{
    auto navPtr = &nav;
    const rawCrumbs = navPtr.currentCrumbs();
    const(char)[][] crumbs;
    crumbs.reserve(rawCrumbs.length);
    foreach (c; rawCrumbs)
        crumbs ~= c;

    static if (__traits(hasMember, Nav, "navSemantics"))
        enum bool alwaysShowForward = Nav.navSemantics == NavSemantics.history;
    else
        enum bool alwaysShowForward = false;

    string backTip = null;
    string fwdTip = null;
    static if (__traits(compiles, navPtr.backTooltip()))
        backTip = navPtr.backTooltip();
    static if (__traits(compiles, navPtr.forwardTooltip()))
        fwdTip = navPtr.forwardTooltip();

    return BreadcrumbBar(
        crumbs,
        (size_t idx) @trusted {
            if (navPtr.selectCrumb(idx) && afterNavigate !is null)
                afterNavigate();
        },
        () @trusted {
            if (navPtr.back() && afterNavigate !is null)
                afterNavigate();
        },
        navPtr.canBack,
        () @trusted {
            if (navPtr.forward() && afterNavigate !is null)
                afterNavigate();
        },
        navPtr.canForward,
        backTip,
        fwdTip,
        alwaysShowForward,
        trailing,
        heightPx);
}

unittest
{
    import dui.app : DuiApp;
    import dui.navigation.router : HistoryNavigator, TreeNavigator;

    // TreeNavigator binder: hierarchy hides Forward until a descent trail exists.
    TreeNavigator!int tree;
    tree.initRoot(0, "Home");
    tree.selectBranch(1, "Browse");
    tree.push(10, "dui");

    DuiApp app;
    size_t afterCount = 0;
    app.init((ref UiBuilder ui) {
        return BreadcrumbBar(tree, () @safe { afterCount++; });
    }, new SoftwareBackend(420, 64));
    app.frame();

    // Tap "Home" crumb -> jumps to root and leaves a descent trail.
    bool tappedHome = false;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Button && n.text == "Home")
        {
            tappedHome = app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
            break;
        }
    }
    assert(tappedHome);
    assert(tree.currentNode() == 0);
    assert(tree.canForward());
    assert(afterCount == 1);

    // HistoryNavigator binder: builds cleanly with always-visible Forward slot.
    HistoryNavigator!int hist;
    hist.initRoot(0, "Home");
    hist.navigate(1, ["Home", "Settings"]);
    DuiApp histApp;
    histApp.init((ref UiBuilder ui) {
        return BreadcrumbBar(hist);
    }, new SoftwareBackend(420, 64));
    histApp.frame();
    assert(hist.canBack() && !hist.canForward());

    // Compact ancestor button width, centered text hint, and symmetric chevron spacing.
    {
        import std.math : fabs;

        NodeId homeId, chevronId, settingsId;
        foreach (i, ref n; histApp.dew.ui.store.nodes)
        {
            if (n.kind == NodeKind.Button && n.text == "Home")
                homeId = NodeId(cast(uint) i);
            else if (n.kind == NodeKind.Icon && n.icon is &iconChevronRight)
                chevronId = NodeId(cast(uint) i);
            else if (n.kind == NodeKind.Text && n.text == "Settings")
                settingsId = NodeId(cast(uint) i);
        }
        assert(homeId.valid && chevronId.valid && settingsId.valid);
        const home = histApp.dew.ui.store[homeId];
        const chev = histApp.dew.ui.store[chevronId];
        const settings = histApp.dew.ui.store[settingsId];

        const float homeTextW = measureText("Home", 13, false);
        assert(home.w <= ceil(homeTextW) + 16f, "Home breadcrumb button should not keep StyledButton slack");
        assert(histApp.paintHints.lookup(homeId).centerText, "Home breadcrumb button text must be centered");

        const float homeTextRight = home.x + (home.w + homeTextW) * 0.5f;
        const float settingsTextLeft = settings.x + settings.padX;
        const float chevCenter = chev.x + chev.w * 0.5f;
        const float leftGap = chevCenter - homeTextRight;
        const float rightGap = settingsTextLeft - chevCenter;
        assert(fabs(leftGap - rightGap) <= 2.0f, "Chevron should be symmetric between Home and Settings");
        assert((settingsTextLeft - homeTextRight) <= 28.0f, "Total gap between Home and Settings should be compact");
    }
}
