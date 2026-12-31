/// Boolean and exclusive-choice controls: `boundCheckBox`, `TriStateCheckBox`, `SwitchControl`, `RadioButton`, `RadioGroup`.
module dui.controls.toggle;

import core.time : MonoTime;
import dew;
import dew.layout : measureText;
import dui.anim : Spring1D;
import dui.display.text : Label, VectorIcon;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : clamp, max;
import std.math : ceil;

private ClickHandler makeSelectHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted { *statePtr = idx; };
}

static immutable IconGlyph iconRadioChecked = IconGlyph("radio-checked", 24f, [
    IconLayer(IconColorSlot.accent, false, 2.0f, true, ColorRgba.init, [
        IconPrim.circle(12f, 12f, 8.5f),
    ]),
    IconLayer(IconColorSlot.accent, true, 0f, true, ColorRgba.init, [
        IconPrim.circle(12f, 12f, 4.3f),
    ]),
]);

static immutable IconGlyph iconRadioUnchecked = IconGlyph("radio-unchecked", 24f, [
    IconLayer(IconColorSlot.muted, false, 1.85f, true, ColorRgba.init, [
        IconPrim.circle(12f, 12f, 8.5f),
    ]),
]);

static immutable IconGlyph iconControlMinus = IconGlyph("control-minus", 24f, [
    IconLayer(IconColorSlot.fg, false, 2.0f, true, ColorRgba.init, [
        IconPrim.line(5.5f, 12f, 18.5f, 12f),
    ]),
]);

static immutable IconGlyph iconControlCheck = IconGlyph("control-check", 24f, [
    IconLayer(IconColorSlot.fg, false, 2.2f, true, ColorRgba.init, [
        IconPrim.moveTo(5.5f, 12.5f),
        IconPrim.lineTo(10.0f, 17.0f),
        IconPrim.lineTo(18.5f, 7.5f),
    ]),
]);

// ---------------------------------------------------------------------------
// RadioButton & Rich RadioGroup (HTML <input type="radio"> / .NET RadioButton)
// ---------------------------------------------------------------------------

/// Option entry for rich `RadioGroup` with optional subtitle and disabled state.
struct RadioOption
{
    string label;
    string description;
    bool disabled;
}

/// Vector radio button with optional secondary description line and disabled state.
Widget RadioButton(const(char)[] label, bool selected, ClickHandler onClick = null,
    const(char)[] description = null, bool disabled = false) @safe
{
    auto glyph = selected ? &iconRadioChecked : &iconRadioUnchecked;
    auto iconW = VectorIcon(glyph, 16);
    if (disabled)
        iconW = hintButton(iconW, ButtonVariant.plain, true);

    Widget textCol;
    if (description.length)
    {
        auto t = Label(label, LabelStyle.body);
        auto d = Label(description, LabelStyle.caption).wrap(true);
        if (disabled)
        {
            t = hintButton(t, ButtonVariant.plain, true);
            d = hintButton(d, ButtonVariant.plain, true);
        }
        textCol = VStack(t, d).spacing(2).flexGrow(1).alignItems(AlignItems.Stretch);
    }
    else
    {
        auto t = Label(label, LabelStyle.body);
        if (disabled)
            t = hintButton(t, ButtonVariant.plain, true);
        textCol = t;
    }

    auto row = HStack(iconW, textCol)
        .spacing(8)
        .paddingXY(8, description.length ? 6 : 5)
        .alignItems(description.length ? AlignItems.Start : AlignItems.Center);
    if (description.length)
        row = row.width(Length.percent(100));
    else
    {
        // Selected radios switch body → headline (bold). Keep the row on the bold measure.
        const labelW = ceil(max(measureText(label, 13, false), measureText(label, 13, true)));
        row = row.minWidth(16 + 8 + labelW + 16);
    }

    if (!disabled)
    {
        row = row.focusable(true).touchFriendly(true).cursor(CursorShape.Pointer);
        if (onClick !is null)
            row = row.onClick(onClick);
    }
    return hintSurface(row, selected ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 6f);
}

private ClickHandler makeRadioIdxClick(void delegate(size_t) @safe onSelect, size_t idx) @safe
{
    return () @safe {
        if (onSelect !is null)
            onSelect(idx);
    };
}

/// Callback-driven `RadioGroup` supporting descriptions, disabled items, and vertical/horizontal layout.
Widget RadioGroup(const(RadioOption)[] options, size_t selectedIndex,
    void delegate(size_t) @safe onSelect, bool horizontal = false) @safe
{
    Widget[] rows;
    rows.reserve(options.length);
    foreach (idx, ref opt; options)
    {
        const isSel = idx == selectedIndex;
        rows ~= RadioButton(opt.label, isSel, opt.disabled ? null : makeRadioIdxClick(onSelect, idx),
            opt.description, opt.disabled);
    }
    if (horizontal)
        return HStack(rows).spacing(8).flexWrap(FlexWrap.Wrap).alignItems(AlignItems.Center);
    return VStack(rows).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

/// Exclusive radio button group using vector `RadioButton` rows.
Widget RadioGroup(const(char)[][] options, ref State!size_t selectedIndex) @trusted
{
    Widget[] rows;
    rows.reserve(options.length);
    auto ptr = &selectedIndex;
    foreach (idx, opt; options)
    {
        const selected = selectedIndex.value == idx;
        rows ~= RadioButton(opt, selected, makeSelectHandler(ptr, idx))
            .width(Length.percent(100));
    }
    return VStack(rows).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private struct SwitchSpringEntry
{
    Spring1D progress;
    MonoTime lastTick;
    bool hasTick;
}

private SwitchSpringEntry[size_t] gSwitchSprings;

private float sampleSwitchProgress(size_t key, bool targetOn, out bool animating) @trusted nothrow
{
    const float target = targetOn ? 1.0f : 0.0f;
    const now = MonoTime.currTime;
    if (auto p = key in gSwitchSprings)
    {
        p.progress.setTarget(target, 22.0f, 0.78f);
        if (!p.progress.settled(0.005f, 0.02f))
        {
            float dt = 1.0f / 60.0f;
            if (p.hasTick)
            {
                const usecs = (now - p.lastTick).total!"usecs";
                dt = usecs > 0 ? cast(float) usecs / 1_000_000.0f : 0.0f;
            }
            p.lastTick = now;
            p.hasTick = true;
            p.progress.step(dt);
            animating = !p.progress.settled(0.005f, 0.02f);
        }
        else
        {
            p.hasTick = false;
            animating = false;
        }
        return clamp(p.progress.value, 0.0f, 1.0f);
    }
    SwitchSpringEntry entry;
    entry.progress.snap(target);
    gSwitchSprings[key] = entry;
    animating = false;
    return target;
}

/// shadcn/solid-ui toggle switch bound to `State!bool` with spring-animated thumb glide & track fade.
Widget SwitchControl(ref State!bool on, const(char)[] label = null) @trusted
{
    const active = on.value;
    bool springActive = false;
    const float t = sampleSwitchProgress(cast(size_t) &on, active, springActive);
    auto track = Container()
        .width(36)
        .height(20)
        .focusable()
        .cursor(CursorShape.Pointer)
        .onClick(() { on = !on.value; });
    track = hintCustomPaint(track, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe
    {
        const c = tokens.colors;
        const float trackRad = h * 0.5f;
        const ColorRgba trackCol = lerpColor(c.switchTrackOff, c.switchTrackOn, t);
        list.fillRoundedRect(x, y, w, h, trackRad, trackCol);
        if (tokens.interaction.springControls)
        {
            // Material-style subtle morph: thumb grows slightly as it glides on.
            const float thumbD = 12.0f + 4.0f * t;
            const float offCx = x + h * 0.5f;
            const float onCx = x + w - h * 0.5f;
            const float cx = offCx + (onCx - offCx) * t;
            const float cy = y + h * 0.5f;
            list.fillCircle(cx, cy, thumbD * 0.5f, c.switchThumb);
        }
        else
        {
            const float pad = 3.0f;
            const float thumbD = max(8.0f, h - pad * 2.0f);
            const float tx = x + pad + (w - pad * 2.0f - thumbD) * t;
            list.fillRoundedRect(tx, y + pad, thumbD, thumbD, thumbD * 0.5f, c.switchThumb);
        }
    });
    if (springActive)
        track = hintLiveAnimation(track);

    if (label.length)
        return HStack(track, Label(label, LabelStyle.body))
            .spacing(8)
            .alignItems(AlignItems.Center);
    return track;
}


/// Checkbox bound to `State!bool`.
Widget boundCheckBox(ref State!bool flag, const(char)[] label) @safe
{
    const float iw = 22f + 8f + ceil(measureText(label, 13, false)) + 16f;
    return CheckBox(label, flag.value)
        .width(iw)
        .cursor(CursorShape.Pointer)
        .onClick(() { flag = !flag.value; });
}

enum TriState : ubyte
{
    unchecked,
    checked_,
    indeterminate,
}

/// Vector checkbox supporting `unchecked`, `checked_`, and `indeterminate` states.
Widget TriStateCheckBox(const(char)[] label, TriState state,
    void delegate(TriState) @safe onChange = null, bool disabled = false) @safe
{
    const filled = state != TriState.unchecked;
    Widget boxContent;
    if (state == TriState.checked_)
    {
        auto ic = Icon(&iconControlCheck, 12).width(12).height(12);
        ic = hintSurface(ic, filled ? SurfaceRole.badgeAccent : SurfaceRole.none);
        boxContent = ic;
    }
    else if (state == TriState.indeterminate)
    {
        auto ic = Icon(&iconControlMinus, 12).width(12).height(12);
        ic = hintSurface(ic, SurfaceRole.badgeAccent);
        boxContent = ic;
    }
    else
    {
        boxContent = Spacer(0);
    }

    auto box = hintSurface(
        HStack(boxContent)
            .width(16)
            .height(16)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center),
        filled ? SurfaceRole.badgeAccent : SurfaceRole.tabActive,
        !filled,
        4f);

    auto lbl = Label(label, LabelStyle.body);
    if (disabled)
        lbl = hintButton(lbl, ButtonVariant.plain, true);

    auto row = HStack(box, lbl)
        .spacing(8)
        .paddingXY(4, 3)
        .alignItems(AlignItems.Center);

    if (!disabled)
    {
        row = row.focusable(true).touchFriendly(true).cursor(CursorShape.Pointer)
            .onClick(() @safe {
                if (onChange is null)
                    return;
                final switch (state)
                {
                case TriState.unchecked:
                    onChange(TriState.checked_);
                    break;
                case TriState.checked_:
                    onChange(TriState.unchecked);
                    break;
                case TriState.indeterminate:
                    onChange(TriState.checked_);
                    break;
                }
            });
    }
    return row;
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
    auto off = RadioButton("Option A", false);
    auto on = RadioButton("Option A", true);
    layoutTree(ui.store, off.id, 400, 40);
    const offW = ui.store[off.id].w;
    layoutTree(ui.store, on.id, 400, 40);
    assert(abs(offW - ui.store[on.id].w) < 0.01f);

    // SwitchControl springs smoothly across toggle changes.
    State!bool sw = State!bool(false);
    gSwitchSprings.clear();
    bool anim0;
    assert(sampleSwitchProgress(cast(size_t) &sw, false, anim0) == 0.0f && !anim0);
    bool anim1;
    const mid = sampleSwitchProgress(cast(size_t) &sw, true, anim1);
    assert(anim1 && mid > 0.0f && mid < 1.0f);
}
