/// Conjoined N-button toggle group with outer border, configurable padding, dividers, and animated active state.
module dui.segmented_group;

import dew;
import dui.anim;
import dui.components;
import dui.state;
import dui.theme;
import dui.theme_paint;

struct SegmentItem
{
    string label;
    const(IconGlyph)* icon;
    bool keepText = true;
}

struct SegmentedGroupStyle
{
    bool showOuterBorder = true;
    bool showDividers = true;
    float outerPadding = 2f;
    float itemPaddingX = 9f;
    float itemPaddingY = 4f;
    float height = 28f;
    float iconSize = 14f;
}

private ClickHandler makeSegmentClick(void delegate(size_t) @safe onSelect, size_t idx) @safe
{
    return () @safe {
        if (onSelect !is null)
            onSelect(idx);
    };
}

/// Conjoined N-button mutually exclusive toggle group with dividers and animated highlight tracking.
Widget SegmentedButtonGroup(string groupId, SegmentItem[] items, size_t activeIndex,
    void delegate(size_t) @safe onSelect,
    SegmentedGroupStyle style = SegmentedGroupStyle.init,
    AnimationRegistry* anims = null) @safe
{
    if (anims !is null)
        anims.animateTo("seg:" ~ groupId, cast(float) activeIndex, 140f, cast(float) activeIndex);

    Widget[] kids;
    foreach (idx, item; items)
    {
        if (idx > 0 && style.showDividers)
            kids ~= Separator(true);

        const bool isActive = idx == activeIndex;
        Widget[] inner;
        if (item.icon !is null)
            inner ~= Icon(item.icon, style.iconSize).width(style.iconSize).height(style.iconSize);
        if (item.keepText && item.label.length)
            inner ~= Label(item.label, isActive ? LabelStyle.headline : LabelStyle.secondary);

        auto seg = HStack(inner)
            .spacing(5)
            .paddingXY(style.itemPaddingX, style.itemPaddingY)
            .height(style.height - style.outerPadding * 2)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(makeSegmentClick(onSelect, idx));

        kids ~= hintSurface(seg, isActive ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 4f);
    }

    return hintSurface(
        HStack(kids)
            .spacing(0)
            .padding(style.outerPadding)
            .height(style.height)
            .alignItems(AlignItems.Center),
        style.showOuterBorder ? SurfaceRole.muted : SurfaceRole.none,
        style.showOuterBorder,
        6f);
}
