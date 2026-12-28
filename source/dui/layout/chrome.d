/// Desktop chrome framing bars and standard height metrics (`WindowTitleBar`, `Toolbar`, `StatusBar`).
module dui.layout.chrome;

import dew;
import dui.anim : AnimationRegistry;
import dui.controls.button : SoftCloseButton, VectorIconButton;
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
            .hitTestRole(HitTestRole.minimizeButton);
        row ~= VectorIconButton(winActions.isMaximized ? &iconWinRestore : &iconWinMaximize,
            winActions.onMaximizeRestore, ButtonVariant.plain,
            winActions.onMaximizeRestore is null, 32, 14, SurfaceRole.listRow,
            winActions.isMaximized ? "Restore" : "Maximize")
            .hitTestRole(HitTestRole.maximizeButton);
        Widget closeBtn = winActions.softClose
            ? SoftCloseButton(winActions.onClose, winActions.anims, winActions.closeHovered,
                28f, 14f, winActions.closeAnimKey, "Close")
            : VectorIconButton(&iconWinClose, winActions.onClose, ButtonVariant.plain,
                winActions.onClose is null, 34, 14, SurfaceRole.windowCloseHover, "Close");
        closeBtn = closeBtn.hitTestRole(HitTestRole.closeButton);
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
        .hitTestRole(HitTestRole.minimizeButton);
    auto maxBtn = VectorIconButton(isMaximized ? &iconWinRestore : &iconWinMaximize,
        onMaximizeRestore, ButtonVariant.plain, false, btnW, 12, SurfaceRole.listRow,
        isMaximized ? "Restore" : "Maximize")
        .width(btnW).height(btnH).margin(0)
        .hitTestRole(HitTestRole.maximizeButton);
    auto closeBtn = VectorIconButton(&iconWinClose, onClose, ButtonVariant.plain,
        false, btnW, 12, SurfaceRole.windowCloseHover, "Close")
        .width(btnW).height(btnH).margin(0)
        .hitTestRole(HitTestRole.closeButton);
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
