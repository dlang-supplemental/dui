/// Pure color math, luminance, contrast, HSL conversion, and light/dark sticky-note palettes.
module dui.color;

import dew;
import std.algorithm : clamp, max, min;
import std.format : format;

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

/// Apply hue and saturation from `chromaSource` onto the lightness (luma) of `baseLuma`.
/// Preserves light/dark contrast hierarchy while tinting monochrome luma controls with brand chroma.
ColorRgba applyChromaToLuma(ColorRgba baseLuma, ColorRgba chromaSource, float strength = 1.0f) @safe @nogc pure nothrow
{
    if (strength <= 0.0f)
        return baseLuma;
    strength = clamp(strength, 0.0f, 1.0f);
    float bh, bs, bl;
    rgbToHsl(baseLuma, bh, bs, bl);
    float ch, cs, cl;
    rgbToHsl(chromaSource, ch, cs, cl);
    if (cs < 0.01f)
        return baseLuma;
    const float outS = clamp(bs + (cs - bs) * strength, 0.0f, 1.0f);
    auto rgb = hslToRgb(ch, outS, bl);
    rgb.a = baseLuma.a;
    return rgb;
}

unittest
{
    const darkYellow = resolveStickyThemeColor(defaultStickyColors[0].light, true);
    assert(relativeLuminance(darkYellow) < 0.35f);
    const ink = contrastTextFor(darkYellow);
    assert(relativeLuminance(ink) > 0.8f);

    // applyChromaToLuma preserves identity at strength == 0 and preserves lightness hierarchy at full strength
    const baseDarkBorder = ColorRgba.rgb(92, 92, 102);
    const baseLightBorder = ColorRgba.rgb(180, 180, 190);
    const magenta = ColorRgba.rgb(224, 36, 154);
    assert(applyChromaToLuma(baseDarkBorder, magenta, 0.0f) == baseDarkBorder);

    const tintedDark = applyChromaToLuma(baseDarkBorder, magenta, 0.85f);
    const tintedLight = applyChromaToLuma(baseLightBorder, magenta, 0.85f);
    assert(tintedDark.r > tintedDark.g && tintedDark.b > tintedDark.g);
    assert(tintedLight.r > tintedLight.g && tintedLight.b > tintedLight.g);
    float h0, s0, l0, h1, s1, l1;
    rgbToHsl(baseDarkBorder, h0, s0, l0);
    rgbToHsl(tintedDark, h1, s1, l1);
    assert(l1 >= l0 - 0.02f && l1 <= l0 + 0.02f);
}
