/// Animated pill slider toggles (2-way and N-way ModeThroggle) with uniform widths and sliding thumb.
module dui.mode_toggle;

import dew;
import dui.anim;
import dui.components;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max;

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
