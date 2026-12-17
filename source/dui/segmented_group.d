/// Conjoined N-button toggle group with fixed segment widths, inset outlines, dividers, and animated active state.
module dui.segmented_group;

import dew;
import dui.anim;
import dui.components;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max;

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
    bool uniformWidth = true;
    float minSegmentWidth = 0f;
    float segmentGap = 3f;
    float outerPadding = 3f;
    float itemPaddingX = 9f;
    float itemPaddingY = 4f;
    float height = 28f;
    float iconSize = 14f;
    float fontSize = 12.5f;
}

private ClickHandler makeSegmentClick(void delegate(size_t) @safe onSelect, size_t idx) @safe
{
    return () @safe {
        if (onSelect !is null)
            onSelect(idx);
    };
}

private float measureSegmentFixedWidth(const ref SegmentItem item, const ref SegmentedGroupStyle style) @safe nothrow
{
    // Always measure with bold font weight so switching active state never causes layout reflow.
    float w = style.itemPaddingX * 2f + 4f;
    if (item.icon !is null)
        w += style.iconSize;
    if (item.keepText && item.label.length)
    {
        if (item.icon !is null)
            w += 5f;
        w += measureText(item.label, style.fontSize, true);
    }
    return max(style.minSegmentWidth, w);
}

/// Conjoined N-button mutually exclusive toggle group with fixed-width cells and zero border overlap.
Widget SegmentedButtonGroup(string groupId, SegmentItem[] items, size_t activeIndex,
    void delegate(size_t) @safe onSelect,
    SegmentedGroupStyle style = SegmentedGroupStyle.init,
    AnimationRegistry* anims = null) @safe
{
    if (anims !is null)
        anims.animateTo("seg:" ~ groupId, cast(float) activeIndex, 140f, cast(float) activeIndex);

    float[] widths;
    widths.length = items.length;
    float maxSegW = style.minSegmentWidth;
    foreach (idx, ref item; items)
    {
        widths[idx] = measureSegmentFixedWidth(item, style);
        if (widths[idx] > maxSegW)
            maxSegW = widths[idx];
    }

    const innerH = max(18f, style.height - style.outerPadding * 2f);
    const sepH = max(10f, innerH - 6f);

    Widget[] kids;
    foreach (idx, item; items)
    {
        if (idx > 0 && style.showDividers)
            kids ~= hintSurface(Container().width(1).height(sepH), SurfaceRole.divider);

        const bool isActive = idx == activeIndex;
        const float segW = style.uniformWidth ? maxSegW : widths[idx];

        Widget[] inner;
        if (item.icon !is null)
            inner ~= Icon(item.icon, style.iconSize).width(style.iconSize).height(style.iconSize);
        if (item.keepText && item.label.length)
        {
            auto txt = Text(item.label)
                .fontSize(style.fontSize)
                .bold(isActive);
            inner ~= hintLabel(txt, isActive ? LabelStyle.headline : LabelStyle.secondary);
        }

        auto seg = HStack(inner)
            .spacing(5)
            .paddingXY(4, style.itemPaddingY)
            .width(segW)
            .height(innerH)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(makeSegmentClick(onSelect, idx));

        hintSurface(seg, isActive ? SurfaceRole.tabActive : SurfaceRole.listRow, false, 4f);
        if (isActive)
        {
            // Subtle layered border inside active cell so focus/hover never bleeds into neighbors
            hintBorders(seg, [
                BorderLayer.solid(ColorRgba(128, 128, 142, 72), 1f, 0f),
                BorderLayer.gradient(ColorRgba(255, 255, 255, 42), ColorRgba(255, 255, 255, 0), 1f, 90f, 1f),
            ]);
        }
        // Inset focus outline (-0.5px) guarantees focus ring stays strictly inside the segment cell
        hintFocusOutlineOffset(seg, -0.5f);
        kids ~= seg;
    }

    return hintSurface(
        HStack(kids)
            .spacing(style.segmentGap)
            .padding(style.outerPadding)
            .height(style.height)
            .alignItems(AlignItems.Center),
        style.showOuterBorder ? SurfaceRole.muted : SurfaceRole.none,
        style.showOuterBorder,
        6f);
}

unittest
{
    import dew.layout : layoutTree;
    import dui.icons_lucide : lucideTextAlignStart, lucideFileText, lucidePaintbrush;

    auto items = [
        SegmentItem("Plain", lucideTextAlignStart(), true),
        SegmentItem("Doc", lucideFileText(), true),
        SegmentItem("Canvas", lucidePaintbrush(), true),
    ];

    float[3] widthsA;
    float[3] widthsB;
    float totalA, totalB;

    void measureActive(size_t act, out float[3] segW, out float totalW, out float[3] segX)
    {
        UiBuilder b;
        ThemePaintHints hints;
        beginUi(b);
        beginPaintHints(hints);
        scope (exit)
        {
            endPaintHints();
            endUi();
        }
        auto g = SegmentedButtonGroup("test-mode", items, act, null);
        layoutTree(b.store, g.id, 600, 40);
        totalW = b.store[g.id].w;
        size_t si = 0;
        for (auto c = b.store[g.id].firstChild; c.valid; c = b.store[c].nextSibling)
        {
            if (b.store[c].kind == NodeKind.HStack && si < 3)
            {
                segW[si] = b.store[c].w;
                segX[si] = b.store[c].x;
                si++;
            }
        }
        assert(si == 3);

        // Verify inset focus outline stays inside segment bounds when focused
        DisplayList list;
        auto firstSeg = b.store[g.id].firstChild;
        paintThemedTree(b.store, g.id, list, Theme.dark().tokens, hints, PaintInteractionState(firstSeg, NodeId.init, NodeId.init));
        foreach (ref cmd; list.cmds)
        {
            if (cmd.op == DrawOp.StrokeRect && cmd.color.r == Theme.dark().tokens.colors.focusRing.r
                && cmd.color.b == Theme.dark().tokens.colors.focusRing.b)
            {
                // Focus ring on segment 0 must not reach segment 1's x!
                assert(cmd.x + cmd.w <= segX[1] + 0.01f);
            }
        }
    }

    float[3] xA, xB;
    measureActive(0, widthsA, totalA, xA);
    measureActive(2, widthsB, totalB, xB);
    assert(widthsA[0] == widthsB[0] && widthsA[1] == widthsB[1] && widthsA[2] == widthsB[2]);
    assert(widthsA[0] == widthsA[1] && widthsA[1] == widthsA[2]);
    assert(totalA == totalB);
}
