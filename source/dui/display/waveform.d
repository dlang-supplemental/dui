/// Reusable SPL / volume-vs-time waveform canvas and preview card widgets.
module dui.display.waveform;

import dew;
import dui.display.text : Label;
import dui.theme;
import dui.theme_paint : SurfaceRole, hintCustomPaint, hintSurface;
import std.algorithm : clamp, max, min;
import std.format : format;
import std.math : floor;

/// Single bucket sample for SPL/waveform visualization.
struct SplBarSample
{
    float peak = 0f;  /// Normalized [0, 1] peak amplitude.
    float rms = 0f;   /// Normalized [0, 1] RMS amplitude.
    float dbFs = -96f; /// Level in dBFS.
}

/// Optional timestamped marker pin rendered on the waveform timeline.
struct WaveformMarker
{
    double timeSec = 0.0;
    string label;
}

/// Rendering configuration for `WaveformView`.
struct WaveformConfig
{
    bool mirrored = true;
    bool showRuler = true;
    bool compact = false;
    float barWidth = 2f;
    float barGap = 1.5f;
    double durationSec = 0.0;
    double playheadSec = 0.0;
    bool recording = false;
    float heightPx = 220f;
    bool hasActiveBarOverride = false;
    ColorRgba activeBarOverride;
}

/// Format seconds as `mm:ss` or `hh:mm:ss` for timeline rulers.
string formatWaveformTime(double sec, bool includeHours = false) @safe
{
    if (sec < 0.0 || sec != sec)
        sec = 0.0;
    const ulong total = cast(ulong) floor(sec);
    const ulong h = total / 3600;
    const ulong m = (total % 3600) / 60;
    const ulong s = total % 60;
    if (includeHours || h > 0)
        return format("%02d:%02d:%02d", h, m, s);
    return format("%02d:%02d", m, s);
}

/**
 * Interactive SPL / volume-vs-time waveform view with optional timestamp ruler,
 * bookmark marker pins, vertical playhead scrubber, and click-to-seek callback.
 */
Widget WaveformView(
    const(SplBarSample)[] bars,
    WaveformConfig cfg = WaveformConfig.init,
    const(WaveformMarker)[] markers = null,
    void delegate(double) @safe onSeek = null
) @safe
{
    auto barCopy = bars.length ? bars.dup : null;
    auto markerCopy = markers.length ? markers.dup : null;
    const localCfg = cfg;
    const h = localCfg.heightPx > 16f ? localCfg.heightPx : (localCfg.compact ? 56f : 220f);

    auto w = Container()
        .width(Length.percent(100))
        .height(h);

    if (onSeek !is null)
    {
        w = w.focusable(true).cursor(CursorShape.Pointer);
    }

    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        if (bw <= 4f || bh <= 4f)
            return;

        const c = tokens.colors;
        const float rulerH = (localCfg.showRuler && !localCfg.compact && bh >= 90f) ? 24f : 0f;
        const float waveTop = y + rulerH;
        const float waveH = max(8f, bh - rulerH);
        const float midY = localCfg.mirrored ? (waveTop + waveH * 0.5f) : (waveTop + waveH - 2f);
        const float maxHalf = localCfg.mirrored ? (waveH * 0.44f) : (waveH * 0.88f);

        // Optional timeline ruler ticks + timestamps
        if (rulerH > 0f)
        {
            list.line(x, waveTop, x + bw, waveTop, 1f, c.waveformGrid);
            const size_t ticks = bw >= 640f ? 8 : (bw >= 360f ? 5 : 3);
            const bool needHrs = localCfg.durationSec >= 3600.0;
            foreach (i; 0 .. ticks)
            {
                const float frac = ticks > 1 ? cast(float) i / cast(float)(ticks - 1) : 0f;
                const float tx = x + 4f + frac * max(0f, bw - 8f);
                list.line(tx, waveTop - 6f, tx, waveTop, 1f, c.waveformGrid);
                if (localCfg.durationSec > 0.0)
                {
                    const lbl = formatWaveformTime(localCfg.durationSec * frac, needHrs);
                    const float lx = (i + 1 == ticks) ? max(x, tx - 36f) : tx;
                    list.textRun(lx, y + 12f, 10f, false, lbl, c.tertiaryLabel);
                }
            }
        }

        // Center baseline
        list.line(x, midY, x + bw, midY, 1f, c.waveformGrid);

        // Playhead fraction
        float playFrac = 0f;
        if (localCfg.durationSec > 0.0)
            playFrac = cast(float) clamp(localCfg.playheadSec / localCfg.durationSec, 0.0, 1.0);
        const float playX = x + playFrac * bw;

        // Draw SPL bars
        const float step = max(1.5f, localCfg.barWidth + localCfg.barGap);
        const size_t slotCount = cast(size_t) max(1f, floor(bw / step));
        const ColorRgba activeCol = localCfg.recording
            ? c.recordAccent
            : (localCfg.hasActiveBarOverride ? localCfg.activeBarOverride : c.waveformPlayed);

        if (barCopy.length > 0)
        {
            foreach (s; 0 .. slotCount)
            {
                const size_t srcIdx = (s * barCopy.length) / slotCount;
                const amp = clamp(barCopy[srcIdx].peak, 0f, 1f);
                const float bx = x + cast(float) s * step;
                const float barH = max(1.5f, amp * maxHalf);
                const bool played = !localCfg.compact && localCfg.durationSec > 0.0 && bx <= playX;
                const col = (localCfg.recording || played) ? activeCol : c.waveformBar;
                if (localCfg.mirrored)
                    list.fillRoundedRect(bx, midY - barH, localCfg.barWidth, barH * 2f, localCfg.barWidth * 0.5f, col);
                else
                    list.fillRoundedRect(bx, midY - barH, localCfg.barWidth, barH, localCfg.barWidth * 0.5f, col);
            }
        }
        else
        {
            // Subtle empty-state dashed center line hint
            list.line(x + 8f, midY, x + bw - 8f, midY, 1f, c.separator);
        }

        // Markers
        if (localCfg.durationSec > 0.0 && markerCopy.length > 0)
        {
            foreach (ref mk; markerCopy)
            {
                const float mf = cast(float) clamp(mk.timeSec / localCfg.durationSec, 0.0, 1.0);
                const float mx = x + mf * bw;
                list.line(mx, waveTop, mx, waveTop + waveH, 1.5f, c.warning);
                list.fillRoundedRect(mx - 3f, waveTop - 2f, 6f, 6f, 3f, c.warning);
            }
        }

        // Playhead scrubber (full studio mode only)
        if (!localCfg.compact && localCfg.durationSec > 0.0)
        {
            const phCol = localCfg.recording ? c.recordAccent : c.label;
            list.line(playX, waveTop - 2f, playX, waveTop + waveH, 2f, phCol);
            list.fillRoundedRect(playX - 4f, waveTop - 8f, 8f, 10f, 3f, phCol);
        }
    });
}

/**
 * Recording card displaying a compact SPL / volume-vs-time waveform preview
 * above the recording title, timestamp, and duration.
 */
Widget SplGraphCard(
    const(char)[] title,
    const(char)[] dateText,
    const(char)[] durationText,
    const(SplBarSample)[] previewBars,
    bool selected,
    ClickHandler onSelect,
    bool compact = false
) @safe
{
    WaveformConfig wcfg;
    wcfg.compact = true;
    wcfg.showRuler = false;
    wcfg.mirrored = true;
    wcfg.barWidth = 2f;
    wcfg.barGap = 1.5f;
    wcfg.heightPx = compact ? 38f : 56f;

    auto waveBox = hintSurface(
        VStack(WaveformView(previewBars, wcfg))
            .paddingXY(8, 6)
            .width(Length.percent(100)),
        SurfaceRole.muted,
        false,
        7f
    );

    auto metaRow = HStack(
        Label(dateText, LabelStyle.tertiary),
        Spacer(),
        Label(durationText, LabelStyle.tertiary)
    ).width(Length.percent(100)).alignItems(AlignItems.Center);

    auto card = VStack(
        waveBox,
        Label(title, selected ? LabelStyle.headline : LabelStyle.body),
        metaRow
    )
        .spacing(compact ? 5 : 7)
        .padding(compact ? 8 : 10)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch)
        .focusable(true)
        .cursor(CursorShape.Pointer);

    if (onSelect !is null)
        card = card.onClick(onSelect);

    return hintSurface(card, selected ? SurfaceRole.listRowSelected : SurfaceRole.card, true, 10f);
}

unittest
{
    import dui.app;

    SplBarSample[16] bars;
    foreach (i, ref b; bars)
    {
        b.peak = cast(float)(i + 1) / 16f;
        b.rms = b.peak * 0.7f;
        b.dbFs = -24f + cast(float) i;
    }

    DuiApp app;
    app.init((ref UiBuilder ui) {
        WaveformConfig cfg;
        cfg.durationSec = 120.0;
        cfg.playheadSec = 30.0;
        return VStack(
            WaveformView(bars[], cfg, [WaveformMarker(45.0, "Peak")]),
            SplGraphCard("Demo Call", "12/22/2026 at 1:00 AM", "02:00", bars[], true, null)
        ).spacing(12).width(Length.percent(100));
    }, new SoftwareBackend(640, 420));

    app.dew.resize(640, 420);
    app.frame();
    assert(app.dew.list.cmds.length > 10);
    assert(formatWaveformTime(125.0) == "02:05");
    assert(formatWaveformTime(3665.0) == "01:01:05");
}
