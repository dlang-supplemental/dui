/// Specialized value pickers: color swatches/popover/dialog and font-size stepper/menu.
module dui.controls.pickers;

import dew;
import dui.color;
import dui.controls.button : IconButton, IconLabelButton, StyledButton;
import dui.display.meter : ProgressBar;
import dui.display.text : Label, VectorIcon;
import dui.icons_lucide;
import dui.layout.stack : Separator;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : clamp, max;
import std.conv : to;
import std.format : format;

/// Standalone reusable square color swatch component (can be clicked alone or placed inside buttons).
Widget ColorSwatchSquare(ColorRgba color, float size = 18f, bool selected = false,
    ClickHandler onClick = null, float radius = 4f) @safe
{
    auto inner = hintSurface(
        Container()
            .width(size)
            .height(size)
            .background(color),
        SurfaceRole.none, true, radius);
    if (selected)
    {
        auto chk = VectorIcon(lucideCheck(), size * 0.62f);
        inner = hintSurface(
            HStack(chk)
                .width(size)
                .height(size)
                .background(color)
                .alignItems(AlignItems.Center)
                .justifyContent(JustifyContent.Center),
            SurfaceRole.highlightTarget, true, radius);
    }
    if (onClick !is null)
        inner = inner.focusable(true).touchFriendly(true).cursor(CursorShape.Pointer).onClick(onClick);
    return inner;
}

/// Factory helpers to prevent D `foreach` closure capture bugs inside the palette grid.
private ClickHandler makePickColorHandler(void delegate(ColorRgba) @safe cb, ColorRgba col) @safe
{
    return () @safe {
        if (cb !is null)
            cb(col);
    };
}

/// Persistent state for a `ColorPickerDropdown` + custom color dialog + saved custom colors.
final class ColorPickerState
{
    ColorRgba[] customColors;
    bool customExpanded = true;
    bool customDialogOpen;
    float hue = 0.14f;
    float sat = 0.85f;
    float light = 0.86f;
    State!string hexInput;
    void delegate(ColorRgba) @safe onCustomSaved;

    this() @safe
    {
        hexInput = State!string("#FFF9C4");
    }

    ColorRgba previewColor() const @safe @nogc pure nothrow
    {
        return hslToRgb(hue, sat, light);
    }

    void syncFromColor(ColorRgba c) @safe
    {
        rgbToHsl(c, hue, sat, light);
        hexInput = colorToHex(c);
    }
}

/// Color picker trigger button showing a swatch preview square, optional label, and dropdown caret.
Widget ColorPickerTrigger(ColorRgba currentColor, bool isDark,
    ClickHandler onToggle, const(char)[] label = null, float swatchSize = 16f) @safe
{
    const shown = resolveStickyThemeColor(currentColor, isDark);
    Widget[] row = [ColorSwatchSquare(shown, swatchSize, false, null, 4f)];
    if (label.length)
        row ~= Label(label, LabelStyle.secondary);
    row ~= VectorIcon(lucideChevronDown(), 12f);
    return hintSurface(
        HStack(row)
            .spacing(6)
            .paddingXY(8, 5)
            .height(28)
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(onToggle),
        SurfaceRole.tabActive, true, 6f);
}

/// Overlay content builder for the color dropdown (default light/dark sticky swatches + expandable Custom colors + Custom… button).
Widget buildColorPickerPopover(ColorRgba currentColor, bool isDark, ColorPickerState st,
    void delegate(ColorRgba) @safe onSelect, void delegate() @safe onOpenCustomDialog,
    void delegate() @safe onClose) @safe
{
    Widget[] rows;
    rows ~= Label("Sticky Colors", LabelStyle.caption);

    // 4x2 grid of default sticky colors
    for (size_t r = 0; r < defaultStickyColors.length; r += 4)
    {
        Widget[] line;
        foreach (k; 0 .. 4)
        {
            if (r + k >= defaultStickyColors.length) break;
            const spec = defaultStickyColors[r + k];
            const col = isDark ? spec.dark : spec.light;
            const isSel = (currentColor.r == spec.light.r && currentColor.g == spec.light.g && currentColor.b == spec.light.b)
                || (currentColor.r == spec.dark.r && currentColor.g == spec.dark.g && currentColor.b == spec.dark.b);
            auto pick = makePickColorHandler((ColorRgba c) {
                if (onSelect !is null) onSelect(c);
                if (onClose !is null) onClose();
            }, spec.light);
            line ~= VStack(
                ColorSwatchSquare(col, 26f, isSel, pick, 5f),
                Label(spec.name, LabelStyle.caption)
            ).spacing(2).alignItems(AlignItems.Center);
        }
        rows ~= HStack(line).spacing(10).alignItems(AlignItems.Center);
    }

    rows ~= Separator(false);

    // Expandable Custom Colors section
    auto toggleLabel = (st.customExpanded ? "v " : "> ") ~ format("Custom Colors (%s)", st.customColors.length);
    rows ~= StyledButton(toggleLabel, ButtonVariant.plain, () @safe {
        st.customExpanded = !st.customExpanded;
    }).width(Length.percent(100));

    if (st.customExpanded)
    {
        if (st.customColors.length == 0)
        {
            rows ~= Label("No custom colors saved yet", LabelStyle.caption);
        }
        else
        {
            for (size_t r = 0; r < st.customColors.length; r += 6)
            {
                Widget[] cline;
                foreach (k; 0 .. 6)
                {
                    if (r + k >= st.customColors.length) break;
                    const base = st.customColors[r + k];
                    const shown = resolveStickyThemeColor(base, isDark);
                    const sel = currentColor.r == base.r && currentColor.g == base.g && currentColor.b == base.b;
                    auto pick = makePickColorHandler((ColorRgba c) {
                        if (onSelect !is null) onSelect(c);
                        if (onClose !is null) onClose();
                    }, base);
                    cline ~= ColorSwatchSquare(shown, 22f, sel, pick, 4f);
                }
                rows ~= HStack(cline).spacing(6).alignItems(AlignItems.Center);
            }
        }
    }

    rows ~= Separator(false);
    rows ~= IconLabelButton(lucidePalette(), "Custom…", () @safe {
        st.syncFromColor(currentColor);
        st.customDialogOpen = true;
        if (onOpenCustomDialog !is null)
            onOpenCustomDialog();
    }, ButtonVariant.bordered).width(Length.percent(100));

    return ScrollView(rows)
        .spacing(8)
        .padding(6)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

/// Custom color selector dialog body (Hue / Saturation / Lightness steppers + Hex input + light/dark variant preview).
Widget buildCustomColorDialog(ColorPickerState st, bool isDark,
    void delegate(ColorRgba) @safe onApply, void delegate() @safe onCancel) @trusted
{
    auto picked = st.previewColor();
    auto lightPrev = resolveStickyThemeColor(picked, false);
    auto darkPrev = resolveStickyThemeColor(picked, true);

    auto hState = State!float(st.hue * 360f);
    auto sState = State!float(st.sat * 100f);
    auto lState = State!float(st.light * 100f);

    return VStack(
        HStack(
            VStack(
                ColorSwatchSquare(picked, 48f, false, null, 8f),
                Label(colorToHex(picked), LabelStyle.caption)
            ).spacing(4).alignItems(AlignItems.Center),
            VStack(
                Label("Light / Dark Variant Preview", LabelStyle.caption),
                HStack(
                    HStack(ColorSwatchSquare(lightPrev, 24f), Label("Light", LabelStyle.caption)).spacing(4).alignItems(AlignItems.Center),
                    HStack(ColorSwatchSquare(darkPrev, 24f), Label("Dark", LabelStyle.caption)).spacing(4).alignItems(AlignItems.Center)
                ).spacing(10)
            ).spacing(4).flexGrow(1)
        ).spacing(12).alignItems(AlignItems.Center),
        HStack(
            Label("Hue", LabelStyle.secondary).width(64),
            IconButton("-", () @safe { st.hue = clamp(st.hue - 0.05f, 0.0f, 1.0f); st.hexInput = colorToHex(st.previewColor()); }, ButtonVariant.bordered),
            ProgressBar(st.hue, 8).flexGrow(1),
            IconButton("+", () @safe { st.hue = clamp(st.hue + 0.05f, 0.0f, 1.0f); st.hexInput = colorToHex(st.previewColor()); }, ButtonVariant.bordered)
        ).spacing(6).alignItems(AlignItems.Center),
        HStack(
            Label("Sat", LabelStyle.secondary).width(64),
            IconButton("-", () @safe { st.sat = clamp(st.sat - 0.08f, 0.0f, 1.0f); st.hexInput = colorToHex(st.previewColor()); }, ButtonVariant.bordered),
            ProgressBar(st.sat, 8).flexGrow(1),
            IconButton("+", () @safe { st.sat = clamp(st.sat + 0.08f, 0.0f, 1.0f); st.hexInput = colorToHex(st.previewColor()); }, ButtonVariant.bordered)
        ).spacing(6).alignItems(AlignItems.Center),
        HStack(
            Label("Light", LabelStyle.secondary).width(64),
            IconButton("-", () @safe { st.light = clamp(st.light - 0.06f, 0.10f, 0.96f); st.hexInput = colorToHex(st.previewColor()); }, ButtonVariant.bordered),
            ProgressBar(st.light, 8).flexGrow(1),
            IconButton("+", () @safe { st.light = clamp(st.light + 0.06f, 0.10f, 0.96f); st.hexInput = colorToHex(st.previewColor()); }, ButtonVariant.bordered)
        ).spacing(6).alignItems(AlignItems.Center),
        HStack(
            Label("Hex", LabelStyle.secondary).width(64),
            TextField(st.hexInput.value).width(110).height(30).focusKey("custom-color-hex")
                .onTextInput((TextInputEvent ev) @safe {
                    st.hexInput = st.hexInput.value ~ ev.text;
                    ColorRgba parsed;
                    if (tryParseHexColor(st.hexInput.value, parsed))
                        st.syncFromColor(parsed);
                })
                .onKey((KeyEvent ev) @safe {
                    if (ev.key == "Backspace" && st.hexInput.value.length)
                        st.hexInput = st.hexInput.value[0 .. $ - 1];
                }),
            Spacer(),
            StyledButton("Cancel", ButtonVariant.plain, onCancel),
            StyledButton("Save & Apply", ButtonVariant.accent, () @safe {
                const chosen = st.previewColor();
                bool exists = false;
                foreach (c; st.customColors)
                    if (c.r == chosen.r && c.g == chosen.g && c.b == chosen.b)
                    {
                        exists = true;
                        break;
                    }
                if (!exists)
                    st.customColors ~= chosen;
                if (st.onCustomSaved !is null)
                    st.onCustomSaved(chosen);
                if (onApply !is null)
                    onApply(chosen);
            })
        ).spacing(8).alignItems(AlignItems.Center)
    ).spacing(10).padding(8).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

static immutable int[] standardFontSizes = [8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64];

final class FontSizePickerState
{
    State!string customSizeInput;
    float dropdownWidth = 280f;
    float dropdownHeight = 320f;

    this(int currentSize = 14) @safe
    {
        customSizeInput = State!string(to!string(currentSize));
    }
}

private ClickHandler makePickSizeHandler(void delegate(int) @safe onPick, void delegate() @safe onClose, int sz) @safe
{
    return () @safe {
        if (onPick !is null)
            onPick(sz);
        if (onClose !is null)
            onClose();
    };
}

/// Single bordered compound control `[ A- | 14 pt ▾ | A+ ]`.
Widget FontSizeControl(int currentSize, void delegate(int) @safe onSizeChanged,
    ClickHandler onOpenDropdown, bool dropdownOpen = false,
    int minPt = 8, int maxPt = 72) @safe
{
    auto decBtn = hintSurface(
        HStack(Label("A-", LabelStyle.secondary))
            .paddingXY(8, 4)
            .height(26)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @safe {
                if (onSizeChanged !is null)
                    onSizeChanged(clamp(currentSize - 1, minPt, maxPt));
            }),
        SurfaceRole.listRow, false, 4f);

    auto centerBtn = hintSurface(
        HStack(
            Label(format("%s pt", currentSize), LabelStyle.secondary),
            Icon(lucideChevronDown(), 12).width(12).height(12)
        )
        .spacing(4)
        .paddingXY(8, 4)
        .height(26)
        .alignItems(AlignItems.Center)
        .focusable(true)
        .touchFriendly(true)
        .cursor(CursorShape.Pointer)
        .onClick(onOpenDropdown),
        dropdownOpen ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 4f);

    auto incBtn = hintSurface(
        HStack(Label("A+", LabelStyle.secondary))
            .paddingXY(8, 4)
            .height(26)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @safe {
                if (onSizeChanged !is null)
                    onSizeChanged(clamp(currentSize + 1, minPt, maxPt));
            }),
        SurfaceRole.listRow, false, 4f);

    return hintSurface(
        HStack(decBtn, Separator(true), centerBtn, Separator(true), incBtn)
            .spacing(0)
            .padding(1)
            .height(28)
            .alignItems(AlignItems.Center),
        SurfaceRole.tabActive, true, 6f);
}

/// Scrollable, resizable font-size dropdown menu with custom numeric input at top and live font-size previews.
Widget buildFontSizeDropdownMenu(int currentSize, FontSizePickerState st,
    void delegate(int) @safe onPick, void delegate() @safe onClose,
    int minPt = 8, int maxPt = 72) @safe
{
    void applyCustom() @safe
    {
        try
        {
            import std.string : strip;
            const v = clamp(to!int(st.customSizeInput.value.strip()), minPt, maxPt);
            if (onPick !is null)
                onPick(v);
            if (onClose !is null)
                onClose();
        }
        catch (Exception)
        {
        }
    }

    auto customRow = HStack(
        TextField(st.customSizeInput.value)
            .placeholder("Size (pt)")
            .height(28)
            .flexGrow(1)
            .focusKey("font-size-custom-input")
            .onTextInput((TextInputEvent ev) @safe {
                foreach (ch; ev.text)
                    if (ch >= '0' && ch <= '9')
                        st.customSizeInput = st.customSizeInput.value ~ [ch];
            })
            .onKey((KeyEvent ev) @safe {
                if (ev.phase != KeyPhase.Down && ev.phase != KeyPhase.Repeat) return;
                if (ev.key == "Backspace" && st.customSizeInput.value.length)
                    st.customSizeInput = st.customSizeInput.value[0 .. $ - 1];
                else if (ev.key == "Enter")
                    applyCustom();
            }),
        StyledButton("Set", ButtonVariant.bordered, &applyCustom).height(28)
    ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center);

    Widget[] rows;
    foreach (sz; standardFontSizes)
    {
        const bool sel = sz == currentSize;
        const float previewPt = cast(float) clamp(sz, 8, 42);
        auto row = hintSurface(
            HStack(
                Label(format("%s pt", sz), LabelStyle.secondary).width(52),
                Text("AaBbCc 123").fontSize(previewPt).bold(false).reserveBoldWidth().flexGrow(1)
            )
            .spacing(8)
            .paddingXY(8, 5)
            .width(Length.percent(100))
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(makePickSizeHandler(onPick, onClose, sz)),
            sel ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 4f);
        rows ~= row;
    }

    return VStack(
        customRow,
        Separator(false),
        ScrollView(rows)
            .spacing(2)
            .padding(2)
            .width(Length.percent(100))
            .flexGrow(1)
            .alignItems(AlignItems.Stretch)
    )
    .spacing(6)
    .padding(4)
    .width(Length.percent(100))
    .height(Length.percent(100))
    .alignItems(AlignItems.Stretch);
}

/// Named preset square for `AccentColorSelector`.
struct AccentPreset
{
    string id;
    string name;
    ColorRgba color;
}

static immutable AccentPreset[8] defaultAccentPresets = [
    AccentPreset("devcentr-teal", "Teal",    ColorRgba.rgb(15, 118, 110)),
    AccentPreset("magenta",       "Magenta", ColorRgba.rgb(224, 36, 154)),
    AccentPreset("blue",          "Blue",    ColorRgba.rgb(37, 99, 235)),
    AccentPreset("indigo",        "Indigo",  ColorRgba.rgb(99, 102, 241)),
    AccentPreset("violet",        "Violet",  ColorRgba.rgb(139, 92, 246)),
    AccentPreset("rose",          "Rose",    ColorRgba.rgb(225, 29, 72)),
    AccentPreset("amber",         "Amber",   ColorRgba.rgb(217, 119, 6)),
    AccentPreset("emerald",       "Emerald", ColorRgba.rgb(5, 150, 105)),
];

private ClickHandler makeAccentPresetClick(void delegate(bool, ColorRgba) @safe onChange,
    ColorPickerState st, ColorRgba col) @safe
{
    return () @safe {
        if (st !is null)
            st.syncFromColor(col);
        if (onChange !is null)
            onChange(true, col);
    };
}

/// Update `st.hue`/`st.sat` from a local pointer coordinate `(lx, ly)` inside a color wheel disc of `diameter`.
void pickColorWheelPoint(ColorPickerState st, float lx, float ly, float diameter) @safe @nogc pure nothrow
{
    import std.math : atan2, hypot, PI;
    if (st is null || diameter <= 4f)
        return;
    const float r = diameter * 0.5f;
    const float dx = lx - r;
    const float dy = ly - r;
    float hue = atan2(dy, dx) / (2.0f * cast(float) PI);
    if (hue < 0f)
        hue += 1.0f;
    st.hue = clamp(hue, 0.0f, 1.0f);
    st.sat = clamp(hypot(dx, dy) / r, 0.0f, 1.0f);
}

/// Interactive circular HSV/HSL color wheel rendered via concentric polar segments + draggable selection reticle.
Widget ColorWheelWidget(ColorPickerState st, float diameter = 148f,
    void delegate(ColorRgba) @safe onLivePick = null) @trusted
{
    import std.math : cos, sin, PI;

    const float dia = diameter >= 80f ? diameter : 148f;
    const float curHue = st !is null ? st.hue : 0.5f;
    const float curSat = st !is null ? st.sat : 0.7f;
    const float curLight = st !is null ? st.light : 0.52f;

    auto disc = Container()
        .width(dia)
        .height(dia)
        .focusable(true)
        .cursor(CursorShape.Pointer)
        .onPointer((PointerEvent ev) @trusted {
            if (st is null)
                return;
            if (ev.phase == PointerPhase.Down || (ev.phase == PointerPhase.Move && ev.pressed))
            {
                pickColorWheelPoint(st, ev.x, ev.y, dia);
                auto col = st.previewColor();
                st.hexInput = colorToHex(col);
                if (onLivePick !is null)
                    onLivePick(col);
            }
        });

    disc = hintCustomPaint(disc, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe
    {
        const float cx = x + w * 0.5f;
        const float cy = y + h * 0.5f;
        const float maxR = (w < h ? w : h) * 0.5f - 2f;
        enum int hueSteps = 36;
        enum int satRings = 4;
        foreach (ri; 0 .. satRings)
        {
            const float rOuter = maxR * (1.0f - ri * 0.22f);
            const float sVal = clamp(1.0f - ri * 0.25f, 0.12f, 1.0f);
            const float dotR = max(5.5f, rOuter * 0.21f);
            foreach (hi; 0 .. hueSteps)
            {
                const float hNorm = cast(float) hi / cast(float) hueSteps;
                const float ang = hNorm * 2.0f * cast(float) PI;
                const float px = cx + cos(ang) * (rOuter - dotR * 0.55f);
                const float py = cy + sin(ang) * (rOuter - dotR * 0.55f);
                list.fillCircle(px, py, dotR, hslToRgb(hNorm, sVal, curLight));
            }
        }
        list.fillCircle(cx, cy, maxR * 0.20f, hslToRgb(0f, 0f, curLight));
        list.strokeCircle(cx, cy, maxR, 1.5f, tokens.colors.controlBorder);

        // Selection reticle
        const float selAng = curHue * 2.0f * cast(float) PI;
        const float selDist = curSat * maxR;
        const float rx = cx + cos(selAng) * selDist;
        const float ry = cy + sin(selAng) * selDist;
        list.fillCircle(rx, ry, 6.5f, ColorRgba.rgb(255, 255, 255));
        list.fillCircle(rx, ry, 4.5f, hslToRgb(curHue, curSat, curLight));
        list.strokeCircle(rx, ry, 6.5f, 1.5f, ColorRgba.rgb(20, 20, 24));
    });

    // Clickable/draggable lightness bar below the wheel
    auto lightBar = Container()
        .width(dia)
        .height(14)
        .cursor(CursorShape.Pointer)
        .onPointer((PointerEvent ev) @trusted {
            if (st is null)
                return;
            if (ev.phase == PointerPhase.Down || (ev.phase == PointerPhase.Move && ev.pressed))
            {
                st.light = clamp(0.15f + (ev.x / dia) * 0.70f, 0.15f, 0.85f);
                auto col = st.previewColor();
                st.hexInput = colorToHex(col);
                if (onLivePick !is null)
                    onLivePick(col);
            }
        });
    lightBar = hintCustomPaint(lightBar, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe
    {
        enum int stops = 16;
        const float sw = w / cast(float) stops;
        foreach (i; 0 .. stops)
        {
            const float lVal = 0.15f + (cast(float) i / cast(float)(stops - 1)) * 0.70f;
            list.fillRect(x + i * sw, y + 2f, sw + 0.5f, h - 4f, hslToRgb(curHue, curSat, lVal));
        }
        list.strokeRect(x, y + 2f, w, h - 4f, tokens.colors.controlBorder, 1f, 4f);
        const float knobX = x + clamp((curLight - 0.15f) / 0.70f, 0f, 1f) * w;
        list.fillRoundedRect(knobX - 4f, y, 8f, h, 3f, ColorRgba.rgb(255, 255, 255));
        list.strokeRect(knobX - 4f, y, 8f, h, ColorRgba.rgb(20, 20, 24), 1.2f, 3f);
    });

    return VStack(disc, lightBar).spacing(8).alignItems(AlignItems.Center);
}

/// Reusable Accent Color Selector with square preset swatches, Neutral/None square,
/// and a Custom button opening an interactive HSV/HSL color wheel.
Widget AccentColorSelector(bool enabled, ColorRgba currentColor, ColorPickerState wheelState,
    void delegate(bool enabled, ColorRgba color) @safe onChange) @trusted
{
    Widget[] squares;

    // 1. Neutral / None square (disables chroma tint)
    auto noneSquare = hintCustomPaint(
        Container()
            .width(26)
            .height(26)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @safe {
                if (onChange !is null)
                    onChange(false, currentColor);
            }),
        (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe
        {
            list.fillRoundedRect(x, y, w, h, 5f, tokens.colors.mutedBackground);
            list.line(x + 6f, y + h - 6f, x + w - 6f, y + 6f, 1.8f, tokens.colors.secondaryLabel);
            list.strokeRect(x, y, w, h,
                !enabled ? tokens.colors.focusRing
                    : chromaButtonBorder(tokens.colors.controlBorder, tokens.chroma),
                !enabled ? 2f : 1f, 5f);
        }
    );
    squares ~= hintTooltip(noneSquare, "None (Neutral)");

    // 2. Preset color squares
    bool matchedPreset = false;
    foreach (ref p; defaultAccentPresets)
    {
        const bool isSel = enabled
            && p.color.r == currentColor.r
            && p.color.g == currentColor.g
            && p.color.b == currentColor.b;
        if (isSel)
            matchedPreset = true;
        auto sq = ColorSwatchSquare(p.color, 26f, isSel,
            makeAccentPresetClick(onChange, wheelState, p.color), 5f);
        squares ~= hintTooltip(sq, p.name);
    }

    // 3. Custom color wheel toggle button (rainbow border square)
    const bool wheelOpen = wheelState !is null && wheelState.customDialogOpen;
    auto customBtn = hintCustomPaint(
        Container()
            .width(26)
            .height(26)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @trusted {
                if (wheelState !is null)
                {
                    if (!wheelState.customDialogOpen)
                        wheelState.syncFromColor(currentColor);
                    wheelState.customDialogOpen = !wheelState.customDialogOpen;
                }
                if (onChange !is null)
                    onChange(enabled, currentColor);
            }),
        (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @safe
        {
            const float cx = x + w * 0.5f;
            const float cy = y + h * 0.5f;
            list.fillRoundedRect(x, y, w, h, 5f, tokens.colors.controlBackground);
            foreach (k; 0 .. 6)
            {
                import std.math : cos, sin, PI;
                const float ang = k * (2.0f * cast(float) PI / 6.0f);
                list.fillCircle(cx + cos(ang) * 6.5f, cy + sin(ang) * 6.5f, 3.0f,
                    hslToRgb(k / 6.0f, 0.85f, 0.55f));
            }
            if (enabled && !matchedPreset)
                list.fillCircle(cx, cy, 3.8f, currentColor);
            list.strokeRect(x, y, w, h,
                (wheelOpen || (enabled && !matchedPreset))
                    ? tokens.colors.focusRing
                    : chromaButtonBorder(tokens.colors.controlBorder, tokens.chroma),
                (wheelOpen || (enabled && !matchedPreset)) ? 2f : 1f, 5f);
        }
    );
    squares ~= hintTooltip(customBtn, "Custom color wheel…");

    Widget[] outKids = [
        HStack(squares).spacing(8).flexWrap(FlexWrap.Wrap).width(Length.percent(100))
            .marginTop(2f).marginBottom(2f).alignItems(AlignItems.Center)
    ];

    if (wheelOpen && wheelState !is null)
    {
        auto liveCol = wheelState.previewColor();
        outKids ~= hintSurface(
            HStack(
                ColorWheelWidget(wheelState, 136f, (ColorRgba picked) @safe {
                    if (onChange !is null)
                        onChange(true, picked);
                }),
                VStack(
                    HStack(
                        ColorSwatchSquare(liveCol, 32f, false, null, 6f),
                        VStack(
                            Label("Custom accent", LabelStyle.headline).margin(0),
                            Label(colorToHex(liveCol), LabelStyle.caption).margin(0)
                        ).spacing(1)
                    ).spacing(8).alignItems(AlignItems.Center),
                    StyledButton("Done", ButtonVariant.bordered, () @trusted {
                        wheelState.customDialogOpen = false;
                        if (onChange !is null)
                            onChange(true, wheelState.previewColor());
                    }).margin(0)
                ).spacing(10).alignItems(AlignItems.Start)
            ).spacing(16).padding(12).alignItems(AlignItems.Center),
            SurfaceRole.muted, true, 8f);
    }

    return VStack(outKids).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Start);
}

unittest
{
    import std.math : fabs;
    auto st = new ColorPickerState();
    pickColorWheelPoint(st, 160f, 80f, 160f); // right edge -> hue ~0, sat ~1
    assert(st.hue < 0.02f || st.hue > 0.98f);
    assert(fabs(st.sat - 1.0f) < 0.01f);
    pickColorWheelPoint(st, 80f, 80f, 160f); // center -> sat 0
    assert(fabs(st.sat) < 0.01f);
}
