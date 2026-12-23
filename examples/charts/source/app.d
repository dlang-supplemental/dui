/// Chart gallery: renders every dui.chart type in light and dark to PNG (headless software paint).
module charts_example;

import std.file : exists, mkdirRecurse, write;
import std.math : sin, cos, PI;
import std.path : buildPath;
import std.stdio : writeln;
import tgc.gcobj;
import dui;
import dew.screenshot : encodeRgbaToPng;

void main(string[] args)
{
    const outDir = args.length > 1 ? args[1] : "chart-gallery";
    if (!exists(outDir))
        mkdirRecurse(outDir);

    XYPoint[] a, b;
    foreach (i; 0 .. 1200)
    {
        const t = i * 0.02;
        a ~= XYPoint(t, 6.9 + 0.5 * sin(t * 3) + (i % 233 == 0 ? 14 : 0));
        b ~= XYPoint(t, 8.3 + 0.9 * cos(t * 2) + (i % 311 == 0 ? 9 : 0));
    }
    double[] samples;
    foreach (i; 0 .. 600)
        samples ~= 7.0 + 2.5 * sin(i * 1.7) * cos(i * 0.31) + (i % 50 == 0 ? 8 : 0);

    foreach (dark; [false, true])
    {
        DuiApp app;
        app.init((ref UiBuilder ui) {
            ChartConfig line;
            line.title = "Frame time";
            line.yAxis.title = "ms";
            line.xAxis.title = "seconds";
            line.yAxis.includeZero = true;
            ChartMarker budget;
            budget.value = 6.94;
            budget.label = "144 Hz budget";
            line.yLines = [budget];
            ChartMarker ev;
            ev.value = 4.66;
            line.xMarkers = [ev];
            ChartConfig bars;
            bars.title = "Hitches by kind";
            bars.xAxis.categories = ["duplicate", "VFR gap", "cadence", "other"];
            bars.heightPx = 150;
            bars.fillWidth = false;
            ChartConfig hist;
            hist.title = "Frame-time distribution";
            hist.xAxis.title = "ms";
            hist.heightPx = 150;
            hist.fillWidth = false;
            ChartConfig sc;
            sc.title = "Scatter";
            sc.heightPx = 150;
            sc.fillWidth = false;
            ChartConfig ar;
            ar.title = "Area";
            ar.heightPx = 150;
            ar.fillWidth = false;
            return hintSurface(VStack(
                LineChart([lineSeries("Baseline (A)", a), lineSeries("Candidate (B)", b)], line),
                HStack(
                    BarChart([barSeries("count", [XYPoint(0, 12), XYPoint(1, 4), XYPoint(2, 7), XYPoint(3, 2)])], bars).flexGrow(1).minWidth(0),
                    HistogramChart(samples, 24, hist).flexGrow(1).minWidth(0)
                ).spacing(12).width(Length.percent(100)),
                HStack(
                    AreaChart([areaSeries("A", a[0 .. 400])], ar).flexGrow(1).minWidth(0),
                    ScatterChart([scatterSeries("A", a[0 .. 300]), scatterSeries("B", b[0 .. 300])], sc).flexGrow(1).minWidth(0)
                ).spacing(12).width(Length.percent(100)),
                HStack(Label("Sparkline", LabelStyle.caption).width(70), Sparkline(samples[0 .. 80], 28, true).width(160),
                    Sparkline(samples[0 .. 80], 28).width(160)).spacing(12).alignItems(AlignItems.Center)
            ).spacing(14).padding(16).width(Length.percent(100)), SurfaceRole.window);
        }, new SoftwareBackend(1000, 760));
        app.theme.reset(dark ? ThemeMode.dark : ThemeMode.light);
        app.dew.resize(1000, 760);
        app.frame();
        ubyte[] rgba;
        uint w, h;
        auto sw = cast(SoftwareBackend) app.dew.backend;
        if (sw !is null && sw.captureRgba(rgba, w, h))
        {
            const p = buildPath(outDir, dark ? "charts-dark.png" : "charts-light.png");
            write(p, encodeRgbaToPng(rgba, w, h));
            writeln("wrote ", p);
        }
        else
            writeln("capture failed");
    }
}
