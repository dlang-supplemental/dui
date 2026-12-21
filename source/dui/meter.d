/// Configurable continuous and segmented meter bars with high-contrast empty tracks.
module dui.meter;

import dew;
import dui.theme;
import dui.theme_paint : hintCustomPaint;
import std.algorithm : max, min;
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

                foreach (i; 0 .. segCount)
                {
                    const sx = ix + cast(float) i * (segW + gap);
                    if (i < fullCount)
                    {
                        list.fillRoundedRect(sx, iy, segW, ih, segR, fillColor);
                    }
                    else if (cfg.partialLastSegment && i == fullCount && frac > 0.01f)
                    {
                        list.fillRoundedRect(sx, iy, segW, ih, segR, c.meterTrackBackground);
                        list.strokeRect(sx, iy, segW, ih, c.meterTrackBorder, 1f, segR);
                        const partW = max(2f, segW * frac);
                        list.clipPush(sx, iy, partW, ih);
                        list.fillRoundedRect(sx, iy, segW, ih, segR, fillColor);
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
