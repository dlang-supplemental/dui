/// Reusable chart widgets: line, area, step, bar, scatter, histogram and sparkline.
///
/// Every chart paints axes, nice tick labels, grid lines, an optional legend, threshold
/// lines and vertical markers, using the active theme tokens (light and dark). Data is
/// plain `XYPoint` slices; large series are reduced to a min/max envelope per
/// pixel column so spikes stay visible.
module dui.display.chart;

import dew;
import dew.layout : measureText;
import dui.theme;
import dui.theme_paint : hintCustomPaint;
import std.algorithm : max, min, sort;
import std.format : format;
import std.math : abs, ceil, floor, isFinite, isNaN, log10, pow, round;

/// One data point. `x` is time, a category index or any number.
struct XYPoint
{
    double x = double.nan;
    double y = double.nan;
}

/// How a series is drawn.
enum ChartKind
{
    line,
    area,
    step,
    bar,
    scatter,
}

/// Legend visibility.
enum ChartLegendMode
{
    automatic, /// shown when two or more series have a name
    show,
    hide,
}

/// One data series.
struct ChartSeries
{
    string name;
    const(XYPoint)[] points;
    ChartKind kind = ChartKind.line;
    ColorRgba color;
    bool hasColor;
    float lineWidth = 1.5f;
    float pointRadius = 2.5f;
    float fillAlpha = 0.22f; /// area fill opacity, 0..1
    float barFill = 0.8f;    /// fraction of a slot the bar group occupies
}

/// Axis options. Leave `min`/`max` as NaN to fit the data.
struct ChartAxis
{
    string title;
    double min = double.nan;
    double max = double.nan;
    size_t tickCount = 5;
    bool includeZero = false;
    string delegate(double) @safe formatTick;
    const(string)[] categories; /// x axis only: labels for x = 0, 1, 2 ...
}

/// A labelled vertical (x) or horizontal (y) reference line.
struct ChartMarker
{
    double value = 0;
    string label;
    ColorRgba color;
    bool hasColor;
    float alpha = 0.55f;
}

/// Chart configuration.
struct ChartConfig
{
    float heightPx = 200f;
    string title;
    ChartAxis xAxis;
    ChartAxis yAxis;
    ChartLegendMode legend = ChartLegendMode.automatic;
    const(ChartMarker)[] xMarkers; /// vertical lines, for example hitch events
    const(ChartMarker)[] yLines;   /// horizontal thresholds, for example a frame budget
    string emptyText = "No data";
    bool xGrid = false;
    bool yGrid = true;
    bool compact = false; /// sparkline mode: no axes, labels or legend
    bool fillWidth = true; /// width 100%; set false inside an HStack and use .flexGrow(1).minWidth(0)
}

/// A nice axis range.
struct ChartScale
{
    double lo;
    double hi;
    double step;
}

/// Round `range` to 1, 2, 5 or 10 times a power of ten.
double niceNumber(double range, bool roundIt) @safe pure nothrow @nogc
{
    if (!(range > 0) || !isFinite(range))
        return 1;
    const e = floor(log10(range));
    const p = pow(10.0, e);
    const f = range / p;
    double nf;
    if (roundIt)
        nf = f < 1.5 ? 1 : (f < 3 ? 2 : (f < 7 ? 5 : 10));
    else
        nf = f <= 1 ? 1 : (f <= 2 ? 2 : (f <= 5 ? 5 : 10));
    return nf * p;
}

/// Expand `[lo, hi]` to tick-aligned bounds with about `maxTicks` ticks.
ChartScale niceScale(double lo, double hi, size_t maxTicks = 5) @safe pure nothrow @nogc
{
    if (maxTicks < 2)
        maxTicks = 2;
    if (!(hi > lo))
    {
        const pad = lo == 0 ? 1.0 : abs(lo) * 0.1;
        lo -= pad;
        hi += pad;
    }
    const step = niceNumber(niceNumber(hi - lo, false) / cast(double) (maxTicks - 1), true);
    return ChartScale(floor(lo / step) * step, ceil(hi / step) * step, step);
}

/// Tick values inside `[lo, hi]` at multiples of `step`.
double[] tickValues(double lo, double hi, double step) @safe pure nothrow
{
    double[] r;
    if (!(step > 0) || !isFinite(lo) || !isFinite(hi))
        return r;
    double v = ceil(lo / step - 1e-9) * step;
    for (size_t i = 0; i < 64 && v <= hi + step * 1e-9; i++)
    {
        r ~= round(v / step) * step;
        v += step;
    }
    return r;
}

/// Default tick label: decimals follow the tick step, thousands collapse to "k".
string formatChartTick(double v, double step) @safe
{
    if (!isFinite(v))
        return "-";
    if (step > 0 && abs(v) < step * 1e-6)
        v = 0;
    if (step >= 1000 && abs(v) >= 10000)
        return format("%dk", cast(long) round(v / 1000));
    int dec = 0;
    if (step > 0 && step < 1)
        dec = cast(int) min(4.0, ceil(-log10(step) - 1e-9));
    return format("%.*f", dec, v);
}

/// Bin `values` into `bins` equal-width buckets; x is the bin centre, y the count.
XYPoint[] histogramBins(const(double)[] values, size_t bins, double lo = double.nan, double hi = double.nan) @safe
{
    if (bins == 0)
        bins = 1;
    double mn = double.infinity, mx = -double.infinity;
    foreach (v; values)
        if (isFinite(v))
        {
            mn = min(mn, v);
            mx = max(mx, v);
        }
    if (!isNaN(lo))
        mn = lo;
    if (!isNaN(hi))
        mx = hi;
    if (!(mx >= mn) || !isFinite(mn) || !isFinite(mx))
        return null;
    if (mx == mn)
        mx = mn + 1;
    const width = (mx - mn) / cast(double) bins;
    auto counts = new double[bins];
    counts[] = 0;
    foreach (v; values)
    {
        if (!isFinite(v) || v < mn || v > mx)
            continue;
        size_t i = cast(size_t) floor((v - mn) / width);
        if (i >= bins)
            i = bins - 1;
        counts[i] += 1;
    }
    auto pts = new XYPoint[bins];
    foreach (i; 0 .. bins)
        pts[i] = XYPoint(mn + (cast(double) i + 0.5) * width, counts[i]);
    return pts;
}

/// Series color from the theme-aware palette (8 distinct hues).
ColorRgba chartPaletteColor(size_t i, ThemeMode mode) @safe pure nothrow @nogc
{
    static immutable ubyte[3][8] dark = [
        [56, 189, 248], [244, 114, 182], [251, 191, 36], [52, 211, 153],
        [167, 139, 250], [251, 146, 60], [45, 212, 191], [248, 113, 113],
    ];
    static immutable ubyte[3][8] light = [
        [2, 132, 199], [219, 39, 119], [202, 138, 4], [5, 150, 105],
        [124, 58, 237], [234, 88, 12], [13, 148, 136], [220, 38, 38],
    ];
    const k = i % 8;
    return mode == ThemeMode.dark
        ? ColorRgba.rgb(dark[k][0], dark[k][1], dark[k][2])
        : ColorRgba.rgb(light[k][0], light[k][1], light[k][2]);
}

private ColorRgba withAlpha(ColorRgba c, float a) @safe pure nothrow @nogc
{
    const v = a <= 0 ? 0 : (a >= 1 ? 255 : cast(int) (a * 255));
    return ColorRgba.rgba(c.r, c.g, c.b, cast(ubyte) v);
}

/// Series constructors.
ChartSeries lineSeries(string name, const(XYPoint)[] pts) @safe
{
    ChartSeries s;
    s.name = name;
    s.points = pts;
    s.kind = ChartKind.line;
    return s;
}

/// ditto
ChartSeries areaSeries(string name, const(XYPoint)[] pts) @safe
{
    auto s = lineSeries(name, pts);
    s.kind = ChartKind.area;
    return s;
}

/// ditto
ChartSeries stepSeries(string name, const(XYPoint)[] pts) @safe
{
    auto s = lineSeries(name, pts);
    s.kind = ChartKind.step;
    return s;
}

/// ditto
ChartSeries barSeries(string name, const(XYPoint)[] pts) @safe
{
    auto s = lineSeries(name, pts);
    s.kind = ChartKind.bar;
    return s;
}

/// ditto
ChartSeries scatterSeries(string name, const(XYPoint)[] pts) @safe
{
    auto s = lineSeries(name, pts);
    s.kind = ChartKind.scatter;
    return s;
}

/// Give a series a fixed color instead of the palette color.
ChartSeries withColor(ChartSeries s, ColorRgba c) @safe pure nothrow @nogc
{
    s.color = c;
    s.hasColor = true;
    return s;
}

private struct Pt
{
    float x;
    float y;
}

private struct Frame
{
    float px, py, pw, ph; /// plot rectangle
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

private Pt[] screenPoints(const(XYPoint)[] pts, const ref Frame f, bool stepMode) @safe
{
    Pt[] r;
    const dense = cast(double) pts.length > cast(double) f.pw * 2.0;
    long curCol = long.min;
    size_t iMin, iMax;
    double vMin, vMax;
    bool have;

    void flush()
    {
        if (!have)
            return;
        const a = min(iMin, iMax), b = max(iMin, iMax);
        const ya = a == iMin ? vMin : vMax;
        const yb = b == iMin ? vMin : vMax;
        const xa = pts[a].x, xb = pts[b].x;
        r ~= Pt(f.mx(xa), f.my(ya));
        if (b != a)
            r ~= Pt(f.mx(xb), f.my(yb));
        have = false;
    }

    foreach (i, p; pts)
    {
        if (!isFinite(p.x) || !isFinite(p.y))
            continue;
        if (!dense)
        {
            const sx = f.mx(p.x);
            if (stepMode && r.length)
                r ~= Pt(sx, r[$ - 1].y);
            r ~= Pt(sx, f.my(p.y));
            continue;
        }
        const col = cast(long) floor(f.mx(p.x));
        if (col != curCol)
        {
            flush();
            curCol = col;
        }
        if (!have)
        {
            iMin = iMax = i;
            vMin = vMax = p.y;
            have = true;
        }
        else
        {
            if (p.y < vMin) { vMin = p.y; iMin = i; }
            if (p.y > vMax) { vMax = p.y; iMax = i; }
        }
    }
    flush();
    return r;
}

private float textW(const(char)[] t, float size = 10f, bool bold = false) @safe
{
    return measureText(t, size, bold);
}

private bool isBarKind(ChartKind k) @safe pure nothrow @nogc
{
    return k == ChartKind.bar;
}

/// Paint a chart into the rectangle `(x, y, bw, bh)`. `Chart` calls this from a custom-paint widget.
void paintChart(ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float bw, float bh,
    const(ChartSeries)[] series, const ref ChartConfig cfg) @safe
{
    if (bw <= 8f || bh <= 8f)
        return;
    const c = tokens.colors;
    const mode = (c.windowBackground.r + c.windowBackground.g + c.windowBackground.b) < 384 ? ThemeMode.dark : ThemeMode.light;
    const gridCol = c.separator;
    const axisCol = c.controlBorder;
    const labelCol = c.secondaryLabel;
    const textCol = c.label;

    // Data extents.
    double dxLo = double.infinity, dxHi = -double.infinity, dyLo = double.infinity, dyHi = -double.infinity;
    size_t usable = 0;
    bool anyBar = false;
    double slot = 0; // data-space width of one bar slot
    foreach (ref s; series)
    {
        size_t n = 0;
        foreach (ref p; s.points)
        {
            if (!isFinite(p.x) || !isFinite(p.y))
                continue;
            n++;
            dxLo = min(dxLo, p.x);
            dxHi = max(dxHi, p.x);
            dyLo = min(dyLo, p.y);
            dyHi = max(dyHi, p.y);
        }
        if (n > 0)
            usable += n;
        if (isBarKind(s.kind) && n > 0)
        {
            anyBar = true;
            if (slot == 0)
            {
                double prev = double.nan;
                double gap = double.infinity;
                foreach (ref p; s.points)
                {
                    if (!isFinite(p.x))
                        continue;
                    if (!isNaN(prev) && p.x > prev)
                        gap = min(gap, p.x - prev);
                    prev = p.x;
                }
                slot = isFinite(gap) ? gap : 1;
            }
        }
    }
    const haveCats = cfg.xAxis.categories.length > 0;
    if (haveCats)
    {
        dxLo = min(dxLo, 0.0);
        dxHi = max(dxHi, cast(double) cfg.xAxis.categories.length - 1);
        if (anyBar)
            slot = 1;
    }
    if (usable == 0 || !isFinite(dxLo))
    {
        const msg = cfg.emptyText;
        list.textRun(x + bw * 0.5f - textW(msg, 12f) * 0.5f, y + bh * 0.5f + 4f, 12f, false, msg, labelCol);
        return;
    }

    // X range.
    double xlo = dxLo, xhi = dxHi;
    if (anyBar)
    {
        xlo -= slot * 0.5;
        xhi += slot * 0.5;
    }
    if (!isNaN(cfg.xAxis.min)) xlo = cfg.xAxis.min;
    if (!isNaN(cfg.xAxis.max)) xhi = cfg.xAxis.max;
    if (!(xhi > xlo))
        xhi = xlo + 1;

    // Y range.
    double ylo = dyLo, yhi = dyHi;
    bool zeroBase = anyBar || cfg.yAxis.includeZero;
    foreach (ref s; series)
        if (s.kind == ChartKind.area)
            zeroBase = true;
    if (zeroBase)
    {
        ylo = min(ylo, 0.0);
        yhi = max(yhi, 0.0);
    }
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
        const padY = (yhi - ylo) * 0.12;
        if (!zeroBase && isNaN(cfg.yAxis.min)) ylo -= padY;
        if (isNaN(cfg.yAxis.max)) yhi += padY;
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

    // Tick labels (measured first so the left padding fits them).
    double[] yTicks;
    string[] yLabels;
    double[] xTicks;
    string[] xLabels;
    double xstep = 0;
    float padL = 3f, padR = 3f, padT = 3f, padB = 3f;
    float headerH = 0f;
    bool legendOn = false;
    size_t namedSeries = 0;
    foreach (ref s; series)
        if (s.name.length)
            namedSeries++;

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
            xstep = 1;
            foreach (i; 0 .. cfg.xAxis.categories.length)
            {
                xTicks ~= cast(double) i;
                xLabels ~= cfg.xAxis.categories[i];
            }
        }
        else
        {
            const approx = max(2, cfg.xAxis.tickCount);
            xstep = niceNumber(niceNumber(xhi - xlo, false) / cast(double) (approx - 1), true);
            xTicks = tickValues(xlo, xhi, xstep);
            foreach (v; xTicks)
                xLabels ~= cfg.xAxis.formatTick !is null ? cfg.xAxis.formatTick(v) : formatChartTick(v, xstep);
        }
        padB = 22f + (cfg.xAxis.title.length ? 14f : 0f);
        float lastHalf = xLabels.length ? textW(xLabels[$ - 1]) * 0.5f : 0f;
        padR = max(12f, lastHalf + 4f);

        legendOn = cfg.legend == ChartLegendMode.show
            || (cfg.legend == ChartLegendMode.automatic && namedSeries >= 2);
        if (cfg.legend == ChartLegendMode.hide)
            legendOn = false;
        if (cfg.title.length || cfg.yAxis.title.length || legendOn)
            headerH = 22f;
        padT = 8f + headerH;
    }

    Frame f;
    f.px = x + padL;
    f.py = y + padT;
    f.pw = bw - padL - padR;
    f.ph = bh - padT - padB;
    f.xlo = xlo;
    f.xhi = xhi;
    f.ylo = ylo;
    f.yhi = yhi;
    if (f.pw <= 12f || f.ph <= 12f)
        return;

    if (!cfg.compact)
    {
        // Header: title and y-axis title on the left, legend on the right.
        float hx = x + 4f;
        const hy = y + 15f;
        if (cfg.title.length)
        {
            list.textRun(hx, hy, 12f, true, cfg.title, textCol);
            hx += textW(cfg.title, 12f, true) + 10f;
        }
        if (cfg.yAxis.title.length)
            list.textRun(hx, hy, 10.5f, false, cfg.yAxis.title, labelCol);

        // Horizontal grid and y tick labels.
        foreach (i, v; yTicks)
        {
            const gy = f.my(v);
            if (cfg.yGrid)
                list.line(f.px, gy, f.px + f.pw, gy, 1f, gridCol);
            const t = yLabels[i];
            list.textRun(f.px - 6f - textW(t), gy + 3.5f, 10f, false, t, labelCol);
        }
        // X ticks, optional vertical grid, labels (skip overlaps).
        float lastRight = x - 100f;
        foreach (i, v; xTicks)
        {
            if (v < xlo - 1e-9 || v > xhi + 1e-9)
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

    list.clipPush(f.px - 1f, f.py - 1f, f.pw + 2f, f.ph + 2f);

    // Reference lines.
    foreach (ref m; cfg.yLines)
    {
        if (!isFinite(m.value) || m.value < ylo || m.value > yhi)
            continue;
        const col = m.hasColor ? m.color : c.warning;
        const gy = f.my(m.value);
        list.line(f.px, gy, f.px + f.pw, gy, 1f, withAlpha(col, m.alpha));
        if (!cfg.compact && m.label.length)
            list.textRun(f.px + f.pw - textW(m.label, 10f) - 4f, gy - 4f, 10f, false, m.label, col);
    }
    foreach (ref m; cfg.xMarkers)
    {
        if (!isFinite(m.value) || m.value < xlo || m.value > xhi)
            continue;
        const col = m.hasColor ? m.color : c.warning;
        const gx = f.mx(m.value);
        list.line(gx, f.py, gx, f.py + f.ph, 1.5f, withAlpha(col, m.alpha));
    }

    // Bars first, then areas, then lines and points.
    size_t barSeriesCount = 0;
    foreach (ref s; series)
        if (isBarKind(s.kind))
            barSeriesCount++;
    const baseY = f.my(max(ylo, min(yhi, 0.0)));
    size_t barIdx = 0;
    foreach (si, ref s; series)
    {
        const col = s.hasColor ? s.color : chartPaletteColor(si, mode);
        if (isBarKind(s.kind))
        {
            const slotPx = cast(float) (slot / (xhi - xlo)) * f.pw;
            const groupW = slotPx * (s.barFill <= 0 ? 0.8f : s.barFill);
            const barW = groupW / cast(float) max(1, barSeriesCount);
            foreach (ref p; s.points)
            {
                if (!isFinite(p.x) || !isFinite(p.y))
                    continue;
                const cx = f.mx(p.x) - groupW * 0.5f + barW * cast(float) barIdx;
                const top = f.my(max(ylo, min(yhi, p.y)));
                const by = min(top, baseY);
                const bhh = max(1f, abs(baseY - top));
                if (barW >= 6f)
                    list.fillRoundedRect(cx, by, max(1f, barW - 1f), bhh, 2f, col);
                else
                    list.fillRect(cx, by, max(1f, barW - (barW > 3 ? 1f : 0f)), bhh, col);
            }
            barIdx++;
        }
    }
    foreach (si, ref s; series)
    {
        if (s.kind != ChartKind.area)
            continue;
        const col = s.hasColor ? s.color : chartPaletteColor(si, mode);
        auto pts = screenPoints(s.points, f, false);
        if (pts.length < 2)
            continue;
        list.pathBegin();
        list.pathMoveTo(pts[0].x, baseY);
        foreach (p; pts)
            list.pathLineTo(p.x, p.y);
        list.pathLineTo(pts[$ - 1].x, baseY);
        list.pathClose();
        list.pathFill(withAlpha(col, s.fillAlpha));
    }
    foreach (si, ref s; series)
    {
        const col = s.hasColor ? s.color : chartPaletteColor(si, mode);
        if (s.kind == ChartKind.line || s.kind == ChartKind.area || s.kind == ChartKind.step)
        {
            auto pts = screenPoints(s.points, f, s.kind == ChartKind.step);
            if (pts.length == 1)
                list.fillCircle(pts[0].x, pts[0].y, s.pointRadius, col);
            if (pts.length < 2)
                continue;
            list.pathBegin();
            list.pathMoveTo(pts[0].x, pts[0].y);
            foreach (p; pts[1 .. $])
                list.pathLineTo(p.x, p.y);
            list.pathStroke(s.lineWidth, col, true);
        }
        else if (s.kind == ChartKind.scatter)
        {
            foreach (ref p; s.points)
            {
                if (!isFinite(p.x) || !isFinite(p.y))
                    continue;
                list.fillCircle(f.mx(p.x), f.my(p.y), s.pointRadius, withAlpha(col, 0.85f));
            }
        }
    }
    list.clipPop();

    if (cfg.compact)
        return;

    // Axis lines on top of the data.
    list.line(f.px, f.py + f.ph, f.px + f.pw, f.py + f.ph, 1f, axisCol);
    list.line(f.px, f.py, f.px, f.py + f.ph, 1f, axisCol);

    if (legendOn)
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
            if (s.kind == ChartKind.bar)
                list.fillRoundedRect(lx, ly - 8f, 9f, 9f, 2f, col);
            else if (s.kind == ChartKind.scatter)
                list.fillCircle(lx + 4.5f, ly - 3.5f, 3.5f, col);
            else
                list.line(lx, ly - 3.5f, lx + 12f, ly - 3.5f, 2.2f, col);
            list.textRun(lx + 17f, ly, 10.5f, false, s.name, textCol);
            lx += 18f + textW(s.name, 10.5f) + 14f;
        }
    }
}

/// Generic chart widget. Series are drawn by their own `kind`; the widget fills the available width.
Widget Chart(const(ChartSeries)[] series, ChartConfig cfg = ChartConfig.init) @safe
{
    auto sCopy = series.dup;
    const localCfg = cfg;
    auto w = Container().height(localCfg.heightPx > 8f ? localCfg.heightPx : 200f);
    if (localCfg.fillWidth)
        w = w.width(Length.percent(100));
    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        paintChart(list, tokens, x, y, bw, bh, sCopy, localCfg);
    });
}

private ChartSeries[] retyped(const(ChartSeries)[] series, ChartKind kind) @safe
{
    ChartSeries[] r;
    foreach (s; series)
    {
        ChartSeries t = s;
        t.kind = kind;
        r ~= t;
    }
    return r;
}

/// Line chart: every series is drawn as a polyline.
Widget LineChart(const(ChartSeries)[] series, ChartConfig cfg = ChartConfig.init) @safe
{
    return Chart(retyped(series, ChartKind.line), cfg);
}

/// Area chart: lines with a translucent fill down to zero.
Widget AreaChart(const(ChartSeries)[] series, ChartConfig cfg = ChartConfig.init) @safe
{
    return Chart(retyped(series, ChartKind.area), cfg);
}

/// Grouped bar chart. Set `cfg.xAxis.categories` to label the groups.
Widget BarChart(const(ChartSeries)[] series, ChartConfig cfg = ChartConfig.init) @safe
{
    return Chart(retyped(series, ChartKind.bar), cfg);
}

/// Scatter plot.
Widget ScatterChart(const(ChartSeries)[] series, ChartConfig cfg = ChartConfig.init) @safe
{
    return Chart(retyped(series, ChartKind.scatter), cfg);
}

/// Histogram of raw `values` in `bins` buckets (bars touch, y is the count).
Widget HistogramChart(const(double)[] values, size_t bins = 20, ChartConfig cfg = ChartConfig.init,
    string name = null) @safe
{
    auto s = barSeries(name, histogramBins(values, bins));
    s.barFill = 0.96f;
    if (cfg.yAxis.title.length == 0)
        cfg.yAxis.title = "count";
    return Chart([s], cfg);
}

/// Small axis-less trend line. Pass `filled = true` for an area sparkline.
Widget Sparkline(const(double)[] values, float heightPx = 28f, bool filled = false,
    ColorRgba color = ColorRgba.init, bool hasColor = false) @safe
{
    XYPoint[] pts;
    pts.reserve(values.length);
    foreach (i, v; values)
        pts ~= XYPoint(cast(double) i, v);
    auto s = filled ? areaSeries(null, pts) : lineSeries(null, pts);
    s.lineWidth = 1.4f;
    if (hasColor)
        s = withColor(s, color);
    ChartConfig cfg;
    cfg.compact = true;
    cfg.heightPx = heightPx;
    cfg.emptyText = "";
    return Chart([s], cfg);
}

unittest
{
    import dui.app;

    const sc = niceScale(0, 97, 5);
    assert(sc.lo == 0 && sc.hi == 100 && sc.step == 20);
    const sc2 = niceScale(3, 3, 5);
    assert(sc2.hi > sc2.lo);
    assert(tickValues(0, 100, 25) == [0.0, 25, 50, 75, 100]);
    assert(formatChartTick(0.5, 0.1) == "0.5");
    assert(formatChartTick(2000, 1000) == "2000");
    assert(formatChartTick(20000, 5000) == "20k");

    auto bins = histogramBins([1.0, 1, 2, 3, 9], 4);
    assert(bins.length == 4);
    double total = 0;
    foreach (b; bins)
        total += b.y;
    assert(total == 5);

    XYPoint[] a, b2;
    foreach (i; 0 .. 400)
    {
        a ~= XYPoint(i * 0.1, 8 + (i % 37 == 0 ? 25 : 0));
        b2 ~= XYPoint(i * 0.1, 7.5);
    }
    DuiApp app;
    app.init((ref UiBuilder ui) {
        ChartConfig cfg;
        cfg.title = "Frame time";
        cfg.yAxis.title = "ms";
        cfg.xAxis.title = "seconds";
        ChartConfig bc;
        bc.xAxis.categories = ["a", "b", "c"];
        return VStack(
            LineChart([lineSeries("A", a), lineSeries("B", b2)], cfg),
            AreaChart([areaSeries("A", a)]),
            BarChart([barSeries("n", [XYPoint(0, 3), XYPoint(1, 5), XYPoint(2, 2)])], bc),
            ScatterChart([scatterSeries("pts", a)]),
            HistogramChart([1.0, 2, 2, 3, 3, 3, 4, 4, 5], 5),
            Sparkline([1.0, 3, 2, 5, 4], 28f, true)
        ).spacing(8).width(Length.percent(100));
    }, new SoftwareBackend(640, 900));
    app.dew.resize(640, 900);
    app.frame();
    assert(app.dew.list.cmds.length > 100);
}
