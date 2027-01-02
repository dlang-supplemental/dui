/// Desktop chrome framing bars and standard height metrics (`WindowTitleBar`, `Toolbar`, `StatusBar`).
module dui.layout.chrome;

import dew;
import dui.anim : AnimationRegistry;
import dui.controls.button : SoftCloseButton, VectorIconButton;
import dui.display.text : Label;
import dui.theme;
import dui.theme_paint;

/// Standardized desktop chrome metrics (logical px) shared across DUI apps.
enum float StandardTopBarHeight = 44f;
enum float topBarHeightPx = StandardTopBarHeight;
enum float StandardStatusBarHeight = 28f;
enum float StandardControlHeight = 30f;

/// Icon-only light/dark theme switcher button using shared Lucide sun/moon glyphs.

/// Rimless-ready window control callbacks.
struct WindowControlActions
{
    ClickHandler onMinimize;
    ClickHandler onMaximizeRestore;
    ClickHandler onClose;
    bool isMaximized;
    bool softClose;
    AnimationRegistry* anims;
    bool closeHovered;
    string closeAnimKey = "window-close";
    NodeId* closeNodeIdOut;
}

/// Reusable top title/action bar with an optional centered slot (e.g. `ModeThroggle`).
Widget WindowTitleBar(WindowChromeMode chromeMode, Widget[] leftKids, Widget[] centerKids,
    Widget[] rightKids, WindowControlActions winActions = WindowControlActions.init,
    float barHeight = StandardTopBarHeight) @safe
{
    Widget[] row;
    foreach (k; leftKids)
        row ~= k;
    row ~= Spacer().windowDragRegion(chromeMode == WindowChromeMode.rimless);
    if (centerKids.length)
    {
        foreach (k; centerKids)
            row ~= k;
        row ~= Spacer().windowDragRegion(chromeMode == WindowChromeMode.rimless);
    }
    foreach (k; rightKids)
        row ~= k;
    if (chromeMode == WindowChromeMode.rimless)
    {
        row ~= Container().width(6).height(1);
        row ~= VectorIconButton(&iconWinMinimize, winActions.onMinimize, ButtonVariant.plain,
            winActions.onMinimize is null, 32, 14, SurfaceRole.listRow, "Minimize")
            .cursor(CursorShape.Default)
            .hitTestRole(HitTestRole.minimizeButton);
        row ~= VectorIconButton(winActions.isMaximized ? &iconWinRestore : &iconWinMaximize,
            winActions.onMaximizeRestore, ButtonVariant.plain,
            winActions.onMaximizeRestore is null, 32, 14, SurfaceRole.listRow,
            winActions.isMaximized ? "Restore" : "Maximize")
            .cursor(CursorShape.Default)
            .hitTestRole(HitTestRole.maximizeButton);
        Widget closeBtn = winActions.softClose
            ? SoftCloseButton(winActions.onClose, winActions.anims, winActions.closeHovered,
                28f, 14f, winActions.closeAnimKey, "Close")
            : VectorIconButton(&iconWinClose, winActions.onClose, ButtonVariant.plain,
                winActions.onClose is null, 34, 14, SurfaceRole.windowCloseHover, "Close");
        closeBtn = closeBtn.cursor(CursorShape.Default).hitTestRole(HitTestRole.closeButton);
        if (winActions.closeNodeIdOut !is null)
            *winActions.closeNodeIdOut = closeBtn.id;
        row ~= closeBtn;
    }
    foreach (ref rw; row)
        rw.margin(0);
    return hintSurface(
        HStack(row)
            .spacing(6)
            .paddingXY(10, 6)
            .width(Length.percent(100))
            .height(barHeight)
            .alignItems(AlignItems.Center)
            .windowDragRegion(chromeMode == WindowChromeMode.rimless),
        SurfaceRole.titleBar, false);
}

/// Reusable top title/action bar working identically in `native_` and `rimless` chrome modes.
Widget WindowTitleBar(WindowChromeMode chromeMode, Widget[] leftKids, Widget[] rightKids,
    WindowControlActions winActions = WindowControlActions.init,
    float barHeight = StandardTopBarHeight) @safe
{
    return WindowTitleBar(chromeMode, leftKids, null, rightKids, winActions, barHeight);
}

/// Top bar with a leading region sized to the sidebar, then the remaining
/// window tools. Use this to line up the collapse control with the rail
/// without a divider between the two regions.
Widget AppTopBar(Widget[] sidebarKids, float sidebarRegionWidth, Widget[] leading,
    Widget[] trailing, float barHeight = StandardTopBarHeight) @safe
{
    Widget[] side = sidebarKids;
    auto sideRegion = HStack(side)
        .spacing(6)
        .paddingXY(8, 6)
        .width(sidebarRegionWidth)
        .height(barHeight)
        .alignItems(AlignItems.Center);
    Widget[] rest;
    foreach (k; leading)
        rest ~= k;
    rest ~= Spacer();
    foreach (k; trailing)
        rest ~= k;
    auto restRegion = HStack(rest)
        .spacing(6)
        .paddingXY(10, 6)
        .height(barHeight)
        .flexGrow(1)
        .alignItems(AlignItems.Center);
    return hintSurface(
        HStack(sideRegion, restRegion)
            .spacing(0)
            .width(Length.percent(100))
            .height(barHeight)
            .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, false);
}

/// Top desktop toolbar strip (`HorizontalLayout` + spacer + actions).
Widget Toolbar(Widget[] kids...) @safe
{
    return hintSurface(
        HStack(kids)
            .spacing(8)
            .padding(6)
            .width(Length.percent(100))
            .height(StandardTopBarHeight)
            .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, true);
}

/// Logical thickness of the painted rim on in-process helper windows.
enum float HelperWindowFramePx = 3f;

/// Close-only custom chrome for an in-process helper window.
/// The host creates a popup (no OS caption) and hit-tests the title as a drag region.
Widget HelperWindowChrome(string title, Widget content, ClickHandler onClose,
    Widget[] trailing = null) @safe
{
    Widget[] right;
    foreach (k; trailing)
        right ~= k;
    right ~= SoftCloseButton(onClose, null, false, 32f, 14f)
        .margin(0)
        .cursor(CursorShape.Default)
        .hitTestRole(HitTestRole.closeButton)
        .anchorId("helper-window.close");

    auto titleLabel = Label(title, LabelStyle.title3).margin(0).flexGrow(1).windowDragRegion(true);
    auto header = hintSurface(
        HStack(titleLabel, HStack(right).spacing(6).alignItems(AlignItems.Center))
            .spacing(8)
            .paddingXY(12, 8)
            .width(Length.percent(100))
            .height(StandardTopBarHeight)
            .alignItems(AlignItems.Center)
            .windowDragRegion(true),
        SurfaceRole.titleBar, false);

    return hintSurface(
        VStack(
            header,
            content.flexGrow(1).width(Length.percent(100))
        ).spacing(0)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.window, true);
}

/// Qt-style bottom status bar.
Widget StatusBar(Widget left, Widget right) @safe
{
    return hintSurface(
        HStack(left, Spacer(), right)
            .spacing(8)
            .padding(6)
            .width(Length.percent(100))
            .height(StandardStatusBarHeight)
            .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, true);
}

/// Windows 11-metric native-style window caption buttons (minimize, maximize/restore, close)
/// for seamless extended title bar hosts (`HTMINBUTTON` / `HTMAXBUTTON` / `HTCLOSE` hit-test roles).
Widget WindowCaptionButtons(bool isMaximized, ClickHandler onMinimize,
    ClickHandler onMaximizeRestore, ClickHandler onClose,
    float btnW = 46f, float btnH = 32f) @safe
{
    auto minBtn = VectorIconButton(&iconWinMinimize, onMinimize, ButtonVariant.plain,
        false, btnW, 12, SurfaceRole.listRow, "Minimize")
        .width(btnW).height(btnH).margin(0)
        .cursor(CursorShape.Default)
        .hitTestRole(HitTestRole.minimizeButton);
    minBtn = hintSurface(minBtn, SurfaceRole.listRow, false, 0f);
    auto maxBtn = VectorIconButton(isMaximized ? &iconWinRestore : &iconWinMaximize,
        onMaximizeRestore, ButtonVariant.plain, false, btnW, 12, SurfaceRole.listRow,
        isMaximized ? "Restore" : "Maximize")
        .width(btnW).height(btnH).margin(0)
        .cursor(CursorShape.Default)
        .hitTestRole(HitTestRole.maximizeButton);
    maxBtn = hintSurface(maxBtn, SurfaceRole.listRow, false, 0f);
    auto closeBtn = VectorIconButton(&iconWinClose, onClose, ButtonVariant.plain,
        false, btnW, 12, SurfaceRole.windowCloseHover, "Close")
        .width(btnW).height(btnH).margin(0)
        .cursor(CursorShape.Default)
        .hitTestRole(HitTestRole.closeButton);
    closeBtn = hintSurface(closeBtn, SurfaceRole.windowCloseHover, false, 0f);
    return HStack(minBtn, maxBtn, closeBtn)
        .spacing(0)
        .height(btnH)
        .alignItems(AlignItems.Start)
        .margin(0);
}


unittest
{
    import dui.app;
    import dui.controls.button : ThemeToggleButton;
    import dui.display.text : Label;

    DuiApp app;
    NodeId closeId;
    bool toggledDark;
    app.init((ref UiBuilder ui) @trusted {
        WindowControlActions wa;
        wa.softClose = true;
        wa.closeNodeIdOut = &closeId;
        return WindowTitleBar(
            WindowChromeMode.rimless,
            [Label("Demo", LabelStyle.headline)],
            [Label("Center", LabelStyle.secondary)],
            [ThemeToggleButton(true, () @safe { toggledDark = true; })],
            wa
        );
    }, new SoftwareBackend(640, 80));

    app.dew.resize(640, 80);
    app.frame();
    assert(StandardTopBarHeight == 44f);
    assert(topBarHeightPx == 44f);
    assert(closeId.valid);
    const barNode = app.dew.ui.store[app.dew.root];
    assert(barNode.h == StandardTopBarHeight);
    assert(app.paintHints.lookup(closeId).tooltipText == "Close");
}

unittest
{
    import dui.app;
    import dui.display.text : Label;
    import dew.backend.software : SoftwareBackend;
    import dew.probe : findNodeByAnchor;

    DuiApp bar;
    bar.init((ref UiBuilder ui) {
        Widget[] side = [Label("S", LabelStyle.body)];
        Widget[] lead = [Label("Brand", LabelStyle.headline)];
        Widget[] trail = [Label("Theme", LabelStyle.body).anchorId("bar.theme")];
        return AppTopBar(side, 120f, lead, trail);
    }, new SoftwareBackend(640, 44));
    bar.dew.resize(640, 44);
    bar.frame();
    auto themeNode = findNodeByAnchor(bar.dew.ui.store, bar.dew.root, "bar.theme");
    assert(themeNode.valid);
    assert(bar.dew.ui.store[themeNode].x > 200f);
}

unittest
{
    import dui.app;
    import dui.controls.button : ThemeToggleButton;
    import dui.display.badge : Badge, BadgeVariant;
    import dui.display.text : Label, VectorIcon;
    import dui.icons_lucide : lucideRefreshCw;
    import dui.overlays.tooltip : Tooltip;
    import std.math : fabs;

    DuiApp app;
    app.init((ref UiBuilder ui) @trusted {
        WindowControlActions wa;
        return WindowTitleBar(
            WindowChromeMode.rimless,
            [
                VectorIcon(lucideRefreshCw(), 20),
                Label("Pathman", LabelStyle.title3),
                Tooltip(Badge("v0.5.1", BadgeVariant.accent), "Installed version"),
            ],
            [
                VectorIconButton(lucideRefreshCw(), null, ButtonVariant.plain, false,
                    StandardControlHeight, 16f, SurfaceRole.listRow, "Refresh"),
                ThemeToggleButton(true, null),
            ],
            wa
        );
    }, new SoftwareBackend(800, 80));

    app.dew.resize(800, 80);
    app.frame();
    const barNode = app.dew.ui.store[app.dew.root];
    assert(barNode.h == 44f);
    bool sawRefresh, sawTheme, sawMin, sawMax, sawClose, sawBadge;
    for (NodeId c = barNode.firstChild; c.valid; c = app.dew.ui.store[c].nextSibling)
    {
        const n = app.dew.ui.store[c];
        if (n.kind == NodeKind.Spacer || (n.w == 6 && n.h == 1))
            continue;
        const cy = n.y + n.h * 0.5f;
        assert(fabs(cy - 22.0f) <= 0.5f);
        const tip = app.paintHints.lookup(c).tooltipText;
        if (tip == "Refresh") sawRefresh = true;
        else if (tip == "Switch to light theme") sawTheme = true;
        else if (tip == "Minimize") sawMin = true;
        else if (tip == "Maximize") sawMax = true;
        else if (tip == "Close") sawClose = true;
        else if (tip == "Installed version") sawBadge = true;
    }
    assert(sawRefresh && sawTheme && sawMin && sawMax && sawClose && sawBadge);
}

unittest
{
    import dui.app;
    import dui.controls.button : ThemeToggleButton;
    import dui.display.text : Label;
    import dui.icons_lucide : lucideRefreshCw;

    // WindowTitleBar rimless caption buttons use Default arrow cursor; regular toolbar buttons keep Pointer.
    DuiApp barApp;
    barApp.init((ref UiBuilder ui) @trusted {
        WindowControlActions wa;
        wa.onMinimize = () @safe {};
        wa.onMaximizeRestore = () @safe {};
        wa.onClose = () @safe {};
        return WindowTitleBar(
            WindowChromeMode.rimless,
            [Label("App", LabelStyle.title3)],
            [
                VectorIconButton(lucideRefreshCw(), () @safe {}, ButtonVariant.plain, false,
                    StandardControlHeight, 16f, SurfaceRole.listRow, "Refresh"),
                ThemeToggleButton(true, () @safe {}),
            ],
            wa
        );
    }, new SoftwareBackend(800, 80));
    barApp.dew.resize(800, 80);
    barApp.frame();
    const bar = barApp.dew.ui.store[barApp.dew.root];
    size_t checkedCaption = 0, checkedToolbar = 0;
    for (NodeId c = bar.firstChild; c.valid; c = barApp.dew.ui.store[c].nextSibling)
    {
        const n = barApp.dew.ui.store[c];
        const tip = barApp.paintHints.lookup(c).tooltipText;
        const cx = n.x + n.w * 0.5f;
        const cy = n.y + n.h * 0.5f;
        if (tip == "Minimize" || tip == "Maximize" || tip == "Close")
        {
            assert(barApp.hoveredCursor(cx, cy) == CursorShape.Default);
            checkedCaption++;
        }
        else if (tip == "Refresh" || tip == "Switch to light theme")
        {
            assert(barApp.hoveredCursor(cx, cy) == CursorShape.Pointer);
            checkedToolbar++;
        }
    }
    assert(checkedCaption == 3 && checkedToolbar == 2);

    // WindowCaptionButtons also use Default arrow cursor for Minimize, Maximize/Restore, and Close.
    DuiApp capApp;
    capApp.init((ref UiBuilder ui) @trusted {
        return WindowCaptionButtons(false, () @safe {}, () @safe {}, () @safe {});
    }, new SoftwareBackend(200, 48));
    capApp.dew.resize(200, 48);
    capApp.frame();
    const capRoot = capApp.dew.ui.store[capApp.dew.root];
    size_t capCount = 0;
    for (NodeId c = capRoot.firstChild; c.valid; c = capApp.dew.ui.store[c].nextSibling)
    {
        const n = capApp.dew.ui.store[c];
        assert(capApp.hoveredCursor(n.x + n.w * 0.5f, n.y + n.h * 0.5f) == CursorShape.Default);
        capCount++;
    }
    assert(capCount == 3);
}

unittest
{
    import dui.app;
    import dui.display.text : Label;
    import std.math : abs;

    static int maxRgbDiff(ColorRgba a, ColorRgba b) @safe @nogc pure nothrow
    {
        const int dr = abs(cast(int) a.r - cast(int) b.r);
        const int dg = abs(cast(int) a.g - cast(int) b.g);
        const int db = abs(cast(int) a.b - cast(int) b.b);
        return dr > dg ? (dr > db ? dr : db) : (dg > db ? dg : db);
    }

    static bool hasHoverFillAt(ref DisplayList list, float x, float y, float w, float h, ColorRgba expected)
    {
        foreach (ref cmd; list.cmds)
        {
            if (cmd.op == DrawOp.FillRoundedRect && cmd.color == expected
                && abs(cmd.x - x) < 1f && abs(cmd.y - y) < 1f
                && abs(cmd.w - w) < 1f && abs(cmd.h - h) < 1f)
                return true;
        }
        return false;
    }

    foreach (mode; [ThemeMode.light, ThemeMode.dark])
    {
        // WindowTitleBar rimless Minimize & Maximize hover fill + clearHover()
        DuiApp barApp;
        barApp.theme.reset(mode);
        barApp.init((ref UiBuilder ui) @trusted {
            WindowControlActions wa;
            wa.onMinimize = () @safe {};
            wa.onMaximizeRestore = () @safe {};
            wa.onClose = () @safe {};
            return WindowTitleBar(WindowChromeMode.rimless, [Label("App", LabelStyle.title3)], null, wa);
        }, new SoftwareBackend(800, 80));
        barApp.dew.resize(800, 80);
        barApp.frame();
        const cols = barApp.theme.current.colors;
        assert(maxRgbDiff(cols.hoverBackground, cols.toolbarBackground) >= 10);

        const bar = barApp.dew.ui.store[barApp.dew.root];
        size_t checked = 0;
        for (NodeId c = bar.firstChild; c.valid; c = barApp.dew.ui.store[c].nextSibling)
        {
            const n = barApp.dew.ui.store[c];
            const tip = barApp.paintHints.lookup(c).tooltipText;
            if (tip != "Minimize" && tip != "Maximize")
                continue;
            barApp.pointer(mouseMove(n.x + n.w * 0.5f, n.y + n.h * 0.5f));
            barApp.frame();
            assert(barApp.hoveredNode == c);
            assert(hasHoverFillAt(barApp.dew.list, n.x, n.y, n.w, n.h, cols.hoverBackground));
            barApp.clearHover();
            barApp.frame();
            assert(!hasHoverFillAt(barApp.dew.list, n.x, n.y, n.w, n.h, cols.hoverBackground));
            checked++;
        }
        assert(checked == 2);

        // WindowCaptionButtons flush cells hover fill + clearHover()
        DuiApp capApp;
        capApp.theme.reset(mode);
        capApp.init((ref UiBuilder ui) @trusted {
            return WindowCaptionButtons(false, () @safe {}, () @safe {}, () @safe {});
        }, new SoftwareBackend(200, 48));
        capApp.dew.resize(200, 48);
        capApp.frame();
        const capRoot = capApp.dew.ui.store[capApp.dew.root];
        size_t capChecked = 0;
        for (NodeId c = capRoot.firstChild; c.valid; c = capApp.dew.ui.store[c].nextSibling)
        {
            const n = capApp.dew.ui.store[c];
            if (n.hitRole != HitTestRole.minimizeButton && n.hitRole != HitTestRole.maximizeButton)
                continue;
            capApp.pointer(mouseMove(n.x + n.w * 0.5f, n.y + n.h * 0.5f));
            capApp.frame();
            assert(capApp.hoveredNode == c);
            assert(hasHoverFillAt(capApp.dew.list, n.x, n.y, n.w, n.h, cols.hoverBackground));
            capApp.clearHover();
            capApp.frame();
            assert(!hasHoverFillAt(capApp.dew.list, n.x, n.y, n.w, n.h, cols.hoverBackground));
            capChecked++;
        }
        assert(capChecked == 2);
    }
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dew.event : hitTestWindowRole;
    import dew.probe : findNodeByAnchor;
    import dui.app : DuiApp;
    import dui.theme : Theme, helperWindowFrameColor;

    bool closed;
    DuiApp app;
    app.theme.reset(ThemeMode.dark);
    app.init((ref UiBuilder ui) @safe {
        return HelperWindowChrome("History navigation", Label("Body", LabelStyle.body), () @safe {
            closed = true;
        });
    }, new SoftwareBackend(640, 360));
    app.dew.resize(640, 360);
    app.frame();

    auto closeBtn = findNodeByAnchor(app.dew.ui.store, app.dew.root, "helper-window.close");
    assert(closeBtn.valid);
    const n = app.dew.ui.store[closeBtn];
    const cx = n.x + n.w * 0.5f;
    const cy = n.y + n.h * 0.5f;
    assert(hitTestWindowRole(app.dew.ui.store, app.dew.root, cx, cy) == HitTestRole.client);
    assert(hitTestWindowRole(app.dew.ui.store, app.dew.root, 40f, cy) == HitTestRole.caption);

    bool sawFrame;
    const frame = helperWindowFrameColor(Theme.dark().tokens.colors);
    foreach (ref cmd; app.dew.list.cmds)
    {
        if (cmd.op == DrawOp.StrokeRect && cmd.color == frame)
            sawFrame = true;
    }
    assert(sawFrame);

    app.pointerAndFrame(mouseDown(cx, cy));
    app.pointerAndFrame(mouseUp(cx, cy));
    assert(closed);
}
