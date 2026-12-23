/// Extra chart widgets: stacked bar, stacked area, donut, pie, heatmap and box plot.
///
/// Builds on `dui.display.chart` (axes, ticks, scaling, palette and `ChartConfig`) and paints
/// with the active theme tokens for both light and dark modes.
module dui.display.chart_extra;

import dew;
import dew.layout : measureText;
import dui.display.chart;
import dui.theme;
import dui.theme_paint : hintCustomPaint;
import std.algorithm : clamp, max, min, sort;
import std.format : format;
import std.math : abs, ceil, cos, floor, isFinite, isNaN, PI, round, sin;

/// One slice of a donut or pie chart.
struct PieSlice
{
    string label;
    double value = 0;
    ColorRgba color;
    bool hasColor;
}

/// Configuration for `DonutChart` and `PieChart`.
struct DonutConfig
{
    float heightPx = 200f;
    string title;
    float innerRatio = 0.58f; /// hole radius as a fraction of outer radius (0 for pie)
    string centerValue;
    string centerCaption;
    bool showLegend = true;
    bool square = false; /// size width equal to heightPx instead of filling width
    bool fillWidth = true; /// width 100%; set false inside an HStack with .flexGrow(1).minWidth(0)
    string emptyText = "No data";
}

/// Configuration for `Heatmap`.
struct HeatmapConfig
{
    float heightPx = 200f;
    string title;
    const(string)[] rowLabels;
    const(string)[] colLabels;
    double min = double.nan; /// leave NaN to fit data
    double max = double.nan; /// leave NaN to fit data
    ColorRgba lowColor;
    bool hasLowColor;
    ColorRgba highColor;
    bool hasHighColor;
    float cellGap = 2f;
    float cellRadius = 2.5f;
    bool showScale = true;
    bool fillWidth = true; /// width 100%; set false inside an HStack with .flexGrow(1).minWidth(0)
    string emptyText = "No data";
}

/// One named sample group for `BoxPlot`.
struct BoxGroup
{
    string label;
    const(double)[] samples;
}

/// Five-number summary, 1.5 IQR whiskers and outliers for a sample set.
struct BoxStats
{
    bool valid;
    double min = double.nan;
    double q1 = double.nan;
    double median = double.nan;
    double q3 = double.nan;
    double max = double.nan;
    double whiskerLo = double.nan;
    double whiskerHi = double.nan;
    double[] outliers;
}

private ThemeMode themeModeOf(const ref ThemeColors c) @safe pure nothrow @nogc
{
    return (c.windowBackground.r + c.windowBackground.g + c.windowBackground.b) < 384
        ? ThemeMode.dark : ThemeMode.light;
}

private ColorRgba withAlpha(ColorRgba c, float a) @safe pure nothrow @nogc
{
    const v = a <= 0 ? 0 : (a >= 1 ? 255 : cast(int) (a * 255));
    return ColorRgba.rgba(c.r, c.g, c.b, cast(ubyte) v);
}

private float textW(const(char)[] t, float size = 10f, bool bold = false) @safe
{
    return measureText(t, size, bold);
}

private struct PlotFrame
{
    float px, py, pw, ph;
    double xlo, xhi, ylo, yhi;

    float mx(double v) const @safe pure nothrow @nogc
    {
        return px + cast(float) ((v - xlo) / (xhi - xlo)) * pw;
    }

    float my(double v) const @safe pure nothrow @nogc
    {
        return py + ph - cast(float) ((v - ylo) / (yhi - ylo)) * ph;
    }
}

private void paintEmptyState(ref DisplayList list, float x, float y, float bw, float bh,
    const(char)[] msg, ColorRgba labelCol) @safe
{
    if (msg.length == 0)
        return;
    list.textRun(x + bw * 0.5f - textW(msg, 12f) * 0.5f, y + bh * 0.5f + 4f, 12f, false, msg, labelCol);
}

private void paintHeader(ref DisplayList list, float x, float y,
    const(char)[] title, const(char)[] subtitle, ColorRgba textCol, ColorRgba labelCol) @safe
{
    float hx = x + 4f;
    const hy = y + 15f;
    if (title.length)
    {
        list.textRun(hx, hy, 12f, true, title, textCol);
        hx += textW(title, 12f, true) + 10f;
    }
    if (subtitle.length)
        list.textRun(hx, hy, 10.5f, false, subtitle, labelCol);
}

private void paintReferenceLines(ref DisplayList list, const ref PlotFrame f,
    const ref ChartConfig cfg, const ref ThemeColors c) @safe
{
    foreach (ref m; cfg.yLines)
    {
        if (!isFinite(m.value) || m.value < f.ylo || m.value > f.yhi)
            continue;
        const col = m.hasColor ? m.color : c.warning;
        const gy = f.my(m.value);
        list.line(f.px, gy, f.px + f.pw, gy, 1f, withAlpha(col, m.alpha));
        if (!cfg.compact && m.label.length)
            list.textRun(f.px + f.pw - textW(m.label, 10f) - 4f, gy - 4f, 10f, false, m.label, col);
    }
    foreach (ref m; cfg.xMarkers)
    {
        if (!isFinite(m.value) || m.value < f.xlo || m.value > f.xhi)
            continue;
        const col = m.hasColor ? m.color : c.warning;
        const gx = f.mx(m.value);
        list.line(gx, f.py, gx, f.py + f.ph, 1.5f, withAlpha(col, m.alpha));
    }
}

private bool shouldShowLegend(const(ChartSeries)[] series, ChartLegendMode legend) @safe pure nothrow @nogc
{
    if (legend == ChartLegendMode.hide)
        return false;
    if (legend == ChartLegendMode.show)
        return true;
    size_t named = 0;
    foreach (ref s; series)
        if (s.name.length)
            named++;
    return named >= 2;
}

private void paintSeriesLegend(ref DisplayList list, float x, float y, float bw,
    const(ChartSeries)[] series, ThemeMode mode, ColorRgba textCol, bool asBoxes) @safe
{
    float total = 0;
    foreach (ref s; series)
        if (s.name.length)
            total += 18f + textW(s.name, 10.5f) + 14f;
    float lx = max(x + 4f, x + bw - total - 4f);
    const ly = y + 15f;
    foreach (si, ref s; series)
    {
        if (!s.name.length)
            continue;
        const col = s.hasColor ? s.color : chartPaletteColor(si, mode);
        if (asBoxes)
            list.fillRoundedRect(lx, ly - 8f, 9f, 9f, 2f, col);
        else
            list.line(lx, ly - 3.5f, lx + 12f, ly - 3.5f, 2.2f, col);
        list.textRun(lx + 17f, ly, 10.5f, false, s.name, textCol);
        lx += 18f + textW(s.name, 10.5f) + 14f;
    }
}

// ---------------------------------------------------------------------------
// Stacking math shared by StackedBarChart and StackedAreaChart
// ---------------------------------------------------------------------------

private struct StackedGrid
{
    double[] xs;
    double[][] base; /// base[seriesIdx][xIdx]
    double[][] top;  /// top[seriesIdx][xIdx]
    double[] totals;
    double maxTotal = 0;
    bool hasData;
}

private double evalSeriesAt(const(XYPoint)[] sortedPts, double x) @safe pure nothrow @nogc
{
    if (sortedPts.length == 0)
        return 0;
    if (x < sortedPts[0].x - 1e-9 || x > sortedPts[$ - 1].x + 1e-9)
        return 0;
    if (sortedPts.length == 1)
        return max(0.0, sortedPts[0].y);
    // Binary search for the rightmost point <= x + 1e-9.
    size_t lo = 0;
    size_t hi = sortedPts.length;
    while (lo < hi)
    {
        const mid = lo + (hi - lo) / 2;
        if (sortedPts[mid].x <= x + 1e-9)
            lo = mid + 1;
        else
            hi = mid;
    }
    if (lo == 0)
        return max(0.0, sortedPts[0].y);
    const left = lo - 1;
    if (abs(sortedPts[left].x - x) <= 1e-9 || left + 1 >= sortedPts.length)
        return max(0.0, sortedPts[left].y);
    const p0 = sortedPts[left];
    const p1 = sortedPts[left + 1];
    const span = p1.x - p0.x;
    if (span <= 1e-12)
        return max(0.0, p1.y);
    const t = clamp((x - p0.x) / span, 0.0, 1.0);
    return max(0.0, p0.y + (p1.y - p0.y) * t);
}

private StackedGrid buildStackedGrid(const(ChartSeries)[] series, const(string)[] categories,
    bool interpolate) @safe pure
{
    StackedGrid g;
    double[] rawX;
    foreach (i; 0 .. categories.length)
        rawX ~= cast(double) i;
    foreach (ref s; series)
    {
        foreach (ref p; s.points)
        {
            if (!isFinite(p.x) || !isFinite(p.y))
                continue;
            g.hasData = true;
            rawX ~= p.x;
        }
    }
    if (!g.hasData || rawX.length == 0)
        return g;

    sort(rawX);
    g.xs.reserve(rawX.length);
    foreach (xv; rawX)
    {
        if (g.xs.length == 0 || xv - g.xs[$ - 1] > 1e-9)
            g.xs ~= xv;
    }

    const nx = g.xs.length;
    const ns = series.length;
    g.base = new double[][](ns, nx);
    g.top = new double[][](ns, nx);
    g.totals = new double[nx];
    g.totals[] = 0;

    foreach (si, ref s; series)
    {
        double[] contrib = new double[nx];
        contrib[] = 0;

        if (interpolate)
        {
            XYPoint[] pts;
            pts.reserve(s.points.length);
            foreach (ref p; s.points)
                if (isFinite(p.x) && isFinite(p.y))
                    pts ~= p;
            sort!((a, b) => a.x < b.x)(pts);
            foreach (xi, xv; g.xs)
                contrib[xi] = evalSeriesAt(pts, xv);
        }
        else
        {
            foreach (ref p; s.points)
            {
                if (!isFinite(p.x) || !isFinite(p.y))
                    continue;
                size_t lo = 0;
                size_t hi = nx;
                while (lo < hi)
                {
                    const mid = lo + (hi - lo) / 2;
                    if (g.xs[mid] < p.x - 1e-9)
                        lo = mid + 1;
                    else
                        hi = mid;
                }
                if (lo < nx && abs(g.xs[lo] - p.x) <= 1e-9)
                    contrib[lo] += max(0.0, p.y);
            }
        }

        foreach (xi; 0 .. nx)
        {
            g.base[si][xi] = g.totals[xi];
            g.totals[xi] += contrib[xi];
            g.top[si][xi] = g.totals[xi];
            if (g.totals[xi] > g.maxTotal)
                g.maxTotal = g.totals[xi];
        }
    }
    return g;
}

private void paintXYAxesLayout(ref DisplayList list, const ref PlotFrame f,
    float x, float y, float bw, float bh,
    const ref ChartConfig cfg, const ref ThemeColors c,
    const(double)[] yTicks, const(string)[] yLabels,
    const(double)[] xTicks, const(string)[] xLabels) @safe
{
    const gridCol = c.separator;
    const axisCol = c.controlBorder;
    const labelCol = c.secondaryLabel;

    foreach (i, v; yTicks)
    {
        const gy = f.my(v);
        if (cfg.yGrid)
            list.line(f.px, gy, f.px + f.pw, gy, 1f, gridCol);
        const t = yLabels[i];
        list.textRun(f.px - 6f - textW(t), gy + 3.5f, 10f, false, t, labelCol);
    }

    float lastRight = x - 100f;
    foreach (i, v; xTicks)
    {
        if (v < f.xlo - 1e-9 || v > f.xhi + 1e-9)
            continue;
        const gx = f.mx(v);
        if (cfg.xGrid)
            list.line(gx, f.py, gx, f.py + f.ph, 1f, gridCol);
        list.line(gx, f.py + f.ph, gx, f.py + f.ph + 4f, 1f, axisCol);
        const t = xLabels[i];
        const tw = textW(t);
        const lx = max(x, min(gx - tw * 0.5f, x + bw - tw));
        if (lx < lastRight + 6f)
            continue;
        list.textRun(lx, f.py + f.ph + 16f, 10f, false, t, labelCol);
        lastRight = lx + tw;
    }

    if (cfg.xAxis.title.length)
    {
        const t = cfg.xAxis.title;
        list.textRun(f.px + f.pw * 0.5f - textW(t, 10.5f) * 0.5f, y + bh - 4f, 10.5f, false, t, labelCol);
    }
}

private void paintAxisLines(ref DisplayList list, const ref PlotFrame f, ColorRgba axisCol) @safe
{
    list.line(f.px, f.py + f.ph, f.px + f.pw, f.py + f.ph, 1f, axisCol);
    list.line(f.px, f.py, f.px, f.py + f.ph, 1f, axisCol);
}

// ---------------------------------------------------------------------------
// 1. StackedBarChart
// ---------------------------------------------------------------------------

/// Paint a stacked bar chart into `(x, y, bw, bh)`.
void paintStackedBarChart(ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float bw, float bh,
    const(ChartSeries)[] series, const ref ChartConfig cfg) @safe
{
    if (bw <= 8f || bh <= 8f)
        return;
    const c = tokens.colors;
    const mode = themeModeOf(c);
    const haveCats = cfg.xAxis.categories.length > 0;
    auto grid = buildStackedGrid(series, cfg.xAxis.categories, false);
    if (!grid.hasData)
    {
        paintEmptyState(list, x, y, bw, bh, cfg.emptyText, c.secondaryLabel);
        return;
    }

    double slot = 1.0;
    if (!haveCats && grid.xs.length >= 2)
    {
        double gap = double.infinity;
        foreach (i; 1 .. grid.xs.length)
            if (grid.xs[i] > grid.xs[i - 1])
                gap = min(gap, grid.xs[i] - grid.xs[i - 1]);
        if (isFinite(gap))
            slot = gap;
    }

    double xlo = grid.xs[0] - slot * 0.5;
    double xhi = grid.xs[$ - 1] + slot * 0.5;
    if (!isNaN(cfg.xAxis.min)) xlo = cfg.xAxis.min;
    if (!isNaN(cfg.xAxis.max)) xhi = cfg.xAxis.max;
    if (!(xhi > xlo))
        xhi = xlo + 1;

    double ylo = 0.0;
    double yhi = grid.maxTotal;
    if (!isNaN(cfg.yAxis.min)) ylo = cfg.yAxis.min;
    if (!isNaN(cfg.yAxis.max)) yhi = cfg.yAxis.max;
    foreach (ref m; cfg.yLines)
        if (isFinite(m.value) && isNaN(cfg.yAxis.max))
            yhi = max(yhi, m.value);

    double ystep = 0;
    if (cfg.compact)
    {
        if (!(yhi > ylo))
            yhi = ylo + 1;
    }
    else
    {
        const sc = niceScale(ylo, yhi, cfg.yAxis.tickCount);
        ystep = sc.step;
        if (isNaN(cfg.yAxis.min)) ylo = sc.lo;
        if (isNaN(cfg.yAxis.max)) yhi = sc.hi;
        if (!(yhi > ylo))
            yhi = ylo + sc.step;
    }

    double[] yTicks;
    string[] yLabels;
    double[] xTicks;
    string[] xLabels;
    float padL = 3f, padR = 3f, padT = 3f, padB = 3f;
    const legendOn = !cfg.compact && shouldShowLegend(series, cfg.legend);

    if (!cfg.compact)
    {
        yTicks = tickValues(ylo, yhi, ystep);
        float maxLabel = 0;
        foreach (v; yTicks)
        {
            const t = cfg.yAxis.formatTick !is null ? cfg.yAxis.formatTick(v) : formatChartTick(v, ystep);
            yLabels ~= t;
            maxLabel = max(maxLabel, textW(t));
        }
        padL = 10f + maxLabel;

        if (haveCats)
        {
            foreach (i; 0 .. cfg.xAxis.categories.length)
            {
                xTicks ~= cast(double) i;
                xLabels ~= cfg.xAxis.categories[i];
            }
        }
        else
        {
            const approx = max(2, cfg.xAxis.tickCount);
            const xstep = niceNumber(niceNumber(xhi - xlo, false) / cast(double) (approx - 1), true);
            xTicks = tickValues(xlo, xhi, xstep);
            foreach (v; xTicks)
                xLabels ~= cfg.xAxis.formatTick !is null ? cfg.xAxis.formatTick(v) : formatChartTick(v, xstep);
        }
        padB = 22f + (cfg.xAxis.title.length ? 14f : 0f);
        const lastHalf = xLabels.length ? textW(xLabels[$ - 1]) * 0.5f : 0f;
        padR = max(12f, lastHalf + 4f);
        const headerH = (cfg.title.length || cfg.yAxis.title.length || legendOn) ? 22f : 0f;
        padT = 8f + headerH;
    }

    PlotFrame f = PlotFrame(x + padL, y + padT, bw - padL - padR, bh - padT - padB, xlo, xhi, ylo, yhi);
    if (f.pw <= 12f || f.ph <= 12f)
        return;

    if (!cfg.compact)
    {
        paintHeader(list, x, y, cfg.title, cfg.yAxis.title, c.label, c.secondaryLabel);
        paintXYAxesLayout(list, f, x, y, bw, bh, cfg, c, yTicks, yLabels, xTicks, xLabels);
    }

    list.clipPush(f.px - 1f, f.py - 1f, f.pw + 2f, f.ph + 2f);
    paintReferenceLines(list, f, cfg, c);

    float barFillFrac = 0.72f;
    if (series.length > 0 && series[0].barFill > 0)
        barFillFrac = clamp(series[0].barFill, 0.1f, 1.0f);
    const slotPx = cast(float) (slot / (xhi - xlo)) * f.pw;
    const barW = max(1f, slotPx * barFillFrac);

    foreach (si, ref s; series)
    {
        const col = s.hasColor ? s.color : chartPaletteColor(si, mode);
        foreach (xi, xv; grid.xs)
        {
            const v0 = grid.base[si][xi];
            const v1 = grid.top[si][xi];
            if (v1 <= v0)
                continue;
            const y0 = f.my(max(ylo, min(yhi, v0)));
            const y1 = f.my(max(ylo, min(yhi, v1)));
            const segH = abs(y0 - y1);
            if (segH < 0.5f)
                continue;
            const bx = f.mx(xv) - barW * 0.5f;
            const by = min(y0, y1);
            const isTop = v1 >= grid.totals[xi] - 1e-9;
            if (isTop && barW >= 6f && segH >= 4f)
                list.fillRoundedRect(bx, by, barW, segH, 2f, col);
            else
                list.fillRect(bx, by, barW, segH, col);
        }
    }
    list.clipPop();

    if (cfg.compact)
        return;

    paintAxisLines(list, f, c.controlBorder);
    if (legendOn)
        paintSeriesLegend(list, x, y, bw, series, mode, c.label, true);
}

/// Stacked bar chart widget. Set `cfg.xAxis.categories` to label the x slots.
Widget StackedBarChart(const(ChartSeries)[] series, ChartConfig cfg = ChartConfig.init) @safe
{
    auto sCopy = series.dup;
    const localCfg = cfg;
    auto w = Container().height(localCfg.heightPx > 8f ? localCfg.heightPx : 200f);
    if (localCfg.fillWidth)
        w = w.width(Length.percent(100));
    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        paintStackedBarChart(list, tokens, x, y, bw, bh, sCopy, localCfg);
    });
}

// ---------------------------------------------------------------------------
// 2. StackedAreaChart
// ---------------------------------------------------------------------------

/// Paint a stacked area chart into `(x, y, bw, bh)`.
void paintStackedAreaChart(ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float bw, float bh,
    const(ChartSeries)[] series, const ref ChartConfig cfg) @safe
{
    if (bw <= 8f || bh <= 8f)
        return;
    const c = tokens.colors;
    const mode = themeModeOf(c);
    const haveCats = cfg.xAxis.categories.length > 0;
    auto grid = buildStackedGrid(series, cfg.xAxis.categories, true);
    if (!grid.hasData)
    {
        paintEmptyState(list, x, y, bw, bh, cfg.emptyText, c.secondaryLabel);
        return;
    }

    double xlo = grid.xs[0];
    double xhi = grid.xs[$ - 1];
    if (!isNaN(cfg.xAxis.min)) xlo = cfg.xAxis.min;
    if (!isNaN(cfg.xAxis.max)) xhi = cfg.xAxis.max;
    if (!(xhi > xlo))
        xhi = xlo + 1;

    double ylo = 0.0;
    double yhi = grid.maxTotal;
    if (!isNaN(cfg.yAxis.min)) ylo = cfg.yAxis.min;
    if (!isNaN(cfg.yAxis.max)) yhi = cfg.yAxis.max;
    foreach (ref m; cfg.yLines)
        if (isFinite(m.value) && isNaN(cfg.yAxis.max))
            yhi = max(yhi, m.value);

    double ystep = 0;
    if (cfg.compact)
    {
        if (!(yhi > ylo))
            yhi = ylo + 1;
    }
    else
    {
        const sc = niceScale(ylo, yhi, cfg.yAxis.tickCount);
        ystep = sc.step;
        if (isNaN(cfg.yAxis.min)) ylo = sc.lo;
        if (isNaN(cfg.yAxis.max)) yhi = sc.hi;
        if (!(yhi > ylo))
            yhi = ylo + sc.step;
    }

    double[] yTicks;
    string[] yLabels;
    double[] xTicks;
    string[] xLabels;
    float padL = 3f, padR = 3f, padT = 3f, padB = 3f;
    const legendOn = !cfg.compact && shouldShowLegend(series, cfg.legend);

    if (!cfg.compact)
    {
        yTicks = tickValues(ylo, yhi, ystep);
        float maxLabel = 0;
        foreach (v; yTicks)
        {
            const t = cfg.yAxis.formatTick !is null ? cfg.yAxis.formatTick(v) : formatChartTick(v, ystep);
            yLabels ~= t;
            maxLabel = max(maxLabel, textW(t));
        }
        padL = 10f + maxLabel;

        if (haveCats)
        {
            foreach (i; 0 .. cfg.xAxis.categories.length)
            {
                xTicks ~= cast(double) i;
                xLabels ~= cfg.xAxis.categories[i];
            }
        }
        else
        {
            const approx = max(2, cfg.xAxis.tickCount);
            const xstep = niceNumber(niceNumber(xhi - xlo, false) / cast(double) (approx - 1), true);
            xTicks = tickValues(xlo, xhi, xstep);
            foreach (v; xTicks)
                xLabels ~= cfg.xAxis.formatTick !is null ? cfg.xAxis.formatTick(v) : formatChartTick(v, xstep);
        }
        padB = 22f + (cfg.xAxis.title.length ? 14f : 0f);
        const lastHalf = xLabels.length ? textW(xLabels[$ - 1]) * 0.5f : 0f;
        padR = max(12f, lastHalf + 4f);
        const headerH = (cfg.title.length || cfg.yAxis.title.length || legendOn) ? 22f : 0f;
        padT = 8f + headerH;
    }

    PlotFrame f = PlotFrame(x + padL, y + padT, bw - padL - padR, bh - padT - padB, xlo, xhi, ylo, yhi);
    if (f.pw <= 12f || f.ph <= 12f)
        return;

    if (!cfg.compact)
    {
        paintHeader(list, x, y, cfg.title, cfg.yAxis.title, c.label, c.secondaryLabel);
        paintXYAxesLayout(list, f, x, y, bw, bh, cfg, c, yTicks, yLabels, xTicks, xLabels);
    }

    // Downsample x indices when denser than two samples per pixel.
    const maxSamples = max(cast(size_t) 2, cast(size_t) (f.pw * 2.0f));
    size_t[] idxs;
    if (grid.xs.length <= maxSamples)
    {
        idxs.length = grid.xs.length;
        foreach (i; 0 .. grid.xs.length)
            idxs[i] = i;
    }
    else
    {
        idxs.reserve(maxSamples);
        const last = grid.xs.length - 1;
        foreach (k; 0 .. maxSamples)
        {
            const idx = (k * last) / (maxSamples - 1);
            if (idxs.length == 0 || idxs[$ - 1] != idx)
                idxs ~= idx;
        }
    }

    list.clipPush(f.px - 1f, f.py - 1f, f.pw + 2f, f.ph + 2f);
    paintReferenceLines(list, f, cfg, c);

    // Translucent area bands first.
    if (idxs.length >= 2)
    {
        foreach (si, ref s; series)
        {
            const col = s.hasColor ? s.color : chartPaletteColor(si, mode);
            const alpha = s.fillAlpha > 0 ? s.fillAlpha : 0.30f;
            list.pathBegin();
            list.pathMoveTo(f.mx(grid.xs[idxs[0]]), f.my(grid.top[si][idxs[0]]));
            foreach (idx; idxs[1 .. $])
                list.pathLineTo(f.mx(grid.xs[idx]), f.my(grid.top[si][idx]));
            for (size_t k = idxs.length; k > 0; k--)
            {
                const idx = idxs[k - 1];
                list.pathLineTo(f.mx(grid.xs[idx]), f.my(grid.base[si][idx]));
            }
            list.pathClose();
            list.pathFill(withAlpha(col, alpha));
        }
    }

    // Crisp line on each series top edge.
    foreach (si, ref s; series)
    {
        const col = s.hasColor ? s.color : chartPaletteColor(si, mode);
        if (idxs.length == 1)
        {
            const idx = idxs[0];
            list.fillCircle(f.mx(grid.xs[idx]), f.my(grid.top[si][idx]), s.pointRadius, col);
            continue;
        }
        if (idxs.length < 2)
            continue;
        list.pathBegin();
        list.pathMoveTo(f.mx(grid.xs[idxs[0]]), f.my(grid.top[si][idxs[0]]));
        foreach (idx; idxs[1 .. $])
            list.pathLineTo(f.mx(grid.xs[idx]), f.my(grid.top[si][idx]));
        list.pathStroke(s.lineWidth, col, true);
    }
    list.clipPop();

    if (cfg.compact)
        return;

    paintAxisLines(list, f, c.controlBorder);
    if (legendOn)
        paintSeriesLegend(list, x, y, bw, series, mode, c.label, false);
}

/// Stacked area chart widget with translucent bands and top-edge strokes.
Widget StackedAreaChart(const(ChartSeries)[] series, ChartConfig cfg = ChartConfig.init) @safe
{
    auto sCopy = series.dup;
    const localCfg = cfg;
    auto w = Container().height(localCfg.heightPx > 8f ? localCfg.heightPx : 200f);
    if (localCfg.fillWidth)
        w = w.width(Length.percent(100));
    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        paintStackedAreaChart(list, tokens, x, y, bw, bh, sCopy, localCfg);
    });
}

// ---------------------------------------------------------------------------
// 3. DonutChart and PieChart
// ---------------------------------------------------------------------------

private struct SliceArc
{
    size_t index;
    double startAngle;
    double endAngle;
    double fraction;
}

private SliceArc[] computePieAngles(const(PieSlice)[] slices) @safe pure
{
    double total = 0;
    size_t validCount = 0;
    foreach (ref s; slices)
    {
        if (isFinite(s.value) && s.value > 0)
        {
            total += s.value;
            validCount++;
        }
    }
    if (!(total > 0) || !isFinite(total) || validCount == 0)
        return null;

    SliceArc[] arcs;
    arcs.reserve(validCount);
    const double start0 = -PI * 0.5;
    double angle = start0;
    foreach (i, ref s; slices)
    {
        if (!isFinite(s.value) || s.value <= 0)
            continue;
        const frac = s.value / total;
        double end = angle + frac * 2.0 * PI;
        if (arcs.length + 1 == validCount)
            end = start0 + 2.0 * PI;
        arcs ~= SliceArc(i, angle, end, frac);
        angle = end;
    }
    return arcs;
}

private void fillAnnulusSegment(ref DisplayList list, float cx, float cy,
    float innerR, float outerR, double a0, double a1, ColorRgba col) @safe
{
    const sweep = a1 - a0;
    if (!(sweep > 1e-5))
        return;
    const size_t steps = max(cast(size_t) 4, cast(size_t) ceil(sweep / (PI / 36.0)));
    list.pathBegin();
    if (innerR <= 0.5f)
    {
        list.pathMoveTo(cx, cy);
        foreach (k; 0 .. steps + 1)
        {
            const a = a0 + sweep * (cast(double) k / cast(double) steps);
            list.pathLineTo(cx + cast(float) cos(a) * outerR, cy + cast(float) sin(a) * outerR);
        }
        list.pathClose();
    }
    else
    {
        list.pathMoveTo(cx + cast(float) cos(a0) * outerR, cy + cast(float) sin(a0) * outerR);
        foreach (k; 1 .. steps + 1)
        {
            const a = a0 + sweep * (cast(double) k / cast(double) steps);
            list.pathLineTo(cx + cast(float) cos(a) * outerR, cy + cast(float) sin(a) * outerR);
        }
        for (size_t k = steps + 1; k > 0; k--)
        {
            const a = a0 + sweep * (cast(double) (k - 1) / cast(double) steps);
            list.pathLineTo(cx + cast(float) cos(a) * innerR, cy + cast(float) sin(a) * innerR);
        }
        list.pathClose();
    }
    list.pathFill(col);
}

private string formatSlicePct(double frac) @safe
{
    const pct = frac * 100.0;
    if (pct > 0 && pct < 0.5)
        return "<1%";
    return format("%.0f%%", round(pct));
}

/// Paint a donut (or pie when `cfg.innerRatio <= 0`) chart into `(x, y, bw, bh)`.
void paintDonutChart(ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float bw, float bh,
    const(PieSlice)[] slices, const ref DonutConfig cfg) @safe
{
    if (bw <= 8f || bh <= 8f)
        return;
    const c = tokens.colors;
    const mode = themeModeOf(c);
    auto arcs = computePieAngles(slices);
    if (arcs.length == 0)
    {
        paintEmptyState(list, x, y, bw, bh, cfg.emptyText, c.secondaryLabel);
        return;
    }

    const headerH = cfg.title.length ? 24f : 0f;
    if (cfg.title.length)
        paintHeader(list, x, y, cfg.title, null, c.label, c.secondaryLabel);

    const float pad = 8f;
    const float bodyX = x + pad;
    const float bodyY = y + headerH + 4f;
    const float bodyW = bw - pad * 2f;
    const float bodyH = bh - headerH - pad - 4f;
    if (bodyW <= 16f || bodyH <= 16f)
        return;

    const showLeg = cfg.showLegend && bodyW >= 180f;
    float legendW = 0f;
    float maxLblW = 0f;
    float maxPctW = 0f;
    if (showLeg)
    {
        foreach (ref a; arcs)
        {
            const lbl = slices[a.index].label.length ? slices[a.index].label : "-";
            const pct = formatSlicePct(a.fraction);
            maxLblW = max(maxLblW, textW(lbl, 11f));
            maxPctW = max(maxPctW, textW(pct, 11f, true));
        }
        legendW = clamp(18f + maxLblW + 14f + maxPctW + 6f, 104f, bodyW * 0.50f);
    }

    const float availW = showLeg ? max(32f, bodyW - legendW - 14f) : bodyW;
    const float outerR = max(8f, min(availW, bodyH) * 0.5f - 2f);
    const float ratio = clamp(cfg.innerRatio, 0f, 0.85f);
    const float innerR = ratio > 0f ? outerR * ratio : 0f;
    const float cx = bodyX + availW * 0.5f;
    const float cy = bodyY + bodyH * 0.5f;

    foreach (ref a; arcs)
    {
        const s = slices[a.index];
        const col = s.hasColor ? s.color : chartPaletteColor(a.index, mode);
        const sweep = a.endAngle - a.startAngle;
        if (arcs.length == 1 && sweep >= 2.0 * PI - 1e-4 && innerR > 0.5f)
        {
            const mid = a.startAngle + sweep * 0.5;
            fillAnnulusSegment(list, cx, cy, innerR, outerR, a.startAngle, mid + 0.004, col);
            fillAnnulusSegment(list, cx, cy, innerR, outerR, mid - 0.004, a.endAngle, col);
        }
        else
        {
            const gap = (arcs.length > 1 && sweep > 0.05) ? 0.008 : 0.0;
            fillAnnulusSegment(list, cx, cy, innerR, outerR, a.startAngle + gap, a.endAngle - gap, col);
        }
    }

    if (innerR > 16f && (cfg.centerValue.length || cfg.centerCaption.length))
    {
        const maxTextW = innerR * 1.65f;
        if (cfg.centerValue.length)
        {
            float valSz = clamp(innerR * 0.42f, 12f, 24f);
            const rawW = textW(cfg.centerValue, valSz, true);
            if (rawW > maxTextW && rawW > 0f)
                valSz = max(10f, valSz * (maxTextW / rawW));
            const vw = textW(cfg.centerValue, valSz, true);
            const vy = cfg.centerCaption.length ? (cy - 1f) : (cy + valSz * 0.34f);
            list.textRun(cx - vw * 0.5f, vy, valSz, true, cfg.centerValue, c.label);
        }
        if (cfg.centerCaption.length)
        {
            const capSz = clamp(innerR * 0.21f, 9f, 11f);
            const cw = textW(cfg.centerCaption, capSz, false);
            const capY = cfg.centerValue.length ? (cy + capSz + 3f) : (cy + capSz * 0.35f);
            list.textRun(cx - cw * 0.5f, capY, capSz, false, cfg.centerCaption, c.secondaryLabel);
        }
    }

    if (showLeg)
    {
        const float lx = bodyX + availW + 14f;
        const float rowH = min(22f, max(15f, bodyH / cast(float) max(1, arcs.length)));
        const float totalLegH = rowH * cast(float) arcs.length;
        float ly = bodyY + max(0f, (bodyH - totalLegH) * 0.5f) + rowH * 0.65f;
        const float pctRight = lx + legendW - 4f;
        foreach (ref a; arcs)
        {
            const s = slices[a.index];
            const col = s.hasColor ? s.color : chartPaletteColor(a.index, mode);
            const lbl = s.label.length ? s.label : "-";
            const pct = formatSlicePct(a.fraction);
            const pw = textW(pct, 10.5f, true);
            list.fillRoundedRect(lx, ly - 8f, 9f, 9f, 2f, col);
            list.textRun(lx + 15f, ly, 10.5f, false, lbl, c.label);
            list.textRun(pctRight - pw, ly, 10.5f, true, pct, c.secondaryLabel);
            ly += rowH;
        }
    }
}

/// Paint a solid pie chart into `(x, y, bw, bh)`.
void paintPieChart(ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float bw, float bh,
    const(PieSlice)[] slices, const ref DonutConfig cfg) @safe
{
    DonutConfig pieCfg = cfg;
    pieCfg.innerRatio = 0f;
    pieCfg.centerValue = null;
    pieCfg.centerCaption = null;
    paintDonutChart(list, tokens, x, y, bw, bh, slices, pieCfg);
}

/// Donut chart widget with optional center text and right-hand percentage legend.
Widget DonutChart(const(PieSlice)[] slices, DonutConfig cfg = DonutConfig.init) @safe
{
    auto sCopy = slices.dup;
    const localCfg = cfg;
    const h = localCfg.heightPx > 16f ? localCfg.heightPx : 200f;
    auto w = Container().height(h);
    if (localCfg.square)
        w = w.width(h);
    else if (localCfg.fillWidth)
        w = w.width(Length.percent(100));
    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        paintDonutChart(list, tokens, x, y, bw, bh, sCopy, localCfg);
    });
}

/// Pie chart widget (a `DonutChart` with no center cutout).
Widget PieChart(const(PieSlice)[] slices, DonutConfig cfg = DonutConfig.init) @safe
{
    DonutConfig pieCfg = cfg;
    pieCfg.innerRatio = 0f;
    pieCfg.centerValue = null;
    pieCfg.centerCaption = null;
    return DonutChart(slices, pieCfg);
}

// ---------------------------------------------------------------------------
// 4. Heatmap
// ---------------------------------------------------------------------------

/// Paint a row-major heatmap grid into `(x, y, bw, bh)`. NaN cells render empty.
void paintHeatmap(ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float bw, float bh,
    const(double)[] values, size_t columns, const ref HeatmapConfig cfg) @safe
{
    if (bw <= 8f || bh <= 8f)
        return;
    const c = tokens.colors;
    const mode = themeModeOf(c);
    if (columns == 0 || values.length == 0)
    {
        paintEmptyState(list, x, y, bw, bh, cfg.emptyText, c.secondaryLabel);
        return;
    }

    double dMin = double.infinity;
    double dMax = -double.infinity;
    bool anyFinite = false;
    foreach (v; values)
    {
        if (!isFinite(v))
            continue;
        anyFinite = true;
        dMin = min(dMin, v);
        dMax = max(dMax, v);
    }
    if (!anyFinite)
    {
        paintEmptyState(list, x, y, bw, bh, cfg.emptyText, c.secondaryLabel);
        return;
    }

    const double vMin = isNaN(cfg.min) ? dMin : cfg.min;
    const double vMax = isNaN(cfg.max) ? dMax : cfg.max;
    const double span = (vMax > vMin) ? (vMax - vMin) : 1.0;

    const ColorRgba defaultLow = mode == ThemeMode.dark
        ? ColorRgba.rgb(26, 46, 68)
        : ColorRgba.rgb(219, 238, 252);
    const ColorRgba defaultHigh = mode == ThemeMode.dark
        ? ColorRgba.rgb(56, 189, 248)
        : ColorRgba.rgb(3, 105, 161);
    const ColorRgba loCol = cfg.hasLowColor ? cfg.lowColor : defaultLow;
    const ColorRgba hiCol = cfg.hasHighColor ? cfg.highColor : defaultHigh;

    const size_t rows = (values.length + columns - 1) / columns;

    float maxRowW = 0f;
    foreach (r; 0 .. rows)
        if (r < cfg.rowLabels.length && cfg.rowLabels[r].length)
            maxRowW = max(maxRowW, textW(cfg.rowLabels[r], 10f));

    const headerH = (cfg.title.length || cfg.showScale) ? 24f : 0f;
    const padL = maxRowW > 0f ? (10f + maxRowW) : 6f;
    const padR = 8f;
    const padT = 6f + headerH;
    const padB = cfg.colLabels.length > 0 ? 20f : 6f;

    const float gx = x + padL;
    const float gy = y + padT;
    const float gw = bw - padL - padR;
    const float gh = bh - padT - padB;
    if (gw <= 8f || gh <= 8f)
        return;

    if (cfg.title.length)
        paintHeader(list, x, y, cfg.title, null, c.label, c.secondaryLabel);

    if (cfg.showScale)
    {
        const minTxt = formatChartTick(vMin, span / 4.0);
        const maxTxt = formatChartTick(vMax, span / 4.0);
        const float minW = textW(minTxt, 9.5f);
        const float maxW = textW(maxTxt, 9.5f);
        const float barW = clamp(bw * 0.20f, 44f, 84f);
        const float barH = 8f;
        const float rightX = x + bw - padR;
        const float barX = rightX - maxW - 5f - barW;
        const float barY = y + 8f;
        if (barX > x + 60f)
        {
            list.textRun(barX - 5f - minW, y + 15f, 9.5f, false, minTxt, c.secondaryLabel);
            const size_t steps = 16;
            const float sw = barW / cast(float) steps;
            foreach (k; 0 .. steps)
            {
                const float t = cast(float) k / cast(float) (steps - 1);
                list.fillRect(barX + cast(float) k * sw, barY, sw + 0.5f, barH, lerpColor(loCol, hiCol, t));
            }
            list.strokeRect(barX, barY, barW, barH, c.controlBorder, 1f, 2f);
            list.textRun(barX + barW + 5f, y + 15f, 9.5f, false, maxTxt, c.secondaryLabel);
        }
    }

    const float gap = max(0f, cfg.cellGap);
    const float cellW = (gw - gap * cast(float) (columns - 1)) / cast(float) columns;
    const float cellH = (gh - gap * cast(float) (rows - 1)) / cast(float) rows;
    if (cellW <= 0.5f || cellH <= 0.5f)
        return;
    const float rad = min(cfg.cellRadius, min(cellW, cellH) * 0.25f);

    foreach (r; 0 .. rows)
    {
        const float cy = gy + cast(float) r * (cellH + gap);
        if (r < cfg.rowLabels.length && cfg.rowLabels[r].length)
        {
            const lbl = cfg.rowLabels[r];
            list.textRun(gx - 6f - textW(lbl, 10f), cy + cellH * 0.5f + 3.5f, 10f, false, lbl, c.secondaryLabel);
        }
        foreach (col; 0 .. columns)
        {
            const idx = r * columns + col;
            const float cx = gx + cast(float) col * (cellW + gap);
            if (idx >= values.length || !isFinite(values[idx]))
            {
                list.strokeRect(cx, cy, cellW, cellH, c.separator, 1f, rad);
                continue;
            }
            const float t = cast(float) clamp((values[idx] - vMin) / span, 0.0, 1.0);
            const fillCol = lerpColor(loCol, hiCol, t);
            if (rad >= 0.5f && cellW >= 4f && cellH >= 4f)
                list.fillRoundedRect(cx, cy, cellW, cellH, rad, fillCol);
            else
                list.fillRect(cx, cy, cellW, cellH, fillCol);
        }
    }

    if (cfg.colLabels.length > 0)
    {
        float lastRight = x - 100f;
        foreach (col; 0 .. columns)
        {
            if (col >= cfg.colLabels.length || !cfg.colLabels[col].length)
                continue;
            const lbl = cfg.colLabels[col];
            const tw = textW(lbl, 10f);
            const centerX = gx + cast(float) col * (cellW + gap) + cellW * 0.5f;
            const lx = max(x, min(centerX - tw * 0.5f, x + bw - tw));
            if (lx < lastRight + 4f)
                continue;
            list.textRun(lx, gy + gh + 14f, 10f, false, lbl, c.secondaryLabel);
            lastRight = lx + tw;
        }
    }
}

/// Heatmap widget displaying a row-major matrix of numeric values.
Widget Heatmap(const(double)[] values, size_t columns, HeatmapConfig cfg = HeatmapConfig.init) @safe
{
    auto vCopy = values.dup;
    auto localCfg = cfg;
    localCfg.rowLabels = cfg.rowLabels.dup;
    localCfg.colLabels = cfg.colLabels.dup;
    auto w = Container().height(localCfg.heightPx > 16f ? localCfg.heightPx : 200f);
    if (localCfg.fillWidth)
        w = w.width(Length.percent(100));
    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        paintHeatmap(list, tokens, x, y, bw, bh, vCopy, columns, localCfg);
    });
}

// ---------------------------------------------------------------------------
// 5. BoxPlot
// ---------------------------------------------------------------------------

private double sortedPercentile(const(double)[] sorted, double p) @safe pure nothrow @nogc
{
    if (sorted.length == 0)
        return double.nan;
    if (sorted.length == 1)
        return sorted[0];
    const pos = clamp(p, 0.0, 1.0) * cast(double) (sorted.length - 1);
    const lo = cast(size_t) floor(pos);
    const hi = min(sorted.length - 1, lo + 1);
    const frac = pos - cast(double) lo;
    return sorted[lo] + (sorted[hi] - sorted[lo]) * frac;
}

/// Compute median, quartiles, 1.5 IQR whiskers and outliers for `samples`.
BoxStats boxStats(const(double)[] samples) @safe pure
{
    BoxStats st;
    double[] vals;
    vals.reserve(samples.length);
    foreach (v; samples)
        if (isFinite(v))
            vals ~= v;
    if (vals.length == 0)
        return st;

    sort(vals);
    st.valid = true;
    st.min = vals[0];
    st.max = vals[$ - 1];
    st.q1 = sortedPercentile(vals, 0.25);
    st.median = sortedPercentile(vals, 0.50);
    st.q3 = sortedPercentile(vals, 0.75);

    const iqr = st.q3 - st.q1;
    const loFence = st.q1 - 1.5 * iqr;
    const hiFence = st.q3 + 1.5 * iqr;

    bool haveLo = false;
    bool haveHi = false;
    foreach (v; vals)
    {
        if (v < loFence || v > hiFence)
        {
            st.outliers ~= v;
            continue;
        }
        if (!haveLo)
        {
            st.whiskerLo = v;
            haveLo = true;
        }
        st.whiskerHi = v;
        haveHi = true;
    }
    if (!haveLo)
        st.whiskerLo = st.q1;
    if (!haveHi)
        st.whiskerHi = st.q3;
    return st;
}

/// Paint a box plot into `(x, y, bw, bh)`.
void paintBoxPlot(ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float bw, float bh,
    const(BoxGroup)[] groups, const ref ChartConfig cfg) @safe
{
    if (bw <= 8f || bh <= 8f)
        return;
    const c = tokens.colors;
    const mode = themeModeOf(c);
    if (groups.length == 0)
    {
        paintEmptyState(list, x, y, bw, bh, cfg.emptyText, c.secondaryLabel);
        return;
    }

    auto stats = new BoxStats[groups.length];
    double dyLo = double.infinity;
    double dyHi = -double.infinity;
    size_t validCount = 0;
    foreach (i, ref g; groups)
    {
        stats[i] = boxStats(g.samples);
        if (!stats[i].valid)
            continue;
        validCount++;
        dyLo = min(dyLo, stats[i].min);
        dyHi = max(dyHi, stats[i].max);
    }
    if (validCount == 0 || !isFinite(dyLo))
    {
        paintEmptyState(list, x, y, bw, bh, cfg.emptyText, c.secondaryLabel);
        return;
    }

    double xlo = -0.5;
    double xhi = cast(double) groups.length - 0.5;
    double ylo = cfg.yAxis.includeZero ? min(dyLo, 0.0) : dyLo;
    double yhi = cfg.yAxis.includeZero ? max(dyHi, 0.0) : dyHi;
    if (!isNaN(cfg.yAxis.min)) ylo = cfg.yAxis.min;
    if (!isNaN(cfg.yAxis.max)) yhi = cfg.yAxis.max;
    foreach (ref m; cfg.yLines)
        if (isFinite(m.value) && isNaN(cfg.yAxis.max))
            yhi = max(yhi, m.value);

    double ystep = 0;
    if (cfg.compact)
    {
        if (!(yhi > ylo))
        {
            ylo -= 1;
            yhi += 1;
        }
    }
    else
    {
        const sc = niceScale(ylo, yhi, cfg.yAxis.tickCount);
        ystep = sc.step;
        if (isNaN(cfg.yAxis.min)) ylo = sc.lo;
        if (isNaN(cfg.yAxis.max)) yhi = sc.hi;
        if (!(yhi > ylo))
            yhi = ylo + sc.step;
    }

    double[] yTicks;
    string[] yLabels;
    double[] xTicks;
    string[] xLabels;
    float padL = 3f, padR = 3f, padT = 3f, padB = 3f;

    if (!cfg.compact)
    {
        yTicks = tickValues(ylo, yhi, ystep);
        float maxLabel = 0;
        foreach (v; yTicks)
        {
            const t = cfg.yAxis.formatTick !is null ? cfg.yAxis.formatTick(v) : formatChartTick(v, ystep);
            yLabels ~= t;
            maxLabel = max(maxLabel, textW(t));
        }
        padL = 10f + maxLabel;

        foreach (i, ref g; groups)
        {
            xTicks ~= cast(double) i;
            if (i < cfg.xAxis.categories.length && cfg.xAxis.categories[i].length)
                xLabels ~= cfg.xAxis.categories[i];
            else
                xLabels ~= g.label;
        }
        padB = 22f + (cfg.xAxis.title.length ? 14f : 0f);
        const lastHalf = xLabels.length ? textW(xLabels[$ - 1]) * 0.5f : 0f;
        padR = max(12f, lastHalf + 4f);
        const headerH = (cfg.title.length || cfg.yAxis.title.length) ? 22f : 0f;
        padT = 8f + headerH;
    }

    PlotFrame f = PlotFrame(x + padL, y + padT, bw - padL - padR, bh - padT - padB, xlo, xhi, ylo, yhi);
    if (f.pw <= 12f || f.ph <= 12f)
        return;

    if (!cfg.compact)
    {
        paintHeader(list, x, y, cfg.title, cfg.yAxis.title, c.label, c.secondaryLabel);
        paintXYAxesLayout(list, f, x, y, bw, bh, cfg, c, yTicks, yLabels, xTicks, xLabels);
    }

    list.clipPush(f.px - 1f, f.py - 1f, f.pw + 2f, f.ph + 2f);
    paintReferenceLines(list, f, cfg, c);

    const float slotPx = f.pw / cast(float) groups.length;
    const float boxW = clamp(slotPx * 0.52f, 8f, 44f);
    const float capHalf = boxW * 0.28f;

    foreach (i, ref st; stats)
    {
        if (!st.valid)
            continue;
        const col = chartPaletteColor(i, mode);
        const float cx = f.mx(cast(double) i);
        const float yWLo = f.my(st.whiskerLo);
        const float yWHi = f.my(st.whiskerHi);
        const float yQ1 = f.my(st.q1);
        const float yQ3 = f.my(st.q3);
        const float yMed = f.my(st.median);

        // Whisker stems and caps.
        list.line(cx, yWLo, cx, yQ1, 1.4f, col);
        list.line(cx, yQ3, cx, yWHi, 1.4f, col);
        list.line(cx - capHalf, yWLo, cx + capHalf, yWLo, 1.5f, col);
        list.line(cx - capHalf, yWHi, cx + capHalf, yWHi, 1.5f, col);

        // IQR box.
        const float bx = cx - boxW * 0.5f;
        const float by = min(yQ1, yQ3);
        const float bhh = max(2f, abs(yQ1 - yQ3));
        list.fillRoundedRect(bx, by, boxW, bhh, 2f, withAlpha(col, 0.24f));
        list.strokeRect(bx, by, boxW, bhh, col, 1.5f, 2f);

        // Median bar.
        list.line(bx + 1f, yMed, bx + boxW - 1f, yMed, 2.2f, col);

        // Outliers.
        foreach (ov; st.outliers)
        {
            const float oy = f.my(ov);
            list.fillCircle(cx, oy, 2.8f, withAlpha(col, 0.35f));
            list.strokeCircle(cx, oy, 2.8f, 1.2f, col);
        }
    }
    list.clipPop();

    if (cfg.compact)
        return;

    paintAxisLines(list, f, c.controlBorder);
}

/// Box plot widget comparing sample distributions across groups.
Widget BoxPlot(const(BoxGroup)[] groups, ChartConfig cfg = ChartConfig.init) @safe
{
    auto gCopy = new BoxGroup[groups.length];
    foreach (i, ref g; groups)
        gCopy[i] = BoxGroup(g.label, g.samples.dup);
    const localCfg = cfg;
    auto w = Container().height(localCfg.heightPx > 8f ? localCfg.heightPx : 200f);
    if (localCfg.fillWidth)
        w = w.width(Length.percent(100));
    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        paintBoxPlot(list, tokens, x, y, bw, bh, gCopy, localCfg);
    });
}

// ---------------------------------------------------------------------------
// Unit tests
// ---------------------------------------------------------------------------

unittest
{
    // boxStats on a clean ordered sample.
    const s1 = boxStats([1.0, 2, 3, 4, 5, 6, 7, 8, 9]);
    assert(s1.valid);
    assert(s1.min == 1.0 && s1.max == 9.0);
    assert(s1.q1 == 3.0 && s1.median == 5.0 && s1.q3 == 7.0);
    assert(s1.whiskerLo == 1.0 && s1.whiskerHi == 9.0);
    assert(s1.outliers.length == 0);

    // boxStats with low/high outliers and NaN ignored.
    const s2 = boxStats([-20.0, 10, 11, 12, 12, 13, 14, 15, 40, double.nan]);
    assert(s2.valid);
    assert(s2.min == -20.0 && s2.max == 40.0);
    assert(s2.whiskerLo == 10.0 && s2.whiskerHi == 15.0);
    assert(s2.outliers.length == 2);
    assert(s2.outliers[0] == -20.0 && s2.outliers[1] == 40.0);

    // Single value and empty/NaN samples.
    const s3 = boxStats([42.0]);
    assert(s3.valid && s3.median == 42.0 && s3.q1 == 42.0 && s3.q3 == 42.0);
    const s4 = boxStats([double.nan, double.infinity]);
    assert(!s4.valid);
}

unittest
{
    // Pie angle math: filtering, continuity and full 2*PI sweep.
    const slices = [
        PieSlice("A", 25),
        PieSlice("zero", 0),
        PieSlice("neg", -5),
        PieSlice("nan", double.nan),
        PieSlice("B", 50),
        PieSlice("C", 25),
    ];
    const arcs = computePieAngles(slices);
    assert(arcs.length == 3);
    assert(abs(arcs[0].fraction - 0.25) < 1e-9);
    assert(abs(arcs[1].fraction - 0.50) < 1e-9);
    assert(abs(arcs[2].fraction - 0.25) < 1e-9);
    assert(abs(arcs[0].startAngle - (-PI * 0.5)) < 1e-9);
    assert(abs(arcs[0].endAngle - arcs[1].startAngle) < 1e-9);
    assert(abs(arcs[1].endAngle - arcs[2].startAngle) < 1e-9);
    assert(abs((arcs[2].endAngle - arcs[0].startAngle) - 2.0 * PI) < 1e-9);

    assert(computePieAngles([PieSlice("empty", 0), PieSlice("bad", -1)]).length == 0);
}

unittest
{
    // Stacking totals: discrete bars and interpolated areas.
    const sA = barSeries("A", [XYPoint(0, 10), XYPoint(1, 20), XYPoint(2, 5)]);
    const sB = barSeries("B", [XYPoint(0, 5), XYPoint(2, 15)]);
    const gb = buildStackedGrid([sA, sB], ["x0", "x1", "x2"], false);
    assert(gb.hasData);
    assert(gb.xs.length == 3);
    assert(gb.totals == [15.0, 20.0, 20.0]);
    assert(gb.maxTotal == 20.0);
    assert(gb.base[1][0] == 10.0 && gb.top[1][0] == 15.0);
    assert(gb.base[1][1] == 20.0 && gb.top[1][1] == 20.0);

    const a1 = areaSeries("A", [XYPoint(0, 0), XYPoint(2, 10)]);
    const a2 = areaSeries("B", [XYPoint(0, 4), XYPoint(1, 4), XYPoint(2, 4)]);
    const ga = buildStackedGrid([a1, a2], null, true);
    assert(ga.hasData);
    assert(ga.xs == [0.0, 1.0, 2.0]);
    assert(abs(ga.totals[0] - 4.0) < 1e-9);
    assert(abs(ga.totals[1] - 9.0) < 1e-9);
    assert(abs(ga.totals[2] - 14.0) < 1e-9);
}

unittest
{
    import dui.app;

    // StackedBarChart render.
    DuiApp app;
    app.init((ref UiBuilder ui) {
        ChartConfig cfg;
        cfg.title = "Stacked bars";
        cfg.xAxis.categories = ["Mon", "Tue", "Wed"];
        return StackedBarChart([
            barSeries("A", [XYPoint(0, 4), XYPoint(1, 6), XYPoint(2, 3)]),
            barSeries("B", [XYPoint(0, 2), XYPoint(1, 5), XYPoint(2, 7)]),
        ], cfg);
    }, new SoftwareBackend(480, 240));
    app.dew.resize(480, 240);
    app.frame();
    assert(app.dew.list.cmds.length > 20);
}

unittest
{
    import dui.app;

    // StackedAreaChart render.
    DuiApp app;
    app.init((ref UiBuilder ui) {
        ChartConfig cfg;
        cfg.title = "Stacked area";
        return StackedAreaChart([
            areaSeries("A", [XYPoint(0, 2), XYPoint(1, 5), XYPoint(2, 4)]),
            areaSeries("B", [XYPoint(0, 1), XYPoint(1, 3), XYPoint(2, 6)]),
        ], cfg);
    }, new SoftwareBackend(480, 240));
    app.dew.resize(480, 240);
    app.frame();
    assert(app.dew.list.cmds.length > 20);
}

unittest
{
    import dui.app;

    // DonutChart and PieChart render.
    DuiApp app;
    app.init((ref UiBuilder ui) {
        DonutConfig dc;
        dc.title = "Donut";
        dc.centerValue = "100";
        dc.centerCaption = "total";
        dc.heightPx = 180;
        DonutConfig pc;
        pc.title = "Pie";
        pc.heightPx = 180;
        const slices = [PieSlice("Alpha", 45), PieSlice("Beta", 35), PieSlice("Gamma", 20)];
        return VStack(
            DonutChart(slices, dc),
            PieChart(slices, pc)
        ).spacing(8).width(Length.percent(100));
    }, new SoftwareBackend(480, 400));
    app.dew.resize(480, 400);
    app.frame();
    assert(app.dew.list.cmds.length > 20);
}

unittest
{
    import dui.app;

    // Heatmap render (including a NaN empty cell).
    DuiApp app;
    app.init((ref UiBuilder ui) {
        HeatmapConfig cfg;
        cfg.title = "Heatmap";
        cfg.rowLabels = ["R1", "R2"];
        cfg.colLabels = ["C1", "C2", "C3"];
        return Heatmap([1.0, double.nan, 5.0, 2.0, 4.0, 8.0], 3, cfg);
    }, new SoftwareBackend(480, 240));
    app.dew.resize(480, 240);
    app.frame();
    assert(app.dew.list.cmds.length > 20);
}

unittest
{
    import dui.app;

    // BoxPlot render.
    DuiApp app;
    app.init((ref UiBuilder ui) {
        ChartConfig cfg;
        cfg.title = "Box plot";
        cfg.yAxis.title = "ms";
        return BoxPlot([
            BoxGroup("A", [1.0, 2, 3, 4, 5, 14]),
            BoxGroup("B", [4.0, 5, 5, 6, 7, 8, 9]),
        ], cfg);
    }, new SoftwareBackend(480, 240));
    app.dew.resize(480, 240);
    app.frame();
    assert(app.dew.list.cmds.length > 20);
}

unittest
{
    import dui.app;

    // Empty-state render check across all extra charts.
    DuiApp app;
    app.init((ref UiBuilder ui) {
        return VStack(
            StackedBarChart(null),
            StackedAreaChart(null),
            DonutChart(null),
            Heatmap(null, 0),
            BoxPlot(null)
        ).spacing(4).width(Length.percent(100));
    }, new SoftwareBackend(480, 1080));
    app.dew.resize(480, 1080);
    app.frame();
    assert(app.dew.list.cmds.length >= 5);
}
