/// Determinate/indeterminate progress bars, continuous & segmented meter bars, and capacity bars.
module dui.display.meter;

import dew;
import dui.anim : AnimationRegistry;
import dui.theme;
import dui.theme : lerpColor;
import dui.theme_paint : SurfaceRole, hintCustomPaint, hintSurface;
import std.algorithm : clamp, max, min;
import std.math : floor;

/// Visual geometry of a `MeterBar`.
enum MeterStyle : ubyte
{
    continuous,
    continuousSquared,
    segmentedRounded,
    segmentedSquared,
}

/// Semantic fill color mode for a `MeterBar`.
enum MeterTone : ubyte
{
    accent,
    success,
    warning,
    destructive,
    autoThreshold,
}

/// Configuration options for `MeterBar`.
struct MeterBarOptions
{
    MeterStyle style = MeterStyle.continuous;
    MeterTone tone = MeterTone.accent;
    float height = 14f;
    size_t segments = 24;
    float segmentGap = 3.5f;
    float warnAt = 0.75f;
    float dangerAt = 0.90f;
    /// Explicit corner radius override (`< 0` selects the automatic radius for `style`).
    float cornerRadius = -1f;
    /// Fill the boundary segment proportionally when `true`, or round to whole segments when `false`.
    bool partialLastSegment = true;
    /// Draw an outer recessed frame housing around the bar/segments.
    bool showFrame = false;
    /// Color each segment by its position: left segments are less severe (green),
    /// right segments more severe (amber, then red), instead of one color for the whole bar.
    bool segmentSeverityHue = false;
    /// How filled segments are drawn (segmented styles only).
    MeterSegmentFillMode segmentFillMode = MeterSegmentFillMode.partialSegments;
    /// Intensity steps used by `MeterSegmentFillMode.roundedIntensity` (rounding resolution).
    size_t intensitySteps = 4;
}

/// Fill behavior for segmented meters.
enum MeterSegmentFillMode : ubyte
{
    /// Default: whole segments filled, boundary segment filled proportionally (fine-grained percentage).
    partialSegments,
    /// Variant: every touched segment is filled entirely; its color strength reflects how full it is,
    /// rounded to `intensitySteps` levels. Not the default.
    roundedIntensity,
}

/// Severity hue for a segment whose center sits at `pos01` along the bar:
/// green (low) -> amber (middle) -> red (high).
ColorRgba meterSeverityColor(float pos01, const ref ThemeColors c) @safe @nogc pure nothrow
{
    const p = clampMeter01(pos01);
    if (p <= 0.5f)
        return lerpColor(c.success, c.warning, p / 0.5f);
    return lerpColor(c.warning, c.destructive, (p - 0.5f) / 0.5f);
}

/// Rounded intensity in (0, 1] for a segment that is `frac` full (rounded to `steps` levels, min one level).
float meterRoundedIntensity(float frac, size_t steps = 4) @safe @nogc pure nothrow
{
    if (frac <= 0f)
        return 0f;
    if (frac >= 1f)
        return 1f;
    const n = steps > 0 ? cast(float) steps : 4f;
    float lvl = floor(frac * n + 0.5f);
    if (lvl < 1f)
        lvl = 1f;
    if (lvl > n)
        lvl = n;
    return lvl / n;
}

/// Blend a segment color toward the empty track by intensity (1 = full strength).
ColorRgba meterIntensityColor(ColorRgba full, ColorRgba track, float intensity) @safe @nogc pure nothrow
{
    return lerpColor(track, full, clampMeter01(intensity));
}

private float clampMeter01(float v) @safe @nogc pure nothrow
{
    if (v != v || v <= 0f)
        return 0f;
    if (v >= 1f)
        return 1f;
    return v;
}

/// Resolve the semantic fill color for `value01` under `tone`.
ColorRgba resolveMeterFillColor(
    float value01,
    MeterTone tone,
    const ref ThemeColors c,
    float warnAt = 0.75f,
    float dangerAt = 0.90f
) @safe @nogc pure nothrow
{
    const pct = clampMeter01(value01);
    final switch (tone)
    {
    case MeterTone.accent:
        return c.accent;
    case MeterTone.success:
        return c.success;
    case MeterTone.warning:
        return c.warning;
    case MeterTone.destructive:
        return c.destructive;
    case MeterTone.autoThreshold:
        if (pct >= dangerAt)
            return c.destructive;
        if (pct >= warnAt)
            return c.warning;
        return c.success;
    }
}

/// Render a full-width meter bar using explicit `MeterBarOptions`.
Widget MeterBar(float value01, MeterBarOptions opts = MeterBarOptions.init) @safe
{
    const pct = clampMeter01(value01);
    const effH = opts.height > 2f ? opts.height : 14f;
    const cfg = opts;

    auto w = Container()
        .width(Length.percent(100))
        .height(effH);

    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        if (bw <= 0f || bh <= 0f)
            return;

        const c = tokens.colors;
        const fillColor = resolveMeterFillColor(pct, cfg.tone, c, cfg.warnAt, cfg.dangerAt);

        float ix = x;
        float iy = y;
        float iw = bw;
        float ih = bh;

        if (cfg.showFrame && bw > 8f && bh > 8f)
        {
            const frameR = (cfg.style == MeterStyle.continuousSquared || cfg.style == MeterStyle.segmentedSquared)
                ? 3f
                : min(bh * 0.45f, 8f);
            list.fillRoundedRect(x, y, bw, bh, frameR, c.mutedBackground);
            list.strokeRect(x, y, bw, bh, c.controlBorder, 1f, frameR);
            ix += 3f;
            iy += 3f;
            iw -= 6f;
            ih -= 6f;
        }

        final switch (cfg.style)
        {
        case MeterStyle.continuous:
        case MeterStyle.continuousSquared:
            {
                const float r = cfg.cornerRadius >= 0f
                    ? min(cfg.cornerRadius, ih * 0.5f)
                    : (cfg.style == MeterStyle.continuousSquared ? min(2f, ih * 0.5f) : min(ih * 0.5f, 8f));
                list.fillRoundedRect(ix, iy, iw, ih, r, c.meterTrackBackground);
                list.strokeRect(ix, iy, iw, ih, c.meterTrackBorder, 1f, r);
                if (pct > 0f)
                {
                    const fillW = max(pct * iw, min(iw, 3f));
                    list.clipPush(ix, iy, fillW, ih);
                    list.fillRoundedRect(ix, iy, iw, ih, r, fillColor);
                    list.clipPop();
                }
            }
            break;

        case MeterStyle.segmentedRounded:
        case MeterStyle.segmentedSquared:
            {
                const float gap = cfg.segmentGap >= 0f ? cfg.segmentGap : 3.5f;
                size_t segCount = max(cast(size_t) 2, cfg.segments);
                const maxSegs = iw > 4f ? cast(size_t)((iw + gap) / (4f + gap)) : cast(size_t) 2;
                if (maxSegs >= 2 && segCount > maxSegs)
                    segCount = maxSegs;
                else if (maxSegs < 2)
                    segCount = 2;

                const totalGaps = gap * cast(float)(segCount - 1);
                const segW = (iw - totalGaps) / cast(float) segCount;
                if (segW <= 0.5f)
                    return;

                const float segR = cfg.cornerRadius >= 0f
                    ? min(cfg.cornerRadius, min(segW * 0.5f, ih * 0.5f))
                    : (cfg.style == MeterStyle.segmentedSquared
                        ? 0f
                        : min(5f, min(segW * 0.35f, ih * 0.38f)));

                const float scaled = pct * cast(float) segCount;
                const size_t fullCount = cfg.partialLastSegment
                    ? cast(size_t) floor(scaled)
                    : cast(size_t)(scaled + 0.5f);
                const float frac = cfg.partialLastSegment ? (scaled - floor(scaled)) : 0f;

                const bool intensityMode = cfg.segmentFillMode == MeterSegmentFillMode.roundedIntensity;
                foreach (i; 0 .. segCount)
                {
                    const sx = ix + cast(float) i * (segW + gap);
                    const segColor = cfg.segmentSeverityHue
                        ? meterSeverityColor((cast(float) i + 0.5f) / cast(float) segCount, c)
                        : fillColor;
                    if (intensityMode)
                    {
                        // Whole-segment fill; strength = rounded fullness of this segment.
                        float segFrac = scaled - cast(float) i;
                        segFrac = segFrac < 0f ? 0f : (segFrac > 1f ? 1f : segFrac);
                        if (segFrac > 0.001f)
                        {
                            const inten = meterRoundedIntensity(segFrac, cfg.intensitySteps);
                            list.fillRoundedRect(sx, iy, segW, ih, segR,
                                meterIntensityColor(segColor, c.meterTrackBackground, inten));
                            list.strokeRect(sx, iy, segW, ih, c.meterTrackBorder, 1f, segR);
                        }
                        else
                        {
                            list.fillRoundedRect(sx, iy, segW, ih, segR, c.meterTrackBackground);
                            list.strokeRect(sx, iy, segW, ih, c.meterTrackBorder, 1f, segR);
                        }
                        continue;
                    }
                    if (i < fullCount)
                    {
                        list.fillRoundedRect(sx, iy, segW, ih, segR, segColor);
                    }
                    else if (cfg.partialLastSegment && i == fullCount && frac > 0.01f)
                    {
                        list.fillRoundedRect(sx, iy, segW, ih, segR, c.meterTrackBackground);
                        list.strokeRect(sx, iy, segW, ih, c.meterTrackBorder, 1f, segR);
                        const partW = max(2f, segW * frac);
                        list.clipPush(sx, iy, partW, ih);
                        list.fillRoundedRect(sx, iy, segW, ih, segR, segColor);
                        list.clipPop();
                    }
                    else
                    {
                        list.fillRoundedRect(sx, iy, segW, ih, segR, c.meterTrackBackground);
                        list.strokeRect(sx, iy, segW, ih, c.meterTrackBorder, 1f, segR);
                    }
                }
            }
            break;
        }
    });
}

/// Convenience overload specifying `MeterStyle`, `MeterTone`, height, and segment count directly.
Widget MeterBar(
    float value01,
    MeterStyle style,
    MeterTone tone = MeterTone.accent,
    float barHeight = 16f,
    size_t segments = 24
) @safe
{
    MeterBarOptions opts;
    opts.style = style;
    opts.tone = tone;
    opts.height = barHeight;
    opts.segments = segments;
    return MeterBar(value01, opts);
}

/// Semantic threshold bar (HTML `<meter>`) coloring low/optimum/high ranges.
Widget MeterBar(float value, float minVal, float maxVal,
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

/// Determinate progress bar (`value01` clamped to `[0, 1]`).
Widget ProgressBar(float value01, float barHeight = 8) @safe
{
    float pct = value01;
    if (pct < 0)
        pct = 0;
    if (pct > 1)
        pct = 1;
    auto fill = hintSurface(
        Container().width(Length.percent(pct * 100f)).height(barHeight),
        SurfaceRole.progressFill, false, barHeight * 0.5f);
    return hintSurface(
        HStack(fill).width(Length.percent(100)).height(barHeight).alignItems(AlignItems.Stretch),
        SurfaceRole.progressTrack, false, barHeight * 0.5f);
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

/// One proportional segment inside a `CapacityBar`.
struct CapacitySegment
{
    string label;
    double fraction = 0.0;
    ColorRgba color;
}

/**
 * Stacked multi-segment horizontal bar for drive usage and migration projections.
 */
Widget CapacityBar(const(CapacitySegment)[] segments, float height = 12f) @safe
{
    auto segCopy = segments.length ? segments.dup : null;
    const h = height >= 6f ? height : 12f;

    auto w = Container()
        .width(Length.percent(100))
        .height(h);

    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        const c = tokens.colors;
        const float rad = bh * 0.5f;
        list.fillRoundedRect(x, y, bw, bh, rad, c.meterTrackBackground);
        list.strokeRect(x, y, bw, bh, c.meterTrackBorder, 1f, rad);

        if (segCopy.length && bw > 4f)
        {
            list.clipPush(x + 1f, y + 1f, max(0f, bw - 2f), max(0f, bh - 2f));
            scope (exit)
                list.clipPop();
            float cursor = x;
            foreach (ref s; segCopy)
            {
                const float frac = cast(float) clamp(s.fraction, 0.0, 1.0);
                const float sw = bw * frac;
                if (sw <= 0.5f)
                    continue;
                list.fillRect(cursor, y, sw, bh, s.color);
                cursor += sw;
                if (cursor >= x + bw)
                    break;
            }
        }
    });
}


unittest
{
    import dui.app;

    const light = Theme.light().tokens.colors;
    const dark = Theme.dark().tokens.colors;

    // Empty track contrast must clearly separate from both cardBackground and windowBackground
    assert(light.meterTrackBackground.r < light.cardBackground.r - 25);
    assert(dark.meterTrackBackground.r > dark.cardBackground.r + 20);
    assert(dark.meterTrackBorder.r > dark.meterTrackBackground.r + 20);
    assert(light.meterTrackBorder.r < light.meterTrackBackground.r - 25);

    // Tone resolution + autoThreshold transitions
    assert(resolveMeterFillColor(0.30f, MeterTone.accent, dark) == dark.accent);
    assert(resolveMeterFillColor(0.30f, MeterTone.success, dark) == dark.success);
    assert(resolveMeterFillColor(0.30f, MeterTone.warning, dark) == dark.warning);
    assert(resolveMeterFillColor(0.30f, MeterTone.destructive, dark) == dark.destructive);
    assert(resolveMeterFillColor(0.30f, MeterTone.autoThreshold, dark) == dark.success);
    assert(resolveMeterFillColor(0.80f, MeterTone.autoThreshold, dark) == dark.warning);
    assert(resolveMeterFillColor(0.95f, MeterTone.autoThreshold, dark) == dark.destructive);

    // All 4 MeterStyles render both empty track segments and filled segments in light & dark themes
    foreach (mode; [ThemeMode.light, ThemeMode.dark])
    {
        const expectedColors = mode == ThemeMode.dark ? dark : light;
        foreach (style; [
            MeterStyle.continuous,
            MeterStyle.continuousSquared,
            MeterStyle.segmentedRounded,
            MeterStyle.segmentedSquared,
        ])
        {
            DuiApp app;
            app.init((ref UiBuilder ui) {
                return VStack(
                    MeterBar(0.63f, style, MeterTone.autoThreshold, 18f, 16)
                ).padding(12).width(360).alignItems(AlignItems.Stretch);
            }, new SoftwareBackend(400, 100));
            app.theme.reset(mode);
            app.resize(400, 100);
            app.frame(16f);

            bool sawTrack = false;
            bool sawFill = false;
            bool sawTrackBorder = false;
            foreach (ref cmd; app.dew.list.cmds)
            {
                if (cmd.op == DrawOp.FillRect || cmd.op == DrawOp.FillRoundedRect)
                {
                    if (cmd.color == expectedColors.meterTrackBackground)
                        sawTrack = true;
                    if (cmd.color == expectedColors.success)
                        sawFill = true;
                }
                else if (cmd.op == DrawOp.StrokeRect)
                {
                    if (cmd.color == expectedColors.meterTrackBorder)
                        sawTrackBorder = true;
                }
            }
            assert(sawTrack, "Expected meterTrackBackground draw command");
            assert(sawTrackBorder, "Expected meterTrackBorder stroke command");
            assert(sawFill, "Expected resolved fill color draw command");
        }
    }
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;
    auto dark = Theme.dark().tokens.colors;
    // Left segments are less severe than right segments.
    const left = meterSeverityColor(0.05f, dark);
    const mid = meterSeverityColor(0.5f, dark);
    const right = meterSeverityColor(0.95f, dark);
    assert(left == dark.success || (left.g > left.r));
    assert(right.r > right.g);
    assert(mid.r > left.r && right.r > left.r && right.g < mid.g);
    // Rounded intensity: monotone steps, never zero for a touched segment.
    assert(meterRoundedIntensity(0f) == 0f);
    assert(meterRoundedIntensity(0.05f) == 0.25f);
    assert(meterRoundedIntensity(0.5f) == 0.5f);
    assert(meterRoundedIntensity(1f) == 1f);
    assert(MeterBarOptions.init.segmentFillMode == MeterSegmentFillMode.partialSegments);
    assert(!MeterBarOptions.init.segmentSeverityHue);

    foreach (mode; [MeterSegmentFillMode.partialSegments, MeterSegmentFillMode.roundedIntensity])
    {
        MeterBarOptions o;
        o.style = MeterStyle.segmentedRounded;
        o.tone = MeterTone.autoThreshold;
        o.segments = 16;
        o.height = 18f;
        o.segmentSeverityHue = true;
        o.segmentFillMode = mode;
        DuiApp app;
        app.init((ref UiBuilder ui) => VStack(MeterBar(0.93f, o)).padding(8).width(320), new SoftwareBackend(340, 60));
        app.theme.reset(ThemeMode.dark);
        app.frame();
        bool sawGreen = false, sawRed = false;
        foreach (ref cmd; app.dew.list.cmds)
        {
            if (cmd.op != DrawOp.FillRoundedRect)
                continue;
            if (cmd.color.g > cmd.color.r + 40 && cmd.color.g > 100)
                sawGreen = true;
            if (cmd.color.r > cmd.color.g + 60)
                sawRed = true;
        }
        assert(sawGreen, "left segments should be green at critical fill");
        assert(sawRed, "right segments should be red at critical fill");
    }
}
