/// Pure color math, luminance, contrast, HSL conversion, and light/dark sticky-note palettes.
module dui.color;

import dew;
import std.algorithm : clamp, max, min;
import std.format : format;
import std.math : atan2, cbrt, cos, fabs, pow, sin, sqrt, PI;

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

/// Highest sRGB channel for ordinary near-neutral light ink on dark surfaces.
enum ubyte darkModeTextCeiling = 216;

/// Near-neutral light ink used on dark surfaces, including text fields.
ColorRgba darkModeContrastInk() @safe @nogc pure nothrow
{
    return ColorRgba.rgb(212, 212, 216);
}

/// Pick crisp dark ink or light ink depending on background luminance.
ColorRgba contrastTextFor(ColorRgba bg) @safe @nogc pure nothrow
{
    return relativeLuminance(bg) > 0.54f
        ? ColorRgba.rgb(18, 18, 22)
        : darkModeContrastInk();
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

/// Perceptual cylindrical Oklab color (`l` in `[0, 1]`, `c >= 0`, `h` in degrees `[0, 360)`).
struct Oklch
{
    float l = 0.0f;
    float c = 0.0f;
    float h = 0.0f;
    float a = 1.0f;
}

private float srgbChannelToLinear(float s) @safe @nogc pure nothrow
{
    s = clamp(s, 0.0f, 1.0f);
    return s <= 0.04045f ? (s / 12.92f) : pow((s + 0.055f) / 1.055f, 2.4f);
}

private float linearChannelToSrgb(float l) @safe @nogc pure nothrow
{
    l = clamp(l, 0.0f, 1.0f);
    return l <= 0.0031308f ? (l * 12.92f) : (1.055f * pow(l, 1.0f / 2.4f) - 0.055f);
}

/// WCAG 2.1 linearized relative luminance in `[0, 1]`.
float wcagLuminance(ColorRgba c) @safe @nogc pure nothrow
{
    return 0.2126f * srgbChannelToLinear(c.r / 255.0f)
        + 0.7152f * srgbChannelToLinear(c.g / 255.0f)
        + 0.0722f * srgbChannelToLinear(c.b / 255.0f);
}

/// WCAG 2.1 contrast ratio in `[1, 21]`.
float contrastRatio(ColorRgba a, ColorRgba b) @safe @nogc pure nothrow
{
    const float la = wcagLuminance(a);
    const float lb = wcagLuminance(b);
    const float hi = max(la, lb);
    const float lo = min(la, lb);
    return (hi + 0.05f) / (lo + 0.05f);
}

/// Convert sRGB `ColorRgba` to perceptual `Oklch`.
Oklch rgbToOklch(ColorRgba col) @safe @nogc pure nothrow
{
    const float r = srgbChannelToLinear(col.r / 255.0f);
    const float g = srgbChannelToLinear(col.g / 255.0f);
    const float b = srgbChannelToLinear(col.b / 255.0f);

    const float l = cbrt(0.4122214708f * r + 0.5363325363f * g + 0.0514459929f * b);
    const float m = cbrt(0.2119034982f * r + 0.6806995451f * g + 0.1073969566f * b);
    const float s = cbrt(0.0883024619f * r + 0.2817188376f * g + 0.6299787005f * b);

    const float L = 0.2104542553f * l + 0.7936177850f * m - 0.0040720468f * s;
    const float A = 1.9779984951f * l - 2.4285922050f * m + 0.4505937099f * s;
    const float B = 0.0259040371f * l + 0.7827717662f * m - 0.8086757660f * s;

    const float C = sqrt(A * A + B * B);
    float H = C < 1e-6f ? 0.0f : atan2(B, A) * (180.0f / PI);
    if (H < 0.0f)
        H += 360.0f;
    return Oklch(L, C, H, col.a / 255.0f);
}

private void oklchToLinearRgbUnclamped(float L, float C, float hDeg,
    out float r, out float g, out float b) @safe @nogc pure nothrow
{
    const float hRad = hDeg * (PI / 180.0f);
    const float A = C * cos(hRad);
    const float B = C * sin(hRad);

    const float l_ = L + 0.3963377774f * A + 0.2158037573f * B;
    const float m_ = L - 0.1055613458f * A - 0.0638541728f * B;
    const float s_ = L - 0.0894841775f * A - 1.2914855480f * B;

    const float l = l_ * l_ * l_;
    const float m = m_ * m_ * m_;
    const float s = s_ * s_ * s_;

    r = +4.0767416621f * l - 3.3077115913f * m + 0.2309699292f * s;
    g = -1.2684380046f * l + 2.6097574011f * m - 0.3413193965f * s;
    b = -0.0041960863f * l - 0.7034186147f * m + 1.7076147010f * s;
}

/// Convert perceptual `Oklch` to gamut-mapped sRGB `ColorRgba` (binary-searches chroma to preserve hue & lightness).
ColorRgba oklchToRgb(Oklch ok) @safe @nogc pure nothrow
{
    const float L = clamp(ok.l, 0.0f, 1.0f);
    const ubyte alpha = cast(ubyte) clamp(ok.a * 255.0f + 0.5f, 0.0f, 255.0f);
    if (L <= 0.0f)
        return ColorRgba(0, 0, 0, alpha);
    if (L >= 1.0f)
        return ColorRgba(255, 255, 255, alpha);

    float h = ok.h;
    while (h < 0.0f) h += 360.0f;
    while (h >= 360.0f) h -= 360.0f;
    float c = ok.c > 0.0f ? ok.c : 0.0f;

    float r, g, b;
    oklchToLinearRgbUnclamped(L, c, h, r, g, b);
    const bool inGamut = (r >= 0.0f && r <= 1.0f && g >= 0.0f && g <= 1.0f && b >= 0.0f && b <= 1.0f);
    if (!inGamut && c > 1e-4f)
    {
        float lo = 0.0f;
        float hi = c;
        foreach (_; 0 .. 12)
        {
            const float mid = (lo + hi) * 0.5f;
            oklchToLinearRgbUnclamped(L, mid, h, r, g, b);
            if (r >= 0.0f && r <= 1.0f && g >= 0.0f && g <= 1.0f && b >= 0.0f && b <= 1.0f)
                lo = mid;
            else
                hi = mid;
        }
        oklchToLinearRgbUnclamped(L, lo, h, r, g, b);
    }

    return ColorRgba(
        cast(ubyte) clamp(linearChannelToSrgb(r) * 255.0f + 0.5f, 0.0f, 255.0f),
        cast(ubyte) clamp(linearChannelToSrgb(g) * 255.0f + 0.5f, 0.0f, 255.0f),
        cast(ubyte) clamp(linearChannelToSrgb(b) * 255.0f + 0.5f, 0.0f, 255.0f),
        alpha);
}

/// Generate a Material-style tonal stop from `seed` at perceptual tone `tone01` (`0` = black .. `1` = white).
ColorRgba oklchTonalStop(ColorRgba seed, float tone01, float chromaScale = 1.0f) @safe @nogc pure nothrow
{
    const float L = clamp(tone01, 0.0f, 1.0f);
    const auto base = rgbToOklch(seed);
    const float c = max(0.0f, base.c * chromaScale);
    return oklchToRgb(Oklch(L, c, base.h, seed.a / 255.0f));
}

/// Gently tint a neutral surface with `seed`'s hue in OKLCH while preserving exact lightness.
ColorRgba applyPerceptualTint(ColorRgba baseNeutral, ColorRgba seed,
    float chromaCap = 0.028f, float strength = 1.0f) @safe @nogc pure nothrow
{
    const float s = clamp(strength, 0.0f, 1.0f);
    if (s <= 0.0f || chromaCap <= 0.0f)
        return baseNeutral;
    const auto base = rgbToOklch(baseNeutral);
    const auto src = rgbToOklch(seed);
    if (src.c < 0.004f)
        return baseNeutral;
    const float targetC = min(src.c * 0.25f, chromaCap) * s;
    return oklchToRgb(Oklch(base.l, max(base.c, targetC), src.h, base.a));
}

/// Adjust `fg`'s perceptual OKLCH lightness (preserving hue and chroma as much as possible)
/// until `contrastRatio(result, bg) >= minRatio`. Returns `fg` unchanged if it already passes.
ColorRgba ensureMinContrast(ColorRgba fg, ColorRgba bg, float minRatio) @safe @nogc pure nothrow
{
    if (contrastRatio(fg, bg) >= minRatio)
        return fg;
    const auto base = rgbToOklch(fg);
    const bool bgIsLight = wcagLuminance(bg) > 0.179f;
    float lo = bgIsLight ? 0.0f : base.l;
    float hi = bgIsLight ? base.l : 1.0f;
    ColorRgba best = bgIsLight ? ColorRgba(0, 0, 0, fg.a) : ColorRgba(255, 255, 255, fg.a);
    if (contrastRatio(best, bg) < minRatio)
        return best;
    foreach (_; 0 .. 14)
    {
        const float mid = (lo + hi) * 0.5f;
        const cand = oklchToRgb(Oklch(mid, base.c, base.h, base.a));
        if (contrastRatio(cand, bg) >= minRatio)
        {
            best = cand;
            if (bgIsLight)
                lo = mid;
            else
                hi = mid;
        }
        else
        {
            if (bgIsLight)
                hi = mid;
            else
                lo = mid;
        }
    }
    return best;
}

unittest
{
    // Round-trip accuracy across representative sRGB colors (<= 1 LSB per channel).
    const ColorRgba[5] samples = [
        ColorRgba.rgb(103, 80, 164),
        ColorRgba.rgb(75, 139, 255),
        ColorRgba.rgb(15, 157, 88),
        ColorRgba.rgb(233, 30, 99),
        ColorRgba.rgb(245, 245, 248),
    ];
    foreach (s; samples)
    {
        const rt = oklchToRgb(rgbToOklch(s));
        assert(fabs(cast(float) rt.r - s.r) <= 1.5f);
        assert(fabs(cast(float) rt.g - s.g) <= 1.5f);
        assert(fabs(cast(float) rt.b - s.b) <= 1.5f);
    }

    // Tonal stops are strictly monotonic in WCAG luminance.
    const seed = ColorRgba.rgb(75, 139, 255);
    float prevLum = -1.0f;
    foreach (i; 0 .. 11)
    {
        const t = i / 10.0f;
        const lum = wcagLuminance(oklchTonalStop(seed, t));
        assert(lum >= prevLum - 1e-4f);
        prevLum = lum;
    }

    // Contrast ratio sanity.
    assert(contrastRatio(ColorRgba.rgb(255, 255, 255), ColorRgba.rgb(0, 0, 0)) > 20.9f);
    assert(contrastRatio(ColorRgba.rgb(120, 120, 120), ColorRgba.rgb(120, 120, 120)) < 1.01f);

    // Perceptual tint preserves neutral lightness while adding subtle hue chroma.
    const neutral = ColorRgba.rgb(246, 247, 249);
    const tinted = applyPerceptualTint(neutral, ColorRgba.rgb(103, 80, 164), 0.03f, 1.0f);
    assert(fabs(rgbToOklch(tinted).l - rgbToOklch(neutral).l) < 0.02f);
    assert(rgbToOklch(tinted).c > rgbToOklch(neutral).c);
}

unittest
{
    const darkYellow = resolveStickyThemeColor(defaultStickyColors[0].light, true);
    assert(relativeLuminance(darkYellow) < 0.35f);
    const ink = contrastTextFor(darkYellow);
    assert(ink.r <= darkModeTextCeiling && ink.g <= darkModeTextCeiling && ink.b <= darkModeTextCeiling);
    assert(relativeLuminance(ink) > 0.6f);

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
