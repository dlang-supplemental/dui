/// Conjoined split button: primary action on the left + vertical ⋮ dropdown menu trigger on the right.
module dui.split_button;

import dew;
import dui.components;
import dui.icons_lucide;
import dui.theme;
import dui.theme_paint;

struct SplitMenuAction
{
    string label;
    const(IconGlyph)* icon;
    ClickHandler onClick;
    bool destructive;
    bool separator;
}

/// Primary icon+label button conjoined with a vertical `⋮` dropdown button sharing one crisp border.
Widget SplitButton(const(IconGlyph)* primaryIcon, const(char)[] primaryLabel,
    ClickHandler onPrimary, ClickHandler onOpenMenu,
    ButtonVariant variant = ButtonVariant.bordered, bool menuOpen = false) @safe
{
    auto leftKids = primaryIcon !is null
        ? [Icon(primaryIcon, 14).width(14).height(14), Label(primaryLabel, LabelStyle.secondary)]
        : [Label(primaryLabel, LabelStyle.secondary)];
    auto leftBtn = hintSurface(
        HStack(leftKids)
            .spacing(5)
            .paddingXY(9, 4)
            .height(26)
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(onPrimary),
        SurfaceRole.listRow, false, 4f);

    auto rightBtn = hintSurface(
        HStack(Icon(lucideEllipsisVertical(), 14).width(14).height(14))
            .paddingXY(6, 4)
            .height(26)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(onOpenMenu),
        menuOpen ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 4f);

    auto outerRole = variant == ButtonVariant.accent ? SurfaceRole.badgeAccent : SurfaceRole.tabActive;
    return hintSurface(
        HStack(leftBtn, Separator(true), rightBtn)
            .spacing(0)
            .padding(1)
            .height(28)
            .alignItems(AlignItems.Center),
        outerRole, true, 6f);
}

/// Build a scrollable dropdown menu widget for `SplitMenuAction[]` (used inside `OverlayManager`).
Widget buildSplitDropdownMenu(SplitMenuAction[] items, void delegate() @safe onClose) @safe
{
    Widget[] rows;
    foreach (item; items)
    {
        if (item.separator)
        {
            rows ~= Separator(false);
            continue;
        }
        auto cb = makeDropdownItemHandler(item.onClick, onClose);
        if (item.icon !is null)
        {
            rows ~= hintSurface(
                HStack(
                    Icon(item.icon, 14).width(14).height(14),
                    Label(item.label, LabelStyle.secondary)
                )
                .spacing(8)
                .paddingXY(8, 6)
                .width(Length.percent(100))
                .height(28)
                .alignItems(AlignItems.Center)
                .focusable(true)
                .touchFriendly(true)
                .cursor(CursorShape.Pointer)
                .onClick(cb),
                SurfaceRole.listRow, false, 4f);
        }
        else
        {
            rows ~= StyledButton(item.label, item.destructive ? ButtonVariant.destructive : ButtonVariant.plain, cb)
                .width(Length.percent(100));
        }
    }
    return ScrollView(rows)
        .spacing(2)
        .padding(4)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

private ClickHandler makeDropdownItemHandler(ClickHandler act, void delegate() @safe onClose) @safe
{
    return () @safe {
        if (onClose !is null)
            onClose();
        if (act !is null)
            act();
    };
}
