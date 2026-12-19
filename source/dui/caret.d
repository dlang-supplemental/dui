/// Configurable text caret / I-beam system for `dui`:
/// - Blink toggle with configurable hold & toggle period
/// - Bottom-up bright linear shimmer overlay sweep
/// - Color modes: `themeText` (black-on-light / white-on-dark), `accent` (e.g. Notorious blue),
///   `custom`, `autoCircular` (modular circular addition with contrast floor), and
///   `autoOverlay` (luminance-driven darken/lighten overlay)
/// - Exact WCAG 2.1 contrast ratio math & warning diagnostics
/// - Sampling scopes: field background, text-box average, behind-caret average, and per-pixel strips
module dui.caret;

import dew;
import dui.anim : AnimationRegistry;
import dui.components : Badge, BadgeVariant, Label, VectorIcon;
import dui.icons_lucide : lucideShield;
import dui.theme : LabelStyle, ThemeColors;
import std.algorithm : clamp, max, min;
import std.format : format;
import std.math : fabs, pow;

/// Caret color resolution mode.
enum CaretColorMode : ubyte
{
    themeText,     /// High-contrast black on light / white on dark (`colors.label`)
    accent,        /// Theme accent / focus ring (e.g. Notorious blue)
    custom,        /// User-selected `customColor`
    autoCircular,  /// Circular channel addition `(c + 128) % 256` with WCAG >= 4.5:1 guarantee
    autoOverlay,   /// Luminance-driven darken on bright / lighten on dark with WCAG >= 4.5:1 guarantee
}

/// Background color sampling scope used when resolving contrast or auto-color.
enum CaretSampleScope : ubyte
{
    fieldBackground,     /// Single fill color of the TextField
    textBoxAverage,      /// Average RGBA across the entire TextField buffer
    behindCaretAverage,  /// Average RGBA strictly behind the caret rectangle
    perPixel,            /// Vertical strips sampled directly behind each caret segment
}

/// Complete caret styling & animation configuration.
struct CaretStyle
{
    bool blink = true;
    uint blinkHoldMs = 500;
    uint blinkPeriodMs = 530;

    bool shimmer = false;
    float shimmerPeriodMs = 1400f;
    float shimmerStrength = 0.75f;

    CaretColorMode colorMode = CaretColorMode.themeText;
    ColorRgba customColor = ColorRgba.rgb(59, 130, 246);
    CaretSampleScope sampleScope = CaretSampleScope.fieldBackground;

    float width = 1.5f;
    /// Minimum WCAG 2.1 non-text UI component contrast ratio (default 3.0:1).
    float minContrastRatio = 3.0f;

    static CaretStyle classic() @safe @nogc pure nothrow
    {
        return CaretStyle.init;
    }

    static CaretStyle notorious() @safe @nogc pure nothrow
    {
        CaretStyle s;
        s.colorMode = CaretColorMode.accent;
        s.blink = true;
        return s;
    }

    static CaretStyle autoHighContrast(CaretSampleScope scope_ = CaretSampleScope.behindCaretAverage) @safe @nogc pure nothrow
    {
        CaretStyle s;
        s.colorMode = CaretColorMode.autoCircular;
        s.sampleScope = scope_;
        s.blink = true;
        return s;
    }

    static CaretStyle autoLuminanceOverlay(CaretSampleScope scope_ = CaretSampleScope.behindCaretAverage) @safe @nogc pure nothrow
    {
        CaretStyle s;
        s.colorMode = CaretColorMode.autoOverlay;
        s.sampleScope = scope_;
        s.blink = true;
        return s;
    }

    static CaretStyle shimmering(ColorRgba color = ColorRgba.rgb(59, 130, 246)) @safe @nogc pure nothrow
    {
        CaretStyle s;
        s.colorMode = CaretColorMode.custom;
        s.customColor = color;
        s.shimmer = true;
        s.blink = true;
        return s;
    }
}

/// Exact WCAG 2.1 relative luminance in linear light (`0.0 .. 1.0`).
float wcagRelativeLuminance(ColorRgba c) @safe @nogc pure nothrow
{
    static float toLinear(ubyte ch) @safe @nogc pure nothrow
    {
        const s = ch / 255.0f;
        return s <= 0.04045f ? (s / 12.92f) : pow((s + 0.055f) / 1.055f, 2.4f);
    }
    return 0.2126f * toLinear(c.r) + 0.7152f * toLinear(c.g) + 0.0722f * toLinear(c.b);
}

/// Exact WCAG 2.1 contrast ratio (`1.0 .. 21.0`).
float contrastRatio(ColorRgba a, ColorRgba b) @safe @nogc pure nothrow
{
    const l1 = wcagRelativeLuminance(a);
    const l2 = wcagRelativeLuminance(b);
    const hi = max(l1, l2);
    const lo = min(l1, l2);
    return (hi + 0.05f) / (lo + 0.05f);
}

struct CaretContrastReport
{
    float ratio = 1.0f;
    bool passesUiComponent; /// >= minRatio (default 3.0:1)
    bool passesTextAA;      /// >= 4.5:1
    bool passesAAA;         /// >= 7.0:1
    string warning;
    ColorRgba suggestedColor;
}

/// Evaluate WCAG contrast for a caret color against `background` and produce an actionable warning if low.
CaretContrastReport checkCaretContrast(ColorRgba caretColor, ColorRgba background,
    float minRatio = 3.0f) @safe
{
    CaretContrastReport r;
    r.ratio = contrastRatio(caretColor, background);
    r.passesUiComponent = r.ratio >= minRatio;
    r.passesTextAA = r.ratio >= 4.5f;
    r.passesAAA = r.ratio >= 7.0f;
    r.suggestedColor = autoOverlayCaretColor(background);
    if (!r.passesUiComponent)
    {
        r.warning = format("Low caret contrast %.2f:1 (minimum %.1f:1 recommended against background #%02X%02X%02X).",
            r.ratio, minRatio, background.r, background.g, background.b);
    }
    return r;
}

/// Circular modular channel addition `(c + 128) % 256` with mid-gray escape push so contrast
/// against `bg` is guaranteed >= 4.5:1 for every possible sRGB background (including `#808080`).
ColorRgba autoCircularCaretColor(ColorRgba bg) @safe @nogc pure nothrow
{
    auto cand = ColorRgba.rgb(
        cast(ubyte)((bg.r + 128) % 256),
        cast(ubyte)((bg.g + 128) % 256),
        cast(ubyte)((bg.b + 128) % 256));
    if (contrastRatio(cand, bg) >= 4.5f)
        return cand;

    // Mid-gray escape push toward whichever extreme (black or white) achieves stronger contrast.
    const bgLum = wcagRelativeLuminance(bg);
    const white = ColorRgba.rgb(255, 255, 255);
    const black = ColorRgba.rgb(0, 0, 0);
    const target = contrastRatio(white, bg) >= contrastRatio(black, bg) ? white : black;

    foreach (step; 1 .. 9)
    {
        const t = step / 8.0f;
        const mixed = ColorRgba.rgb(
            cast(ubyte)(cand.r + (target.r - cand.r) * t),
            cast(ubyte)(cand.g + (target.g - cand.g) * t),
            cast(ubyte)(cand.b + (target.b - cand.b) * t));
        if (contrastRatio(mixed, bg) >= 4.5f)
            return mixed;
    }
    return bgLum > 0.179f ? black : white;
}

/// Luminance-driven darken (on bright bg) / lighten (on dark bg) overlay color guaranteed >= 4.5:1.
ColorRgba autoOverlayCaretColor(ColorRgba bg) @safe @nogc pure nothrow
{
    const white = ColorRgba.rgb(255, 255, 255);
    const black = ColorRgba.rgb(0, 0, 0);
    const useDarken = wcagRelativeLuminance(bg) >= 0.179f;
    const target = useDarken ? black : white;
    foreach (step; 7 .. 11)
    {
        const t = step / 10.0f;
        const mixed = ColorRgba.rgb(
            cast(ubyte)(bg.r + (target.r - bg.r) * t),
            cast(ubyte)(bg.g + (target.g - bg.g) * t),
            cast(ubyte)(bg.b + (target.b - bg.b) * t));
        if (contrastRatio(mixed, bg) >= 4.5f)
            return mixed;
    }
    return target;
}

/// Average unpremultiplied RGBA8 pixels within rectangle `[x0, x1) x [y0, y1)`.
ColorRgba sampleRgbaAverage(const(ubyte)[] rgba, uint imgW, uint imgH,
    int x0, int y0, int x1, int y1, ColorRgba fallback = ColorRgba.rgb(255, 255, 255)) @safe @nogc pure nothrow
{
    if (!rgba.length || imgW == 0 || imgH == 0 || rgba.length < cast(size_t) imgW * imgH * 4)
        return fallback;
    const sx0 = clamp(x0, 0, cast(int) imgW - 1);
    const sy0 = clamp(y0, 0, cast(int) imgH - 1);
    const sx1 = clamp(x1, sx0 + 1, cast(int) imgW);
    const sy1 = clamp(y1, sy0 + 1, cast(int) imgH);
    ulong sr = 0, sg = 0, sb = 0, cnt = 0;
    foreach (y; sy0 .. sy1)
    {
        const rowOff = cast(size_t) y * imgW * 4;
        foreach (x; sx0 .. sx1)
        {
            const off = rowOff + cast(size_t) x * 4;
            sr += rgba[off];
            sg += rgba[off + 1];
            sb += rgba[off + 2];
            cnt++;
        }
    }
    if (!cnt)
        return fallback;
    return ColorRgba.rgb(cast(ubyte)(sr / cnt), cast(ubyte)(sg / cnt), cast(ubyte)(sb / cnt));
}

/// Resolve caret color for `style` against `bg` and populate `report`.
ColorRgba resolveCaretColor(const ref CaretStyle style, ColorRgba bg, const ref ThemeColors colors,
    out CaretContrastReport report) @safe
{
    ColorRgba chosen;
    final switch (style.colorMode)
    {
    case CaretColorMode.themeText:
        chosen = wcagRelativeLuminance(bg) >= 0.179f
            ? ColorRgba.rgb(18, 18, 22)
            : ColorRgba.rgb(248, 250, 252);
        break;
    case CaretColorMode.accent:
        chosen = colors.focusRing;
        break;
    case CaretColorMode.custom:
        chosen = style.customColor;
        break;
    case CaretColorMode.autoCircular:
        chosen = autoCircularCaretColor(bg);
        break;
    case CaretColorMode.autoOverlay:
        chosen = autoOverlayCaretColor(bg);
        break;
    }
    report = checkCaretContrast(chosen, bg, style.minContrastRatio);
    return chosen;
}

/// Compute the bottom-up shimmer band Y coordinate given `phase01` (`0` = bottom, `1` = top).
float shimmerBandTopY(float caretY, float caretH, float bandH, float phase01) @safe @nogc pure nothrow
{
    const p = clamp(phase01, 0.0f, 1.0f);
    return (caretY + caretH) - p * (caretH + bandH);
}

/// Paint an I-beam caret with optional sampling scope (`textBoxAverage` / `behindCaretAverage` / `perPixel`)
/// and optional bottom-up bright linear shimmer overlay sweep.
void paintCaret(ref DisplayList list, float cx, float cy, float h,
    const ref CaretStyle style, ColorRgba fieldBg, const ref ThemeColors colors,
    float shimmerPhase01 = -1f, const(ubyte)[] bgRgba = null, uint bgW = 0, uint bgH = 0,
    float bgOriginX = 0, float bgOriginY = 0) @safe
{
    const cw = style.width > 0.5f ? style.width : 1.5f;
    if (h <= 0)
        return;

    const bool hasBuf = bgRgba.length >= cast(size_t) bgW * bgH * 4 && bgW > 0 && bgH > 0;
    if (style.sampleScope == CaretSampleScope.perPixel && hasBuf)
    {
        const strips = max(1, min(cast(int) h, 24));
        const stripH = h / strips;
        foreach (s; 0 .. strips)
        {
            const sy = cy + s * stripH;
            const px = cast(int)(cx - bgOriginX);
            const py = cast(int)(sy - bgOriginY);
            const avg = sampleRgbaAverage(bgRgba, bgW, bgH, px, py, px + cast(int) max(1f, cw), py + cast(int) max(1f, stripH), fieldBg);
            CaretContrastReport rep;
            const col = resolveCaretColor(style, avg, colors, rep);
            list.fillRect(cx, sy, cw, stripH + 0.25f, col);
        }
    }
    else
    {
        ColorRgba effectiveBg = fieldBg;
        if (hasBuf)
        {
            if (style.sampleScope == CaretSampleScope.textBoxAverage)
            {
                effectiveBg = sampleRgbaAverage(bgRgba, bgW, bgH, 0, 0, cast(int) bgW, cast(int) bgH, fieldBg);
            }
            else if (style.sampleScope == CaretSampleScope.behindCaretAverage)
            {
                const px = cast(int)(cx - bgOriginX);
                const py = cast(int)(cy - bgOriginY);
                effectiveBg = sampleRgbaAverage(bgRgba, bgW, bgH,
                    px - 1, py, px + cast(int) max(2f, cw + 1f), py + cast(int) max(1f, h), fieldBg);
            }
        }
        CaretContrastReport rep;
        const baseColor = resolveCaretColor(style, effectiveBg, colors, rep);
        list.fillRect(cx, cy, cw, h, baseColor);
    }

    if (style.shimmer)
    {
        const phase = shimmerPhase01 >= 0f
            ? clamp(shimmerPhase01, 0f, 1f)
            : AnimationRegistry.shimmerPhase(style.shimmerPeriodMs > 0 ? style.shimmerPeriodMs : 1400f);
        const bandH = max(4.0f, h * 0.45f);
        const bandTop = shimmerBandTopY(cy, h, bandH, phase);
        const ubyte alpha = cast(ubyte) clamp(style.shimmerStrength * 230f, 0f, 255f);
        const highlight = ColorRgba.rgba(255, 255, 255, alpha);
        const transparent = ColorRgba.rgba(255, 255, 255, 0);

        list.clipPush(cx, cy, cw, h);
        scope (exit)
            list.clipPop();
        // Bottom-up bright linear sweep overlay (gradient angle 270 deg = bright core moving upward).
        list.fillGradientRoundedRect(cx, bandTop, cw, bandH, 0f, highlight, transparent, 270f);
    }
}

/// Reusable warning badge surfaced in Settings when a user-chosen caret color fails WCAG contrast.
Widget CaretContrastBadge(const ref CaretContrastReport report) @safe
{
    if (report.passesUiComponent)
        return Badge(format("Contrast %.1f:1 (OK)", report.ratio), BadgeVariant.outline);
    return HStack(
        VectorIcon(lucideShield(), 14),
        Badge(format("Low contrast %.1f:1", report.ratio), BadgeVariant.destructive),
        Label(report.warning, LabelStyle.caption)
    ).spacing(6).alignItems(AlignItems.Center);
}

unittest
{
    import dui.theme : Theme;

    const lightColors = Theme.light().tokens.colors;
    const darkColors = Theme.dark().tokens.colors;

    // 1. Exact WCAG luminance & contrast ratio
    const white = ColorRgba.rgb(255, 255, 255);
    const black = ColorRgba.rgb(0, 0, 0);
    assert(contrastRatio(white, black) > 20.9f && contrastRatio(white, black) <= 21.01f);
    assert(contrastRatio(white, white) >= 0.99f && contrastRatio(white, white) <= 1.01f);

    // 2. Warning emitted when chosen color fails contrast
    const lowRep = checkCaretContrast(ColorRgba.rgb(245, 245, 245), white, 3.0f);
    assert(!lowRep.passesUiComponent && lowRep.warning.length > 0);
    const okRep = checkCaretContrast(black, white, 3.0f);
    assert(okRep.passesUiComponent && okRep.passesAAA && !okRep.warning.length);

    // 3. autoCircular ALWAYS >= 4.5:1 including mid-gray #808080
    static immutable ColorRgba[6] testBgs = [
        ColorRgba.rgb(255, 255, 255),
        ColorRgba.rgb(0, 0, 0),
        ColorRgba.rgb(128, 128, 128),
        ColorRgba.rgb(255, 0, 0),
        ColorRgba.rgb(0, 128, 255),
        ColorRgba.rgb(30, 30, 36),
    ];
    foreach (bg; testBgs)
    {
        const ac = autoCircularCaretColor(bg);
        assert(contrastRatio(ac, bg) >= 4.5f, "autoCircular failed >= 4.5:1");
        const ao = autoOverlayCaretColor(bg);
        assert(contrastRatio(ao, bg) >= 4.5f, "autoOverlay failed >= 4.5:1");
    }

    // 4. autoOverlay polarity: darkens on white, lightens on black
    assert(wcagRelativeLuminance(autoOverlayCaretColor(white)) < 0.15f);
    assert(wcagRelativeLuminance(autoOverlayCaretColor(black)) > 0.4f);

    // 5. Shimmer moves bottom-up (y decreases as phase advances 0 -> 1)
    const y0 = shimmerBandTopY(10f, 20f, 9f, 0.1f);
    const y1 = shimmerBandTopY(10f, 20f, 9f, 0.9f);
    assert(y1 < y0);

    // 6. paintCaret emits clipped shimmer gradient overlay & supports split per-pixel sampling
    DisplayList list;
    auto sh = CaretStyle.shimmering(ColorRgba.rgb(59, 130, 246));
    paintCaret(list, 10, 20, 18, sh, white, lightColors, 0.5f);
    bool sawGrad;
    foreach (ref cmd; list.cmds)
        if (cmd.op == DrawOp.FillRoundedRect && cmd.hasGradient)
            sawGrad = true;
    assert(sawGrad);

    // Split top-black / bottom-white 4x16 image -> perPixel caret picks light top & dark bottom
    ubyte[] splitBuf;
    splitBuf.length = 4 * 16 * 4;
    foreach (y; 0 .. 16)
    {
        const ubyte v = y < 8 ? 0 : 255;
        foreach (x; 0 .. 4)
        {
            const off = (y * 4 + x) * 4;
            splitBuf[off] = v; splitBuf[off + 1] = v; splitBuf[off + 2] = v; splitBuf[off + 3] = 255;
        }
    }
    DisplayList splitList;
    auto pp = CaretStyle.autoHighContrast(CaretSampleScope.perPixel);
    paintCaret(splitList, 1, 0, 16, pp, white, darkColors, -1f, splitBuf, 4, 16, 0, 0);
    assert(splitList.cmds.length >= 2);
    assert(contrastRatio(splitList.cmds[0].color, black) >= 4.5f); // high-contrast light caret on black top
    assert(contrastRatio(splitList.cmds[$ - 1].color, white) >= 4.5f); // high-contrast dark caret on white bottom
    assert(wcagRelativeLuminance(splitList.cmds[0].color) > wcagRelativeLuminance(splitList.cmds[$ - 1].color));
}
