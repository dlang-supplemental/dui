/// Standard .NET and HTML-inspired desktop controls (`RadioButton`, `SettingRow`,
/// `NumericUpDown`, `GroupBox`, `Expander`, `TriStateCheckBox`, `RangeSlider`,
/// `Chip`, `MeterBar`, `IndeterminateBar`, `SelectBox`).
module dui.controls;

import dew;
import dui.anim;
import dui.reveal;
import dui.components;
import dui.icons_lucide;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : clamp, max, min;
import std.format : format;

// ---------------------------------------------------------------------------
// Built-in crisp vector glyphs for Radio, Minus, Indeterminate
// ---------------------------------------------------------------------------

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
        auto t = Label(label, selected ? LabelStyle.headline : LabelStyle.body);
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
        auto t = Label(label, selected ? LabelStyle.headline : LabelStyle.body);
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

// ---------------------------------------------------------------------------
// SettingRow (.NET SettingsCard / aligned form label + control row)
// ---------------------------------------------------------------------------

/// Vertically-centered settings row pairing left title/description with a right-aligned control.
Widget SettingRow(const(char)[] title, const(char)[] description, Widget control) @safe
{
    Widget[] leftKids;
    leftKids ~= Label(title, LabelStyle.headline);
    if (description.length)
        leftKids ~= Label(description, LabelStyle.caption).wrap(true);
    auto leftCol = VStack(leftKids)
        .spacing(2)
        .flexGrow(1)
        .alignItems(AlignItems.Stretch);

    return HStack(leftCol, control)
        .spacing(16)
        .paddingXY(2, 2)
        .width(Length.percent(100))
        .alignItems(AlignItems.Center);
}

// ---------------------------------------------------------------------------
// NumericUpDown (.NET NumericUpDown / HTML <input type="number">)
// ---------------------------------------------------------------------------

/// Compound `[ - | value | + ]` numeric stepper sharing one rounded border with 1px internal dividers.
Widget NumericUpDown(int value, int minVal, int maxVal, int step,
    void delegate(int) @safe onChange, string suffix = null, bool disabled = false) @safe
{
    const canDec = !disabled && value > minVal;
    const canInc = !disabled && value < maxVal;

    auto decIcon = Icon(&iconControlMinus, 13).width(13).height(13);
    if (!canDec)
        decIcon = hintButton(decIcon, ButtonVariant.plain, true);
    auto decBtn = HStack(decIcon)
        .width(26)
        .height(26)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center);
    if (canDec)
    {
        decBtn = decBtn.focusable(true).touchFriendly(true).cursor(CursorShape.Pointer)
            .onClick(() @safe {
                if (onChange !is null)
                    onChange(clamp(value - step, minVal, maxVal));
            });
    }
    hintSurface(decBtn, canDec ? SurfaceRole.listRow : SurfaceRole.none, false, 4f);

    auto valTxt = suffix.length ? format("%s%s", value, suffix) : format("%s", value);
    auto valLbl = Label(valTxt, LabelStyle.headline);
    if (disabled)
        valLbl = hintButton(valLbl, ButtonVariant.plain, true);
    auto valCell = HStack(valLbl)
        .paddingXY(10, 4)
        .height(26)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center);

    auto incIcon = Icon(lucidePlus(), 13).width(13).height(13);
    if (!canInc)
        incIcon = hintButton(incIcon, ButtonVariant.plain, true);
    auto incBtn = HStack(incIcon)
        .width(26)
        .height(26)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center);
    if (canInc)
    {
        incBtn = incBtn.focusable(true).touchFriendly(true).cursor(CursorShape.Pointer)
            .onClick(() @safe {
                if (onChange !is null)
                    onChange(clamp(value + step, minVal, maxVal));
            });
    }
    hintSurface(incBtn, canInc ? SurfaceRole.listRow : SurfaceRole.none, false, 4f);

    return hintSurface(
        HStack(decBtn, Separator(true), valCell, Separator(true), incBtn)
            .spacing(0)
            .padding(1)
            .height(28)
            .clipContent(true)
            .alignItems(AlignItems.Center),
        disabled ? SurfaceRole.muted : SurfaceRole.tabActive,
        true,
        6f);
}

// ---------------------------------------------------------------------------
// GroupBox (.NET GroupBox / HTML <fieldset><legend>)
// ---------------------------------------------------------------------------

/// Titled bordered group container (HTML `<fieldset><legend>` / .NET `GroupBox`).
Widget GroupBox(const(char)[] title, Widget[] kids...) @safe
{
    Widget[] body;
    body.reserve(kids.length + 2);
    body ~= Label(title, LabelStyle.headline);
    body ~= Separator(false);
    foreach (k; kids)
        body ~= k;
    return Card(body);
}

// ---------------------------------------------------------------------------
// Expander (.NET Expander / HTML <details><summary>)
// ---------------------------------------------------------------------------

/// Single-section collapsible disclosure (HTML `<details><summary>` / .NET `Expander`).
Widget Expander(const(char)[] title, ref State!bool expanded, Widget content,
    const(char)[] summary = null, bool animate = true, string animKey = null) @trusted
{
    auto expPtr = &expanded;
    const isOpen = expanded.value;

    Widget[] hdrKids;
    hdrKids ~= Icon(isOpen ? lucideChevronDown() : lucideChevronRight(), 14).width(14).height(14);
    hdrKids ~= Label(title, LabelStyle.headline).flexGrow(1);
    if (summary.length)
        hdrKids ~= Badge(summary, BadgeVariant.secondary);

    auto header = hintSurface(
        HStack(hdrKids)
            .spacing(8)
            .paddingXY(8, 6)
            .width(Length.percent(100))
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @trusted { expPtr.value = !expPtr.value; }),
        SurfaceRole.listRow,
        false,
        4f);

    const key = "expander:" ~ (animKey.length ? animKey : title).idup;
    const progress = animate ? revealProgress(key, isOpen) : (isOpen ? 1f : 0f);

    if (progress <= 0.001f)
        return hintSurface(
            VStack(header).spacing(0).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch),
            SurfaceRole.card, true);

    auto bodyContent = Container(content).paddingXY(8, 6).width(Length.percent(100));
    return hintSurface(
        VStack(
            header,
            Separator(false),
            RevealBody(key, progress, bodyContent)
        ).spacing(4).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);
}

// ---------------------------------------------------------------------------
// TriStateCheckBox (.NET CheckBox with ThreeState / HTML indeterminate)
// ---------------------------------------------------------------------------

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

// ---------------------------------------------------------------------------
// RangeSlider (HTML <input type="range"> / .NET TrackBar)
// ---------------------------------------------------------------------------

private float snapSliderValue(float raw, float minVal, float maxVal, float step) @safe @nogc pure nothrow
{
    const clamped = clamp(raw, minVal, maxVal);
    if (step <= 0f)
        return clamped;
    import std.math : round;
    const steps = round((clamped - minVal) / step);
    return clamp(minVal + steps * step, minVal, maxVal);
}

/// Interactive horizontal track slider with accent fill, circular thumb, and numeric readout.
Widget RangeSlider(float value, float minVal, float maxVal, float step,
    void delegate(float) @safe onChange, string unit = null, float trackWidth = 180f) @trusted
{
    const span = maxVal > minVal ? (maxVal - minVal) : 1f;
    const frac = clamp((value - minVal) / span, 0f, 1f);

    auto track = Container()
        .width(trackWidth)
        .height(22)
        .focusable(true)
        .touchFriendly(true)
        .cursor(CursorShape.Pointer);

    auto boundsBox = new float[2]; // [lastX, lastW]
    boundsBox[0] = 0f;
    boundsBox[1] = trackWidth;
    hintCustomPaint(track, (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe {
        boundsBox[0] = x;
        boundsBox[1] = w;
        const c = tokens.colors;
        const trackH = 5f;
        const trackY = y + (h - trackH) * 0.5f;
        const padX = 7f;
        const usableW = max(8f, w - padX * 2f);
        const fillW = usableW * frac;
        const thumbX = x + padX + fillW;
        const thumbY = y + h * 0.5f;

        list.fillRoundedRect(x + padX, trackY, usableW, trackH, trackH * 0.5f, c.mutedBackground);
        if (fillW > 0.5f)
            list.fillRoundedRect(x + padX, trackY, fillW, trackH, trackH * 0.5f, c.accent);
        list.fillCircle(thumbX, thumbY, 6.5f, c.controlBackground);
        list.strokeCircle(thumbX, thumbY, 6.5f, 1.5f, c.accent);
    });
    track = track.onPointer((PointerEvent ev) @trusted {
        if (onChange is null)
            return;
        if (ev.phase == PointerPhase.Down || (ev.phase == PointerPhase.Move && ev.pressed) || ev.phase == PointerPhase.Up)
        {
            const padX = 7f;
            const usableW = max(8f, boundsBox[1] - padX * 2f);
            const rel = clamp((ev.x - (boundsBox[0] + padX)) / usableW, 0f, 1f);
            const next = snapSliderValue(minVal + rel * span, minVal, maxVal, step);
            if (next != value)
                onChange(next);
        }
    });

    auto readout = unit.length
        ? format("%.0f%s", value, unit)
        : format("%.0f", value);

    return HStack(track, Label(readout, LabelStyle.secondary).width(44))
        .spacing(8)
        .alignItems(AlignItems.Center);
}

// ---------------------------------------------------------------------------
// Chip (Filter / Tag pill with optional dismiss)
// ---------------------------------------------------------------------------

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

// ---------------------------------------------------------------------------
// MeterBar (HTML <meter>) & IndeterminateBar (.NET Marquee ProgressBar)
// ---------------------------------------------------------------------------

/// Semantic threshold bar (HTML `<meter>`) coloring low/optimum/high ranges.
Widget MeterBar(float value, float minVal = 0f, float maxVal = 100f,
    float low = 33f, float high = 75f, float barHeight = 8f) @safe
{
    const span = maxVal > minVal ? (maxVal - minVal) : 1f;
    const pct = clamp((value - minVal) / span, 0f, 1f);
    auto track = Container().width(Length.percent(100)).height(barHeight);
    hintCustomPaint(track, (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe {
        const c = tokens.colors;
        const r = h * 0.5f;
        list.fillRoundedRect(x, y, w, h, r, c.mutedBackground);
        if (pct > 0.001f)
        {
            ColorRgba fillCol = c.success;
            if (value >= high)
                fillCol = c.destructive;
            else if (value >= low)
                fillCol = c.warning;
            list.fillRoundedRect(x, y, max(h, w * pct), h, r, fillCol);
        }
    });
    return track;
}

/// Animated indeterminate marquee progress bar (.NET `ProgressBarStyle.Marquee`).
Widget IndeterminateBar(float barHeight = 4f) @safe
{
    const phase = AnimationRegistry.shimmerPhase(1200f);
    auto track = Container().width(Length.percent(100)).height(barHeight);
    hintCustomPaint(track, (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe {
        const c = tokens.colors;
        const r = h * 0.5f;
        list.fillRoundedRect(x, y, w, h, r, c.mutedBackground);
        const segW = max(24f, w * 0.30f);
        const travel = w + segW;
        const sx = x - segW + travel * phase;
        const cx0 = max(x, sx);
        const cx1 = min(x + w, sx + segW);
        if (cx1 > cx0)
            list.fillRoundedRect(cx0, y, cx1 - cx0, h, r, c.accent);
    });
    return track;
}

// ---------------------------------------------------------------------------
// SelectBox (Upgraded HTML <select> with vector chevron and checkmark)
// ---------------------------------------------------------------------------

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

// ---------------------------------------------------------------------------
// Unittests
// ---------------------------------------------------------------------------

unittest
{
    import dui.app;

    int numVal = 14;
    size_t radioSel = 0;
    TriState tri = TriState.indeterminate;
    float sliderVal = 40f;
    State!bool expOpen = State!bool(true);
    State!bool selOpen = State!bool(true);
    size_t selIdx = 1;
    bool chipRemoved = false;

    DuiApp app;
    app.bind(expOpen);
    app.bind(selOpen);

    app.init((ref UiBuilder ui) @safe {
        return VStack(
            SettingRow("Font Size", "Default editor size",
                NumericUpDown(numVal, 8, 72, 2, (int v) @safe { numVal = v; }, " pt")),
            GroupBox("Options",
                RadioGroup([
                    RadioOption("Per-Screen", "One taskbar button per monitor"),
                    RadioOption("Individual", "One button per sticky note"),
                ], radioSel, (size_t idx) @safe { radioSel = idx; }),
                TriStateCheckBox("Mixed", tri, (TriState next) @safe { tri = next; }),
                RangeSlider(sliderVal, 0f, 100f, 5f, (float v) @safe { sliderVal = v; }, "%"),
                Chip("Sticky", true, null, () @safe { chipRemoved = true; }),
                MeterBar(80f, 0f, 100f, 33f, 75f),
                IndeterminateBar(),
                SelectBox(["Classic", "Grid", "Canvas"], selIdx, selOpen, (size_t idx) @safe { selIdx = idx; })
            ),
            Expander("Advanced", expOpen, Label("Inner detail"), "1 item")
        ).spacing(8).padding(12).width(Length.percent(100));
    }, new SoftwareBackend(720, 860));

    app.dew.resize(720, 860);
    app.frame();
    assert(app.dew.list.cmds.length > 0);

    // Click Individual radio option
    float rx, ry;
    bool foundRadio;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Text && n.text == "Individual")
        {
            rx = n.x + n.w * 0.5f;
            ry = n.y + n.h * 0.5f;
            foundRadio = true;
            break;
        }
    }
    assert(foundRadio);
    app.tap(rx, ry);
    assert(radioSel == 1);

    // Click "+" on NumericUpDown
    float px, py;
    bool foundPlus;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Icon && n.icon !is null && n.icon.name == "plus")
        {
            px = n.x + n.w * 0.5f;
            py = n.y + n.h * 0.5f;
            foundPlus = true;
            break;
        }
    }
    assert(foundPlus);
    app.tap(px, py);
    assert(numVal == 16);

    // Click TriStateCheckBox -> transitions indeterminate -> checked_
    float tx, ty;
    bool foundTri;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Text && n.text == "Mixed")
        {
            tx = n.x + n.w * 0.5f;
            ty = n.y + n.h * 0.5f;
            foundTri = true;
            break;
        }
    }
    assert(foundTri);
    app.tap(tx, ty);
    assert(tri == TriState.checked_);
}
