/// Breadcrumb trail and back/forward navigation header (`Breadcrumb`, `BreadcrumbBar`).
module dui.navigation.breadcrumb;

import dew;
import dui.controls.button : StyledButton, VectorIconButton;
import dui.display.text : Label, VectorIcon;
import dui.theme : ButtonVariant, LabelStyle;
import dui.theme_paint : SurfaceRole, hintSurface;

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
    Widget[] items;
    foreach (idx, crumb; crumbs)
    {
        if (idx > 0)
            items ~= VectorIcon(&iconChevronRight, 13);
        if (idx + 1 == crumbs.length)
            items ~= Label(crumb, LabelStyle.headline);
        else
            items ~= StyledButton(crumb, ButtonVariant.plain, makeBreadcrumbHandler(onSelect, idx))
                .height(24).paddingXY(6, 2);
    }
    return HStack(items).spacing(4).alignItems(AlignItems.Center);
}

/// Standard page navigation header bar: Back arrow button + optional Forward + clickable breadcrumb trail.
Widget BreadcrumbBar(const(char)[][] crumbs, void delegate(size_t) @safe onSelect,
    ClickHandler onBack, bool canBack, ClickHandler onForward = null, bool canForward = false) @safe
{
    Widget[] items;
    items ~= VectorIconButton(&iconBack, onBack, ButtonVariant.bordered, !canBack, 26, 14);
    if (canForward && onForward !is null)
        items ~= VectorIconButton(&iconForward, onForward, ButtonVariant.plain, false, 26, 14);
    items ~= Breadcrumb(crumbs, onSelect).flexGrow(1);
    return hintSurface(
        HStack(items)
            .spacing(8)
            .paddingXY(12, 6)
            .width(Length.percent(100))
            .height(36)
            .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, false);
}
