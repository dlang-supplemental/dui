/// Bounded numeric controls: `Slider`, `RangeSlider`, and `NumericUpDown`.
module dui.controls.slider;

import dew;
import dui.controls.button : IconButton;
import dui.controls.toggle : iconControlMinus;
import dui.display.meter : ProgressBar;
import dui.display.text : Label;
import dui.icons_lucide : lucidePlus;
import dui.layout.stack : Separator;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : clamp, max;
import std.format : format;

/// Horizontal range slider with step controls bound to `State!float`.
Widget Slider(ref State!float value, float minVal = 0, float maxVal = 100, float step = 5) @safe
{
    const span = maxVal > minVal ? (maxVal - minVal) : 1f;
    float frac = (value.value - minVal) / span;
    if (frac < 0)
        frac = 0;
    if (frac > 1)
        frac = 1;

    auto dec = IconButton("-", () {
        const next = value.value - step;
        value = next < minVal ? minVal : next;
    }, ButtonVariant.bordered);
    auto inc = IconButton("+", () {
        const next = value.value + step;
        value = next > maxVal ? maxVal : next;
    }, ButtonVariant.bordered);

    return HStack(dec, ProgressBar(frac, 8).width(Length.auto_()).minWidth(0).flexGrow(1), inc)
        .spacing(8)
        .width(Length.percent(100))
        .alignItems(AlignItems.Center);
}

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
