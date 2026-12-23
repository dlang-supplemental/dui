/// Chart gallery: renders every dui.display.chart type in light and dark to PNG (headless software paint).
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

    // Extra chart gallery: stacked bar, stacked area, donut, pie, heatmap, box plot.
    XYPoint[] sa1, sa2, sa3;
    foreach (i; 0 .. 25)
    {
        const t = cast(double) i;
        sa1 ~= XYPoint(t, 180 + 25 * sin(t * 0.35));
        sa2 ~= XYPoint(t, 95 + 18 * cos(t * 0.28));
        sa3 ~= XYPoint(t, 55 + 12 * sin(t * 0.5 + 1.1));
    }
    const double[] heatVals = [
        4.2, 6.1, 8.5, 11.2, 9.0, 5.4, 3.8,
        5.1, 7.8, 12.4, double.nan, 10.6, 6.9, 4.3,
        6.0, 9.2, 14.8, 16.5, 12.1, 8.2, 5.0,
        4.8, 6.7, 10.3, 13.0, 9.7, 6.1, double.nan,
        3.5, 5.0, 7.2, 8.9, 6.8, 4.6, 3.1,
    ];
    const BoxGroup[] boxGroups = [
        BoxGroup("Lobby", [5.2, 5.6, 5.8, 6.0, 6.1, 6.3, 6.5, 6.8, 7.0, 9.8]),
        BoxGroup("City", [6.8, 7.2, 7.5, 7.9, 8.1, 8.4, 8.9, 9.3, 12.6, 13.9]),
        BoxGroup("Forest", [5.9, 6.3, 6.6, 6.9, 7.1, 7.4, 7.7, 8.0, 8.3]),
        BoxGroup("Menu", [2.4, 2.6, 2.8, 2.9, 3.0, 3.2, 3.3, 3.5, 5.7]),
    ];

    foreach (dark; [false, true])
    {
        DuiApp app;
        app.init((ref UiBuilder ui) {
            ChartConfig sbCfg;
            sbCfg.title = "Requests by tier";
            sbCfg.yAxis.title = "k/day";
            sbCfg.xAxis.categories = ["Mon", "Tue", "Wed", "Thu", "Fri"];
            sbCfg.heightPx = 220;
            sbCfg.fillWidth = false;

            ChartConfig saCfg;
            saCfg.title = "Memory footprint";
            saCfg.yAxis.title = "MB";
            saCfg.xAxis.title = "minute";
            saCfg.heightPx = 220;
            saCfg.fillWidth = false;

            DonutConfig dnCfg;
            dnCfg.title = "Traffic share";
            dnCfg.centerValue = "142k";
            dnCfg.centerCaption = "events";
            dnCfg.heightPx = 220;
            dnCfg.fillWidth = false;

            DonutConfig pieCfg;
            pieCfg.title = "Build time split";
            pieCfg.heightPx = 220;
            pieCfg.fillWidth = false;

            HeatmapConfig hmCfg;
            hmCfg.title = "Latency (ms)";
            hmCfg.rowLabels = ["us-e", "us-w", "eu-c", "ap-s", "sa-e"];
            hmCfg.colLabels = ["00h", "04h", "08h", "12h", "16h", "20h", "24h"];
            hmCfg.heightPx = 228;
            hmCfg.fillWidth = false;

            ChartConfig bpCfg;
            bpCfg.title = "Frame time by scene";
            bpCfg.yAxis.title = "ms";
            bpCfg.heightPx = 228;
            bpCfg.fillWidth = false;

            return hintSurface(VStack(
                HStack(
                    StackedBarChart([
                        barSeries("API", [XYPoint(0, 12), XYPoint(1, 16), XYPoint(2, 14), XYPoint(3, 19), XYPoint(4, 15)]),
                        barSeries("Web", [XYPoint(0, 8), XYPoint(1, 11), XYPoint(2, 10), XYPoint(3, 12), XYPoint(4, 9)]),
                        barSeries("Jobs", [XYPoint(0, 5), XYPoint(1, 6), XYPoint(2, 7), XYPoint(3, 5), XYPoint(4, 6)]),
                    ], sbCfg).flexGrow(1).minWidth(0),
                    StackedAreaChart([
                        areaSeries("Heap", sa1),
                        areaSeries("Cache", sa2),
                        areaSeries("Audio", sa3),
                    ], saCfg).flexGrow(1).minWidth(0)
                ).spacing(12).width(Length.percent(100)),
                HStack(
                    DonutChart([
                        PieSlice("Direct", 48),
                        PieSlice("Search", 31),
                        PieSlice("Social", 19),
                        PieSlice("Referral", 14),
                        PieSlice("Other", 8),
                    ], dnCfg).flexGrow(1).minWidth(0),
                    PieChart([
                        PieSlice("Compile", 42),
                        PieSlice("Link", 26),
                        PieSlice("Tests", 21),
                        PieSlice("Pack", 11),
                    ], pieCfg).flexGrow(1).minWidth(0)
                ).spacing(12).width(Length.percent(100)),
                HStack(
                    Heatmap(heatVals, 7, hmCfg).flexGrow(1).minWidth(0),
                    BoxPlot(boxGroups, bpCfg).flexGrow(1).minWidth(0)
                ).spacing(12).width(Length.percent(100))
            ).spacing(16).padding(16).width(Length.percent(100)), SurfaceRole.window);
        }, new SoftwareBackend(1000, 760));
        app.theme.reset(dark ? ThemeMode.dark : ThemeMode.light);
        app.dew.resize(1000, 760);
        app.frame();
        ubyte[] rgba;
        uint w, h;
        auto sw = cast(SoftwareBackend) app.dew.backend;
        if (sw !is null && sw.captureRgba(rgba, w, h))
        {
            const p = buildPath(outDir, dark ? "charts-extra-dark.png" : "charts-extra-light.png");
            write(p, encodeRgbaToPng(rgba, w, h));
            writeln("wrote ", p);
        }
        else
            writeln("capture failed");
    }
}
