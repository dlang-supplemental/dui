/// Selection controls: `ComboBox`, `SelectBox`, `SegmentedControl`, `SegmentedButtonGroup`, `CompoundModeToggle`, `ModeToggleSlider`, `ModeThroggle`, `Chip`, `TagCloud`.
module dui.controls.select;

import dew;
import dew.layout : measureText;
import dui.anim : AnimationRegistry;
import dui.controls.button : StyledButton;
import dui.display.text : Label;
import dui.icons_lucide : lucideCheck, lucideChevronDown, lucideX;
import dui.layout.stack : Separator;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max;

private ClickHandler makeSelectHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted { *statePtr = idx; };
}

private ClickHandler makeComboSelectHandler(State!size_t* statePtr, State!bool* openPtr, size_t idx) @trusted
{
    return () @trusted {
        *statePtr = idx;
        *openPtr = false;
    };
}

/// Horizontal segmented control bound to `State!size_t`.
Widget SegmentedControl(const(char)[][] options, ref State!size_t selectedIndex) @trusted
{
    Widget[] buttons;
    buttons.reserve(options.length);
    auto ptr = &selectedIndex;
    foreach (idx, label; options)
    {
        const active = selectedIndex.value == idx;
        buttons ~= StyledButton(label, ButtonVariant.segmented, makeSelectHandler(ptr, idx), false, active);
    }
    return hintSurface(
        HStack(buttons).spacing(4).padding(4).alignItems(AlignItems.Center),
        SurfaceRole.muted, true);
}

/// Dropdown select / combo box (replaces `ComboBox`).
Widget ComboBox(const(char)[][] options, ref State!size_t selectedIndex, ref State!bool open,
    const(char)[] placeholder = "Select...") @trusted
{
    const(char)[] currentLabel = (selectedIndex.value < options.length)
        ? options[selectedIndex.value]
        : placeholder;
    auto trigger = StyledButton(currentLabel ~ (open.value ? " ^" : " v"),
        ButtonVariant.bordered, () { open = !open.value; })
        .width(Length.percent(100));

    if (!open.value)
        return VStack(trigger).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    Widget[] menuRows;
    menuRows.reserve(options.length);
    auto idxPtr = &selectedIndex;
    auto openPtr = &open;
    foreach (idx, opt; options)
    {
        const isSel = selectedIndex.value == idx;
        menuRows ~= StyledButton(opt, ButtonVariant.plain, makeComboSelectHandler(idxPtr, openPtr, idx), false, isSel)
            .width(Length.percent(100));
    }

    auto dropdown = hintSurface(
        VStack(menuRows).spacing(2).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.popover, true);

    return VStack(trigger, dropdown)
        .spacing(4)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

private ClickHandler makeSelectBoxPick(State!bool* openPtr, void delegate(size_t) @safe onSelect, size_t idx) @trusted
{
    return () @trusted {
        if (openPtr !is null)
            *openPtr = false;
        if (onSelect !is null)
            onSelect(idx);
    };
}

/// Vector-icon dropdown `<select>` control with checkmark on the active item.
Widget SelectBox(const(char)[][] options, size_t selectedIndex, ref State!bool open,
    void delegate(size_t) @safe onSelect, const(char)[] placeholder = "Select...") @trusted
{
    const(char)[] currentLabel = (selectedIndex < options.length) ? options[selectedIndex] : placeholder;
    auto openPtr = &open;

    auto trigger = hintSurface(
        HStack(
            Label(currentLabel, LabelStyle.body).flexGrow(1),
            Icon(lucideChevronDown(), 14).width(14).height(14)
        )
            .spacing(8)
            .paddingXY(10, 5)
            .height(28)
            .width(Length.percent(100))
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @trusted { openPtr.value = !openPtr.value; }),
        SurfaceRole.tabActive,
        true,
        6f);

    if (!open.value)
        return VStack(trigger).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    Widget[] menuRows;
    menuRows.reserve(options.length);
    foreach (idx, opt; options)
    {
        const isSel = selectedIndex == idx;
        auto row = hintSurface(
            HStack(
                isSel
                    ? Icon(lucideCheck(), 13).width(13).height(13)
                    : Container().width(13).height(13),
                Label(opt, isSel ? LabelStyle.headline : LabelStyle.body).flexGrow(1)
            )
                .spacing(6)
                .paddingXY(8, 5)
                .width(Length.percent(100))
                .alignItems(AlignItems.Center)
                .focusable(true)
                .touchFriendly(true)
                .cursor(CursorShape.Pointer)
                .onClick(makeSelectBoxPick(openPtr, onSelect, idx)),
            isSel ? SurfaceRole.listRowSelected : SurfaceRole.listRow,
            false,
            4f);
        menuRows ~= row;
    }

    auto dropdown = hintSurface(
        VStack(menuRows).spacing(2).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.popover, true);

    return VStack(trigger, dropdown)
        .spacing(4)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

/// Interactive tag or filter chip with optional remove button.
Widget Chip(const(char)[] label, bool selected = false,
    ClickHandler onClick = null, ClickHandler onRemove = null) @safe
{
    Widget[] kids;
    auto lbl = Label(label, selected ? LabelStyle.headline : LabelStyle.secondary);
    if (selected)
        hintSurface(lbl, SurfaceRole.badgeAccent);
    kids ~= lbl;

    if (onRemove !is null)
    {
        auto xIcon = Icon(lucideX(), 11).width(11).height(11);
        if (selected)
            hintSurface(xIcon, SurfaceRole.badgeAccent);
        auto remBtn = hintSurface(
            HStack(xIcon)
                .width(16)
                .height(16)
                .alignItems(AlignItems.Center)
                .justifyContent(JustifyContent.Center)
                .focusable(true)
                .cursor(CursorShape.Pointer)
                .onClick(onRemove),
            SurfaceRole.listRow, false, 8f);
        kids ~= remBtn;
    }

    auto box = HStack(kids)
        .spacing(5)
        .paddingXY(10, 4)
        .height(24)
        .alignItems(AlignItems.Center);
    if (onClick !is null)
        box = box.focusable(true).touchFriendly(true).cursor(CursorShape.Pointer).onClick(onClick);
    return hintSurface(box, selected ? SurfaceRole.badgeAccent : SurfaceRole.badgeOutline, !selected, 12f);
}

/// One entry in a `TagCloud`.
struct TagCloudItem
{
    string label;
    /// Optional trailing count, shown as "(n)". Use a negative value to hide it.
    long count = -1;
    bool selected = false;
    /// Optional anchor id placed on the chip (for scroll-to targets).
    string anchor;
}

/// Wrapping cloud of clickable tag chips, for tag-based sections and filters.
/// `onPick` receives the index of the clicked tag (may be null for a read-only cloud).
Widget TagCloud(TagCloudItem[] items, void delegate(size_t index) @safe onPick = null,
    float gap = 6f) @trusted
{
    Widget[] chips;
    foreach (i, it; items)
    {
        const idx = i;
        string text = it.label;
        if (it.count >= 0)
        {
            import std.conv : to;
            text ~= " (" ~ it.count.to!string ~ ")";
        }
        ClickHandler click = null;
        if (onPick !is null)
            click = makeSegmentClick(onPick, i);
        auto chip = Chip(text, it.selected, click);
        if (it.anchor.length)
            chip = chip.anchorId(it.anchor);
        chips ~= chip;
    }
    return HStack(chips).spacing(gap).alignItems(AlignItems.Center)
        .flexWrap(FlexWrap.Wrap).width(Length.percent(100));
}

unittest
{
    TagCloudItem[] tags = [
        TagCloudItem("alpha", 1, false),
        TagCloudItem("beta", 2, true),
        TagCloudItem("gamma", 3, false),
    ];
    size_t picked = 99;
    UiBuilder tb;
    beginUi(tb);
    scope (exit)
        endUi();
    auto tc = TagCloud(tags, (size_t idx) @safe { picked = idx; });
    size_t count = 0;
    for (auto c = tb.store[tc.id].firstChild; c.valid; c = tb.store[c].nextSibling)
    {
        assert(tb.store[c].onClick !is null);
        tb.store[c].onClick();
        assert(picked == count, "TagCloud chip click should pass its own index, not the last loop index");
        count++;
    }
    assert(count == 3);
}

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

/// Compound N-way mode toggle style (single rounded container with internal 1px dividers, no inner button borders).
struct CompoundToggleStyle
{
    bool uniformWidth = false;
    float minSegmentWidth = 0f;
    float itemPaddingX = 12f;
    float itemPaddingY = 4f;
    float height = 30f;
    float iconSize = 14f;
    float fontSize = 12.5f;
    float cornerRadius = 6f;
}

private float measureCompoundSegmentWidth(const ref SegmentItem item, const ref CompoundToggleStyle style) @safe nothrow
{
    float w = style.itemPaddingX * 2f + 2f;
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

/// Compound N-way mode toggle: single rounded outer container with 1px vertical divider lines and zero inner button borders.
Widget CompoundModeToggle(string groupId, const(SegmentItem)[] items, size_t activeIndex,
    void delegate(size_t) @safe onSelect,
    CompoundToggleStyle style = CompoundToggleStyle.init) @safe
{
    float[] widths;
    widths.length = items.length;
    float maxSegW = style.minSegmentWidth;
    foreach (idx, ref item; items)
    {
        widths[idx] = measureCompoundSegmentWidth(item, style);
        if (widths[idx] > maxSegW)
            maxSegW = widths[idx];
    }

    const innerH = max(20f, style.height - 2f);
    Widget[] kids;
    foreach (idx, item; items)
    {
        if (idx > 0)
            kids ~= Separator(true);

        const bool isActive = idx == activeIndex;
        const float segW = style.uniformWidth ? maxSegW : widths[idx];

        Widget[] inner;
        if (item.icon !is null)
        {
            auto ic = Icon(item.icon, style.iconSize).width(style.iconSize).height(style.iconSize);
            if (isActive)
                ic = hintSurface(ic, SurfaceRole.badgeAccent);
            inner ~= ic;
        }
        if (item.keepText && item.label.length)
        {
            auto txt = Text(item.label)
                .fontSize(style.fontSize)
                .bold(isActive);
            hintLabel(txt, isActive ? LabelStyle.headline : LabelStyle.secondary);
            if (isActive)
                hintSurface(txt, SurfaceRole.badgeAccent);
            inner ~= txt;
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

        hintSurface(seg, isActive ? SurfaceRole.badgeAccent : SurfaceRole.listRow, false, 4f);
        hintFocusOutlineOffset(seg, -0.5f);
        kids ~= seg;
    }

    return hintSurface(
        HStack(kids)
            .spacing(0)
            .padding(1)
            .height(style.height)
            .clipContent(true)
            .alignItems(AlignItems.Center),
        SurfaceRole.muted,
        true,
        style.cornerRadius);
}

/// Convenience overload for `CompoundModeToggle` taking plain text labels.
Widget CompoundModeToggle(string groupId, const(char)[][] labels, size_t activeIndex,
    void delegate(size_t) @safe onSelect,
    CompoundToggleStyle style = CompoundToggleStyle.init) @safe
{
    SegmentItem[] items;
    items.length = labels.length;
    foreach (i, lbl; labels)
        items[i] = SegmentItem(lbl.idup, null, true);
    return CompoundModeToggle(groupId, items, activeIndex, onSelect, style);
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

    // CompoundModeToggle: single rounded outer container with 1px divider lines between segments
    UiBuilder cb;
    ThemePaintHints chints;
    beginUi(cb);
    beginPaintHints(chints);
    scope (exit)
    {
        endPaintHints();
        endUi();
    }
    size_t picked = 99;
    auto comp = CompoundModeToggle("test-comp", ["Alpha", "Beta", "Gamma"], 1, (size_t idx) @safe {
        picked = idx;
    });
    layoutTree(cb.store, comp.id, 600, 40);
    size_t segCount, divCount;
    for (auto c = cb.store[comp.id].firstChild; c.valid; c = cb.store[c].nextSibling)
    {
        if (cb.store[c].kind == NodeKind.HStack)
        {
            segCount++;
            if (segCount == 3 && cb.store[c].onClick !is null)
                cb.store[c].onClick();
        }
        else if (cb.store[c].kind == NodeKind.Container && cb.store[c].w == 1f)
            divCount++;
    }
    assert(segCount == 3);
    assert(divCount == 2);
    assert(picked == 2);
}

/// Two-mode pill slider toggle (`leftLabel` <-> `rightLabel`) with animated sliding thumb.
Widget ModeToggleSlider(string toggleId,
    string leftLabel, const(IconGlyph)* leftIcon,
    string rightLabel, const(IconGlyph)* rightIcon,
    bool isRightActive, void delegate(bool) @safe onToggle,
    AnimationRegistry* anims = null) @safe
{
    return ModeThroggle(
        toggleId,
        [
            ModeOption(leftLabel, leftIcon),
            ModeOption(rightLabel, rightIcon),
        ],
        isRightActive ? 1 : 0,
        (size_t idx) @safe {
            if (onToggle !is null)
                onToggle(idx == 1);
        },
        anims);
}

/// Option descriptor for an N-way `ModeThroggle` segmented slider control.
struct ModeOption
{
    string label;
    const(IconGlyph)* icon;
}

private float measureModePillWidth(const(ModeOption)[] options) @safe nothrow
{
    float best = 66f;
    foreach (ref opt; options)
    {
        float w = 18f;
        if (opt.icon !is null)
            w += 17f;
        if (opt.label.length)
            w += measureText(opt.label, 12.0f, true);
        if (w > best)
            best = w;
    }
    return best;
}

/// N-way rounded pill slider-throggle switching among named modes (e.g. Classic | Grid | Canvas).
Widget ModeThroggle(string toggleId, const(ModeOption)[] options, size_t activeIndex,
    void delegate(size_t) @safe onSelect, AnimationRegistry* anims = null) @safe
{
    const animKey = "throggle:" ~ toggleId;
    if (anims !is null)
        anims.animateTo(animKey, cast(float) activeIndex, 175f, cast(float) activeIndex);

    ClickHandler makePick(size_t idx) @safe nothrow
    {
        return () @safe {
            if (onSelect !is null)
                onSelect(idx);
        };
    }

    const float outerPad = 3f;
    const float gap = 2f;
    const float segW = measureModePillWidth(options);
    const size_t optCount = options.length;
    const float clampedIdx = optCount ? (activeIndex < optCount ? cast(float) activeIndex : cast(float)(optCount - 1)) : 0f;

    Widget[] pills;
    pills.length = options.length;
    foreach (i, ref opt; options)
    {
        const active = i == activeIndex;
        Widget[] kids;
        if (opt.icon !is null)
            kids ~= Icon(opt.icon, 13).width(13).height(13);
        kids ~= hintLabel(
            Text(opt.label).fontSize(12.0f).bold(active),
            active ? LabelStyle.headline : LabelStyle.secondary);

        auto pill = HStack(kids)
            .spacing(4)
            .paddingXY(6, 3)
            .width(segW)
            .height(22)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(makePick(i));
        hintSurface(pill, SurfaceRole.tabInactive, false, 11f);
        hintFocusOutlineOffset(pill, -0.5f);
        pills[i] = pill;
    }

    auto track = HStack(pills)
        .spacing(gap)
        .padding(outerPad)
        .height(28)
        .alignItems(AlignItems.Center);

    hintSurface(track, SurfaceRole.muted, true, 14f);
    if (optCount > 0)
    {
        hintCustomPaint(track, (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe {
            float pos = clampedIdx;
            if (anims !is null)
                pos = anims.get(animKey, clampedIdx);
            if (pos < 0f) pos = 0f;
            const maxPos = cast(float)(optCount - 1);
            if (pos > maxPos) pos = maxPos;

            const thumbX = x + outerPad + pos * (segW + gap);
            const thumbY = y + outerPad;
            const thumbW = segW;
            const thumbH = max(16f, h - outerPad * 2f);
            const r = thumbH * 0.5f;
            list.fillRoundedRect(thumbX, thumbY, thumbW, thumbH, r, tokens.colors.controlBackground);
            list.strokeBorders(thumbX, thumbY, thumbW, thumbH, r, [
                BorderLayer.solid(tokens.colors.controlBorder, 1f, 0f),
                BorderLayer.gradient(ColorRgba(255, 255, 255, 48), ColorRgba(255, 255, 255, 0), 1f, 90f, 1f),
            ]);
        });
    }
    return track;
}

unittest
{
    import dew.layout : layoutTree;
    import dui.icons_lucide : lucideLayoutGrid, lucideLayers, lucideList;

    size_t picked = 99;
    AnimationRegistry anims;
    UiBuilder b;
    ThemePaintHints hints;
    beginUi(b);
    beginPaintHints(hints);
    scope (exit)
    {
        endPaintHints();
        endUi();
    }

    auto opts = [
        ModeOption("Classic", lucideList()),
        ModeOption("Grid", lucideLayoutGrid()),
        ModeOption("Canvas", lucideLayers()),
    ];
    anims.setImmediate("throggle:ws", 0f);
    auto w = ModeThroggle("ws", opts, 2, (size_t idx) @safe { picked = idx; }, &anims);
    auto first = b.store[w.id].firstChild;
    assert(first.valid);
    assert(b.store[first].onClick !is null);
    b.store[first].onClick();
    assert(picked == 0);

    // Uniform segment widths and animated sliding thumb target
    layoutTree(b.store, w.id, 400, 32);
    auto second = b.store[first].nextSibling;
    assert(second.valid);
    assert(b.store[first].w == b.store[second].w);
    assert(anims.hasActive());

    DisplayList list;
    paintThemedTree(b.store, w.id, list, Theme.dark().tokens, hints);
    bool drewThumb;
    foreach (ref cmd; list.cmds)
    {
        if (cmd.op == DrawOp.FillRoundedRect && cmd.w == b.store[first].w)
            drewThumb = true;
    }
    assert(drewThumb);
}
