/// Selection controls: `ComboBox`, `SelectBox`, `SegmentedControl`, `SegmentedButtonGroup`, `CompoundModeToggle`, `ModeToggleSlider`, `ModeThroggle`, `Chip`, `TagCloud`.
module dui.controls.select;

import core.time : MonoTime;
import dew;
import dew.layout : measureText;
import dui.anim : AnimationRegistry, RectSpring;
import dui.controls.button : StyledButton;
import dui.display.text : Label;
import dui.icons_lucide : lucideCheck, lucideChevronDown, lucideX;
import dui.layout.stack : Separator;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max;
import std.math : ceil;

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

private struct SegSpringEntry
{
    RectSpring indicator;
    MonoTime lastTick;
    bool hasTick;
}

private SegSpringEntry[size_t] gSegSprings;

private bool sampleSegSpring(size_t key, float targetX, float targetW, out float pos, out float span) @trusted nothrow
{
    const now = MonoTime.currTime;
    if (auto p = key in gSegSprings)
    {
        p.indicator.setTarget(targetX, targetW);
        bool active = p.indicator.active();
        if (active)
        {
            float dt = 1.0f / 60.0f;
            if (p.hasTick)
            {
                const usecs = (now - p.lastTick).total!"usecs";
                dt = usecs > 0 ? cast(float) usecs / 1_000_000.0f : 0.0f;
            }
            p.lastTick = now;
            p.hasTick = true;
            active = p.indicator.step(dt);
        }
        else
        {
            p.hasTick = false;
        }
        pos = p.indicator.start();
        span = p.indicator.span();
        return active;
    }
    SegSpringEntry entry;
    entry.indicator.snap(targetX, targetW);
    gSegSprings[key] = entry;
    pos = targetX;
    span = targetW;
    return false;
}

/// Horizontal segmented control bound to `State!size_t` with a spring-gliding active pill indicator.
Widget SegmentedControl(const(char)[][] options, ref State!size_t selectedIndex) @trusted
{
    if (!options.length)
        return Container().height(0);

    enum float outerPad = 3.0f;
    enum float segGap = 4.0f;
    enum float segH = 26.0f;

    float[] widths;
    widths.length = options.length;
    float[] xOffsets;
    xOffsets.length = options.length;
    float curX = outerPad;
    foreach (idx, label; options)
    {
        const float tw = ceil(measureText(label, 13, false));
        const float sw = max(56.0f, tw + 28.0f);
        widths[idx] = sw;
        xOffsets[idx] = curX;
        curX += sw + (idx + 1 < options.length ? segGap : 0f);
    }

    const size_t sel = selectedIndex.value < options.length ? selectedIndex.value : 0;
    float pillX = xOffsets[sel];
    float pillW = widths[sel];
    const bool springActive = sampleSegSpring(cast(size_t) &selectedIndex, pillX, pillW, pillX, pillW);

    Widget[] buttons;
    buttons.reserve(options.length);
    auto ptr = &selectedIndex;
    foreach (idx, label; options)
    {
        auto btn = StyledButton(label, ButtonVariant.plain, makeSelectHandler(ptr, idx), false, false)
            .width(widths[idx])
            .minWidth(widths[idx])
            .height(segH)
            .paddingXY(8, 0)
            .marginTop(0)
            .marginBottom(0);
        btn = hintCenteredText(btn, true);
        buttons ~= btn;
    }

    auto row = HStack(buttons).spacing(segGap).padding(outerPad).height(segH + outerPad * 2f)
        .alignItems(AlignItems.Center);
    row = hintSurface(row, SurfaceRole.muted, true);
    row = hintCustomPaint(row, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe
    {
        const c = tokens.colors;
        const float pillRad = tokens.interaction.pillButtons
            ? (h - outerPad * 2f) * 0.5f
            : max(4.0f, tokens.metrics.radiusControl - 1.0f);
        if (options.length > 1)
        {
            foreach (idx; 0 .. options.length - 1)
            {
                const float dx = x + xOffsets[idx] + widths[idx] + segGap * 0.5f;
                const bool nearSel = (idx == sel || idx + 1 == sel);
                if (!nearSel)
                    list.line(dx, y + 8f, dx, y + h - 8f, 1.0f, c.separator);
            }
        }
        list.fillRoundedRect(x + pillX, y + outerPad, pillW, max(4.0f, h - outerPad * 2f),
            pillRad, c.controlBackground);
        const trackBorder = chromaButtonBorder(c.controlBorder, tokens.chroma);
        if (trackBorder != c.controlBorder)
            list.strokeRect(x, y, w, h, trackBorder, 1.0f, tokens.metrics.radiusControl);
        list.strokeRoundedRect(x + pillX, y + outerPad, pillW, max(4.0f, h - outerPad * 2f),
            pillRad, trackBorder, 1.0f);
    });
    if (springActive)
        row = hintLiveAnimation(row);
    return row;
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
                Label(opt, LabelStyle.body).flexGrow(1)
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
    auto lbl = Label(label, LabelStyle.secondary);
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

    // Unselected chips use 12px regular; selected chips use 13px bold headline.
    // Reserve the larger footprint so a series of chips does not reflow on pick.
    float minW = ceil(max(measureText(label, 12, false), measureText(label, 13, true))) + 20;
    if (onRemove !is null)
        minW += 5 + 16;
    auto box = HStack(kids)
        .spacing(5)
        .paddingXY(10, 4)
        .height(24)
        .minWidth(minW)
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

unittest
{
    import dew.layout : layoutTree;
    import std.math : abs;

    UiBuilder ui;
    ThemePaintHints hints;
    beginUi(ui);
    beginPaintHints(hints);
    scope (exit)
    {
        endPaintHints();
        endUi();
    }
    auto off = Chip("alpha-tag", false);
    auto on = Chip("alpha-tag", true);
    layoutTree(ui.store, off.id, 400, 40);
    const offW = ui.store[off.id].w;
    layoutTree(ui.store, on.id, 400, 40);
    assert(abs(offW - ui.store[on.id].w) < 0.01f);
}

struct SegmentItem
{
    string label;
    const(IconGlyph)* icon;
    bool keepText = true;
}

/// Corner styling variation for compound and segmented button groups.
enum ButtonGroupCorners : ubyte
{
    /// Outer ends rounded (left 2 corners on first item, right 2 on last; inner items square).
    roundedEnds,
    /// All options use crisp square corners (0px radius) for uniform, easy-to-reason-about geometry.
    square,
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
    ButtonGroupCorners corners = ButtonGroupCorners.roundedEnds;
    float maxWidth = 0f;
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

/// Conjoined N-button mutually exclusive toggle group with fixed-width cells, wrapping, and preserved corner geometry.
Widget SegmentedButtonGroup(string groupId, SegmentItem[] items, size_t activeIndex,
    void delegate(size_t) @safe onSelect,
    SegmentedGroupStyle style = SegmentedGroupStyle.init,
    AnimationRegistry* anims = null) @safe
{
    if (!items.length)
        return Container().height(0);
    if (anims !is null)
        anims.animateTo("seg:" ~ groupId, cast(float) activeIndex, 140f, cast(float) activeIndex);

    // Delegate to CompoundModeToggle-style geometry so corners, wrapping, and fixed segment sizes stay consistent.
    CompoundToggleStyle cs;
    cs.uniformWidth = style.uniformWidth;
    cs.minSegmentWidth = style.minSegmentWidth;
    cs.itemPaddingX = style.itemPaddingX;
    cs.itemPaddingY = style.itemPaddingY;
    cs.height = style.height;
    cs.iconSize = style.iconSize;
    cs.fontSize = style.fontSize;
    cs.cornerRadius = style.corners == ButtonGroupCorners.square ? 0f : 6f;
    cs.corners = style.corners;
    cs.maxWidth = style.maxWidth;
    cs.showOuterBorder = style.showOuterBorder;
    cs.showDividers = style.showDividers;
    cs.accentActiveFill = false;
    return CompoundModeToggle(groupId, items, activeIndex, onSelect, cs);
}

/// Compound N-way mode toggle style (single container with 1px dividers, wrapping, and corner-geometry variation).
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
    /// Corner variation: `roundedEnds` (left-2 on first, right-2 on last) or `square` (all 0px corners).
    ButtonGroupCorners corners = ButtonGroupCorners.roundedEnds;
    /// When `> 0`, wraps segments cleanly into joined rows while keeping exact button sizes & group styling.
    float maxWidth = 0f;
    bool showOuterBorder = true;
    bool showDividers = true;
    /// When true, selected cell uses the tinted accent fill; when false, uses subtle selected surface + edge light.
    bool accentActiveFill = true;
    /// Draw a subtle left inset edge-light bar inside the selected segment.
    bool showSelectedEdgeBar = false;
}

private float measureCompoundSegmentWidth(const ref SegmentItem item, const ref CompoundToggleStyle style) @safe nothrow
{
    // Always measure with bold font weight so switching active state never changes button size.
    float w = style.itemPaddingX * 2f + 2f;
    if (style.showSelectedEdgeBar)
        w += 6f;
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

/// Build a segment cell painter that fills its exact per-corner geometry without turning active items into pills.
private CustomPaintFn makeCompoundCellPainter(bool isActive, bool accentActiveFill, bool showEdgeBar,
    float rTL, float rTR, float rBR, float rBL) @safe nothrow
{
    return (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe
    {
        const c = tokens.colors;
        ColorRgba bg;
        if (isActive)
            bg = accentActiveFill ? tintedControlPaint(c, c.accent).bg : c.selectedContentBackground;
        else
            bg = lerpColor(c.controlBackground, c.mutedBackground, 0.45f);
        list.fillCornerRoundedRect(x, y, w, h, rTL, rTR, rBR, rBL, bg);
        if (isActive && showEdgeBar && h >= 16f && w >= 16f)
        {
            const barCol = accentActiveFill ? tintedControlPaint(c, c.accent).border : c.focusRing;
            list.fillRoundedRect(x + 5f, y + 6f, 3f, h - 12f, 1.5f, barCol);
        }
    };
}

private CustomPaintFn makeCompoundRowBorderPainter(bool showBorder,
    float rTL, float rTR, float rBR, float rBL) @safe nothrow
{
    return (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe
    {
        if (showBorder)
            list.strokeCornerRoundedRect(x, y, w, h, rTL, rTR, rBR, rBL,
                chromaButtonBorder(tokens.colors.controlBorder, tokens.chroma), 1f);
    };
}

/// Compound N-way mode toggle: cohesive bordered container with visible inactive fills, 1px dividers,
/// preserved corner geometry on selected options (never rounded-pill conversion), optional all-square
/// variation, and width-aware row wrapping that keeps exact segment sizes and group styling intact.
Widget CompoundModeToggle(string groupId, const(SegmentItem)[] items, size_t activeIndex,
    void delegate(size_t) @safe onSelect,
    CompoundToggleStyle style = CompoundToggleStyle.init) @safe
{
    if (!items.length)
        return Container().height(0);

    float[] widths;
    widths.length = items.length;
    float maxSegW = style.minSegmentWidth;
    foreach (idx, ref item; items)
    {
        widths[idx] = measureCompoundSegmentWidth(item, style);
        if (widths[idx] > maxSegW)
            maxSegW = widths[idx];
    }

    const float divW = style.showDividers ? 1f : 0f;
    const float borderPad = style.showOuterBorder ? 1f : 0f;
    const float innerH = max(20f, style.height - borderPad * 2f);
    const float outerR = (style.corners == ButtonGroupCorners.square || style.cornerRadius <= 0f)
        ? 0f : style.cornerRadius;
    const float innerR = max(0f, outerR - borderPad);

    // Partition segments greedily into rows when maxWidth > 0; sizes stay 100% constant across rows.
    struct RowSlice { size_t start; size_t end; float totalW; }
    RowSlice[] rows;
    size_t curStart = 0;
    float curSegSum = 0f;
    size_t curLen = 0;
    foreach (idx; 0 .. items.length)
    {
        const float sw = style.uniformWidth ? maxSegW : widths[idx];
        const float candW = curSegSum + sw + curLen * divW + borderPad * 2f;
        if (style.maxWidth > 0f && curLen > 0 && candW > style.maxWidth)
        {
            const float rowW = curSegSum + (curLen - 1) * divW + borderPad * 2f;
            rows ~= RowSlice(curStart, idx, rowW);
            curStart = idx;
            curSegSum = sw;
            curLen = 1;
        }
        else
        {
            curSegSum += sw;
            curLen++;
        }
    }
    if (curLen > 0)
    {
        const float rowW = curSegSum + (curLen - 1) * divW + borderPad * 2f;
        rows ~= RowSlice(curStart, items.length, rowW);
    }

    float maxRowW = 0f;
    foreach (ref rs; rows)
        if (rs.totalW > maxRowW)
            maxRowW = rs.totalW;

    Widget[] rowWidgets;
    rowWidgets.length = rows.length;
    foreach (rIdx, ref rs; rows)
    {
        const bool isFirstRow = rIdx == 0;
        const bool isLastRow = rIdx + 1 == rows.length;
        const bool widerThanPrev = !isFirstRow && rs.totalW > rows[rIdx - 1].totalW + 1f;
        const bool widerThanNext = !isLastRow && rs.totalW > rows[rIdx + 1].totalW + 1f;

        const float rowTL = isFirstRow ? outerR : 0f;
        const float rowTR = (isFirstRow || widerThanPrev) ? outerR : 0f;
        const float rowBR = (isLastRow || widerThanNext) ? outerR : 0f;
        const float rowBL = isLastRow ? outerR : 0f;

        const float cellTL = isFirstRow ? innerR : 0f;
        const float cellTR = (isFirstRow || widerThanPrev) ? innerR : 0f;
        const float cellBR = (isLastRow || widerThanNext) ? innerR : 0f;
        const float cellBL = isLastRow ? innerR : 0f;

        Widget[] kids;
        const size_t rowCount = rs.end - rs.start;
        foreach (localIdx; 0 .. rowCount)
        {
            const size_t idx = rs.start + localIdx;
            if (localIdx > 0 && style.showDividers)
            {
                kids ~= hintCustomPaint(Container().width(1).height(innerH),
                    (ref DisplayList list, const ref ThemeTokens tokens, float dx, float dy, float dw, float dh) @safe {
                        list.fillRect(dx, dy, dw, dh, tokens.colors.controlBorder);
                    });
            }

            const item = items[idx];
            const bool isActive = idx == activeIndex;
            const float segW = style.uniformWidth ? maxSegW : widths[idx];
            const bool isFirstInRow = localIdx == 0;
            const bool isLastInRow = localIdx + 1 == rowCount;

            // Round ONLY exposed outer corners of the cell; never round interior edges of a selected cell!
            const float rTL = isFirstInRow ? cellTL : 0f;
            const float rBL = isFirstInRow ? cellBL : 0f;
            const float rTR = isLastInRow ? cellTR : 0f;
            const float rBR = isLastInRow ? cellBR : 0f;

            Widget[] inner;
            if (item.icon !is null)
            {
                auto ic = Icon(item.icon, style.iconSize).width(style.iconSize).height(style.iconSize);
                if (isActive && style.accentActiveFill)
                    ic = hintSurface(ic, SurfaceRole.badgeAccent);
                inner ~= ic;
            }
            if (item.keepText && item.label.length)
            {
                auto txt = Text(item.label)
                    .fontSize(style.fontSize)
                    .bold(false)
                    .reserveBoldWidth();
                hintLabel(txt, isActive ? LabelStyle.body : LabelStyle.secondary);
                if (isActive && style.accentActiveFill)
                    hintSurface(txt, SurfaceRole.badgeAccent);
                inner ~= txt;
            }

            auto seg = HStack(inner)
                .spacing(5)
                .paddingXY(4, style.itemPaddingY)
                .width(segW)
                .height(innerH)
                .margin(0)
                .alignItems(AlignItems.Center)
                .justifyContent(JustifyContent.Center)
                .focusable(true)
                .touchFriendly(true)
                .cursor(CursorShape.Pointer)
                .onClick(makeSegmentClick(onSelect, idx));

            // Use per-corner custom paint so selected cells preserve exact group corner geometry.
            seg = hintCustomPaint(seg, makeCompoundCellPainter(
                isActive, style.accentActiveFill, style.showSelectedEdgeBar, rTL, rTR, rBR, rBL));
            seg = hintFocusOutlineOffset(seg, -1.0f);
            kids ~= seg;
        }

        auto rowBox = HStack(kids)
            .spacing(0)
            .padding(borderPad)
            .width(rs.totalW)
            .height(style.height)
            .margin(0)
            .anchorId("compound-toggle-group")
            .alignItems(AlignItems.Center);
        rowBox = hintPostPaint(rowBox, makeCompoundRowBorderPainter(style.showOuterBorder, rowTL, rowTR, rowBR, rowBL));
        rowWidgets[rIdx] = rowBox;
    }

    if (rowWidgets.length == 1)
    {
        return rowWidgets[0].marginTop(4f).marginBottom(4f);
    }

    // Multi-row wrapped group: stack rows tightly with -1px shared seam via Container stack + explicit max width.
    Widget[] stacked;
    stacked.reserve(rowWidgets.length * 2);
    foreach (i, rw; rowWidgets)
    {
        if (i > 0)
            stacked ~= hintSurface(Container().width(min(rows[i - 1].totalW, rows[i].totalW)).height(1f).margin(0),
                SurfaceRole.divider);
        stacked ~= rw;
    }
    return VStack(stacked)
        .spacing(0)
        .padding(0)
        .width(maxRowW)
        .marginTop(4f)
        .marginBottom(4f)
        .anchorId("compound-toggle-group")
        .alignItems(AlignItems.Start);
}

private float min(float a, float b) @safe @nogc pure nothrow
{
    return a < b ? a : b;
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

    // 1. CompoundModeToggle inside a 600px Stretch VStack must NOT stretch to 600px
    cb.beginFrame();
    chints.clear();
    auto unstretched = CompoundModeToggle("no-stretch", ["Alpha", "Beta", "Gamma"], 1, null);
    auto stretchHost = VStack(unstretched).width(600).alignItems(AlignItems.Stretch);
    layoutTree(cb.store, stretchHost.id, 600, 100);
    assert(cb.store[unstretched.id].w < 350f, "CompoundModeToggle must hug its segments, not stretch to parent width");
    float[3] singleSegW;
    size_t k = 0;
    for (auto c = cb.store[unstretched.id].firstChild; c.valid; c = cb.store[c].nextSibling)
        if (cb.store[c].kind == NodeKind.HStack && k < 3)
            singleSegW[k++] = cb.store[c].w;
    assert(k == 3);

    // 2. Wrapping at maxWidth preserves identical segment widths and compound styling
    cb.beginFrame();
    chints.clear();
    CompoundToggleStyle ws;
    ws.maxWidth = 140f;
    auto wrapped = CompoundModeToggle("wrap-test", ["Alpha", "Beta", "Gamma"], 1, null, ws);
    layoutTree(cb.store, wrapped.id, 140, 200);
    assert(cb.store[wrapped.id].kind == NodeKind.VStack);
    float[3] wrapSegW;
    size_t wk = 0;
    for (auto r = cb.store[wrapped.id].firstChild; r.valid; r = cb.store[r].nextSibling)
    {
        if (cb.store[r].kind != NodeKind.HStack) continue;
        for (auto c = cb.store[r].firstChild; c.valid; c = cb.store[c].nextSibling)
            if (cb.store[c].kind == NodeKind.HStack && wk < 3)
                wrapSegW[wk++] = cb.store[c].w;
    }
    assert(wk == 3);
    assert(wrapSegW[0] == singleSegW[0] && wrapSegW[1] == singleSegW[1] && wrapSegW[2] == singleSegW[2]);

    // 3. ButtonGroupCorners.square emits pure rectangular FillRect (zero radius) for all segments
    cb.beginFrame();
    chints.clear();
    CompoundToggleStyle sqs;
    sqs.corners = ButtonGroupCorners.square;
    auto sqGroup = CompoundModeToggle("sq-test", ["One", "Two", "Three"], 0, null, sqs);
    layoutTree(cb.store, sqGroup.id, 400, 40);
    DisplayList sqList;
    paintThemedTree(cb.store, sqGroup.id, sqList, Theme.dark().tokens, chints);
    foreach (ref cmd; sqList.cmds)
        assert(cmd.op != DrawOp.PathQuadTo && cmd.op != DrawOp.FillRoundedRect);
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
            Text(opt.label).fontSize(12.0f).bold(false).reserveBoldWidth(),
            active ? LabelStyle.body : LabelStyle.secondary);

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
            const trackBorder = chromaButtonBorder(tokens.colors.controlBorder, tokens.chroma);
            if (trackBorder != tokens.colors.controlBorder)
                list.strokeRect(x, y, w, h, trackBorder, 1.0f, 14f);
            list.strokeBorders(thumbX, thumbY, thumbW, thumbH, r, [
                BorderLayer.solid(trackBorder, 1f, 0f),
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
