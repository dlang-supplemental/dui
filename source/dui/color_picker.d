/// Reusable color swatch square, light/dark sticky-note color math, and dropdown + custom color picker.
module dui.color_picker;

import dew;
import dui.components;
import dui.icons_lucide;
import dui.overlay;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : clamp, max, min;
import std.format : format;
import std.math : fabs;

/// Light/dark paired color spec: light pastel -> rich deep-tinted dark variant preserving hue & >= 7:1 text contrast.
struct StickyColorSpec
{
    string id;
    string name;
    ColorRgba light;
    ColorRgba dark;
}

static immutable StickyColorSpec[8] defaultStickyColors = [
    StickyColorSpec("yellow",   "Butter",   ColorRgba(255, 249, 196, 255), ColorRgba(66, 56, 24, 255)),
    StickyColorSpec("blue",     "Sky",      ColorRgba(214, 236, 255, 255), ColorRgba(26, 48, 72, 255)),
    StickyColorSpec("green",    "Mint",     ColorRgba(218, 250, 224, 255), ColorRgba(26, 60, 42, 255)),
    StickyColorSpec("pink",     "Rose",     ColorRgba(255, 224, 234, 255), ColorRgba(68, 30, 46, 255)),
    StickyColorSpec("lavender", "Lavender", ColorRgba(236, 226, 255, 255), ColorRgba(48, 36, 74, 255)),
    StickyColorSpec("peach",    "Peach",    ColorRgba(255, 232, 212, 255), ColorRgba(70, 44, 26, 255)),
    StickyColorSpec("seafoam",  "Seafoam",  ColorRgba(214, 246, 244, 255), ColorRgba(22, 58, 58, 255)),
    StickyColorSpec("slate",    "Slate",    ColorRgba(241, 243, 247, 255), ColorRgba(38, 41, 48, 255)),
];

/// Compute relative luminance (0..1) in sRGB approximation.
float relativeLuminance(ColorRgba c) @safe @nogc pure nothrow
{
    return (0.2126f * c.r + 0.7152f * c.g + 0.0722f * c.b) / 255.0f;
}

/// Pick crisp dark ink or light ink depending on background luminance.
ColorRgba contrastTextFor(ColorRgba bg) @safe @nogc pure nothrow
{
    return relativeLuminance(bg) > 0.54f
        ? ColorRgba.rgb(18, 18, 22)
        : ColorRgba.rgb(246, 247, 250);
}

/// Derive a dark-theme or light-theme variant for any arbitrary base `ColorRgba` (including custom colors).
ColorRgba resolveStickyThemeColor(ColorRgba base, bool isDark) @safe @nogc pure nothrow
{
    foreach (ref spec; defaultStickyColors)
    {
        if ((spec.light.r == base.r && spec.light.g == base.g && spec.light.b == base.b)
            || (spec.dark.r == base.r && spec.dark.g == base.g && spec.dark.b == base.b))
            return isDark ? spec.dark : spec.light;
    }
    const lum = relativeLuminance(base);
    if (isDark && lum > 0.52f)
    {
        // Map bright pastel into rich dark-mode surface preserving hue/saturation
        float h, s, l;
        rgbToHsl(base, h, s, l);
        return hslToRgb(h, clamp(s * 0.65f, 0.10f, 0.55f), 0.19f);
    }
    if (!isDark && lum < 0.35f)
    {
        float h, s, l;
        rgbToHsl(base, h, s, l);
        return hslToRgb(h, clamp(s * 0.75f, 0.12f, 0.72f), 0.90f);
    }
    return base;
}

string colorToHex(ColorRgba c) @safe
{
    return format("#%02X%02X%02X", c.r, c.g, c.b);
}

bool tryParseHexColor(const(char)[] s, out ColorRgba col) @safe @nogc pure nothrow
{
    if (!s.length) return false;
    if (s[0] == '#') s = s[1 .. $];
    if (s.length != 6) return false;
    static int hex(char ch) @safe @nogc pure nothrow
    {
        if (ch >= '0' && ch <= '9') return ch - '0';
        if (ch >= 'a' && ch <= 'f') return 10 + ch - 'a';
        if (ch >= 'A' && ch <= 'F') return 10 + ch - 'A';
        return -1;
    }
    int[6] d;
    foreach (i; 0 .. 6)
    {
        d[i] = hex(s[i]);
        if (d[i] < 0) return false;
    }
    col = ColorRgba.rgb(cast(ubyte)(d[0] * 16 + d[1]),
        cast(ubyte)(d[2] * 16 + d[3]), cast(ubyte)(d[4] * 16 + d[5]));
    return true;
}

void rgbToHsl(ColorRgba c, out float h, out float s, out float l) @safe @nogc pure nothrow
{
    const float r = c.r / 255.0f;
    const float g = c.g / 255.0f;
    const float b = c.b / 255.0f;
    const float mx = max(r, max(g, b));
    const float mn = min(r, min(g, b));
    l = (mx + mn) * 0.5f;
    if (mx == mn)
    {
        h = 0;
        s = 0;
        return;
    }
    const float d = mx - mn;
    s = l > 0.5f ? d / (2.0f - mx - mn) : d / (mx + mn);
    if (mx == r)
        h = (g - b) / d + (g < b ? 6.0f : 0.0f);
    else if (mx == g)
        h = (b - r) / d + 2.0f;
    else
        h = (r - g) / d + 4.0f;
    h /= 6.0f;
}

ColorRgba hslToRgb(float h, float s, float l) @safe @nogc pure nothrow
{
    h = h - cast(int) h;
    if (h < 0) h += 1.0f;
    s = clamp(s, 0.0f, 1.0f);
    l = clamp(l, 0.0f, 1.0f);
    if (s == 0)
    {
        const ubyte v = cast(ubyte) clamp(l * 255.0f + 0.5f, 0.0f, 255.0f);
        return ColorRgba.rgb(v, v, v);
    }
    static float hue2rgb(float p, float q, float t) @safe @nogc pure nothrow
    {
        if (t < 0) t += 1;
        if (t > 1) t -= 1;
        if (t < 1.0f / 6.0f) return p + (q - p) * 6.0f * t;
        if (t < 0.5f) return q;
        if (t < 2.0f / 3.0f) return p + (q - p) * (2.0f / 3.0f - t) * 6.0f;
        return p;
    }
    const float q = l < 0.5f ? l * (1.0f + s) : (l + s - l * s);
    const float p = 2.0f * l - q;
    return ColorRgba.rgb(
        cast(ubyte) clamp(hue2rgb(p, q, h + 1.0f / 3.0f) * 255.0f + 0.5f, 0.0f, 255.0f),
        cast(ubyte) clamp(hue2rgb(p, q, h) * 255.0f + 0.5f, 0.0f, 255.0f),
        cast(ubyte) clamp(hue2rgb(p, q, h - 1.0f / 3.0f) * 255.0f + 0.5f, 0.0f, 255.0f));
}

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

unittest
{
    const darkYellow = resolveStickyThemeColor(defaultStickyColors[0].light, true);
    assert(relativeLuminance(darkYellow) < 0.35f);
    const ink = contrastTextFor(darkYellow);
    assert(relativeLuminance(ink) > 0.8f);
}
