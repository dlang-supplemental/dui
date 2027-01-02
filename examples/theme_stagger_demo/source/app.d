/// Multi-window Win32 demo and automated frame-time benchmark for `dui.window.theme_queue`.
///
/// Modes:
///   dui-theme-stagger-demo.exe              Interactive 6-window tiled demo (Window 0 has controls)
///   dui-theme-stagger-demo.exe --bench      Automated sweep comparing simultaneous vs queued delays
///                                           (--windows=N, --out=<dir>, --waves-per-config=2)
module theme_stagger_demo;

import core.stdc.stdlib : exit;
import std.algorithm : clamp, max, min, sort;
import std.conv : to;
import std.file : exists, mkdirRecurse, readText, thisExePath, write;
import std.format : format;
import std.path : buildPath;
import std.process : spawnProcess, wait;
import std.stdio : writeln, stdout;
import std.string : split, splitLines, startsWith, strip;
import std.utf : toUTF16z;

import dui;

version (Windows)
{
    import core.atomic : atomicLoad, atomicStore, MemoryOrder;
    import core.sys.windows.windows;
    import core.thread : Thread;

    private enum UINT WM_DPICHANGED_ = 0x02E0;
    private enum UINT RDW_INVALIDATE_ = 0x0001;
    private enum UINT RDW_UPDATENOW_ = 0x0100;
    private enum UINT RDW_NOERASE_ = 0x0020;
    private enum uint SWP_NOACTIVATE_ = 0x0010;
    private enum uint SWP_NOZORDER_ = 0x0004;
    private enum DWORD DWMWA_USE_IMMERSIVE_DARK_MODE_ = 20;

    private extern (Windows) nothrow @nogc
    {
        alias DwmFlushFn = HRESULT function();
        ulong GetTickCount64();
        UINT GetDpiForWindow(HWND);
        BOOL RedrawWindow(HWND, const(RECT)*, HRGN, UINT);
        UINT RegisterWindowMessageW(LPCWSTR);
        BOOL PostMessageW(HWND, UINT, WPARAM, LPARAM);
        BOOL QueryPerformanceCounter(LARGE_INTEGER*);
        BOOL QueryPerformanceFrequency(LARGE_INTEGER*);
        BOOL SetForegroundWindow(HWND);
        HWND FindWindowW(LPCWSTR, LPCWSTR);
        BOOL SystemParametersInfoW(UINT, UINT, PVOID, UINT);
        HMODULE LoadLibraryW(LPCWSTR);
        FARPROC GetProcAddress(HMODULE, LPCSTR);
        int GetSystemMetrics(int);
        BOOL SetProcessDPIAware();
        BOOL EnableWindow(HWND, BOOL);
        BOOL IsWindow(HWND);
    }

    private __gshared DemoHost gDemoHost;
    private __gshared DwmFlushFn gDwmFlush;
    private __gshared bool gDwmProbed;

    private void ensureDwmFlush() @trusted nothrow
    {
        if (gDwmProbed)
            return;
        gDwmProbed = true;
        if (auto h = LoadLibraryW("dwmapi.dll"w.ptr))
            gDwmFlush = cast(DwmFlushFn) GetProcAddress(h, "DwmFlush");
    }

    private double qpcNowMs(long freq) @trusted @nogc nothrow
    {
        LARGE_INTEGER now;
        QueryPerformanceCounter(&now);
        return (cast(double) now.QuadPart * 1000.0) / cast(double) freq;
    }

    private struct BenchConfig
    {
        string label;
        bool queued;
        uint delayMs;
    }

    private struct FrameStats
    {
        double worstMs = 0;
        double p95Ms = 0;
        double p99Ms = 0;
        size_t over20Ms = 0;
        size_t sampleCount = 0;
    }

    private FrameStats computeStats(double[] deltas) @safe
    {
        FrameStats fs;
        if (!deltas.length)
            return fs;
        auto sorted = deltas.dup;
        sort(sorted);
        fs.sampleCount = sorted.length;
        fs.worstMs = sorted[$ - 1];
        const size_t i95 = min(sorted.length - 1, cast(size_t)(sorted.length * 0.95));
        const size_t i99 = min(sorted.length - 1, cast(size_t)(sorted.length * 0.99));
        fs.p95Ms = sorted[i95];
        fs.p99Ms = sorted[i99];
        foreach (d; sorted)
            if (d > 20.0)
                fs.over20Ms++;
        return fs;
    }

    private final class DwmFrameProbe
    {
        private Thread _thread;
        private shared bool _stop;
        private shared bool _recording;
        private double[] _samples;
        private long _freq;
        private double _lastMs;

        void start() @trusted
        {
            ensureDwmFlush();
            LARGE_INTEGER f;
            QueryPerformanceFrequency(&f);
            _freq = f.QuadPart;
            atomicStore!(MemoryOrder.rel)(_stop, false);
            atomicStore!(MemoryOrder.rel)(_recording, false);
            _thread = new Thread(&run);
            _thread.isDaemon = true;
            _thread.start();
        }

        void beginWave() @trusted
        {
            _samples.length = 0;
            _lastMs = qpcNowMs(_freq);
            atomicStore!(MemoryOrder.rel)(_recording, true);
        }

        double[] endWave() @trusted
        {
            atomicStore!(MemoryOrder.rel)(_recording, false);
            return _samples.dup;
        }

        void stop() @trusted
        {
            atomicStore!(MemoryOrder.rel)(_stop, true);
            atomicStore!(MemoryOrder.rel)(_recording, false);
            if (_thread !is null)
            {
                try _thread.join(false);
                catch (Exception) {}
                _thread = null;
            }
        }

        private void run() @trusted
        {
            while (!atomicLoad!(MemoryOrder.acq)(_stop))
            {
                if (gDwmFlush !is null)
                    gDwmFlush();
                else
                    Sleep(8);

                const double nowMs = qpcNowMs(_freq);
                if (atomicLoad!(MemoryOrder.acq)(_recording))
                {
                    if (_lastMs > 0)
                        _samples ~= (nowMs - _lastMs);
                }
                _lastMs = nowMs;
            }
        }
    }

    private final class DemoHost
    {
        int index;
        int total;
        bool benchMode;
        string queueNamespace;
        string benchOutDir;
        uint delayMs = defaultThemeQueueInterWindowDelayMs;
        bool lastWaveQueued = true;

        uint selfPid;
        HWND hwnd;
        HINSTANCE hInst;
        float scale = 1.0f;
        DuiApp app;
        DuiWin32DibBackend gdi;
        Win32FramePacer pacer;
        ThemeTransitionCoordinator queue;

        UINT msgToggleStaggered;
        UINT msgToggleSimultaneous;
        UINT msgSetDelay;
        UINT msgBenchWaveDone;
        UINT msgCloseAll;

        State!string statusText = State!string("Ready");
        State!string metricsText = State!string("");
        State!uint selectedDelay = State!uint(defaultThemeQueueInterWindowDelayMs);
        State!bool isDarkState = State!bool(false);

        long qpcFreq;
        bool trackingWave;
        int activeWaveId;
        double waveStartMs;
        double lastFrameMs;
        double[] waveFrameDeltas;
        bool waveStartedDark;

        bool buttonHeld;

        // Interactive demo child PIDs (Window 0 owns them)
        HWND[] workerHwnds;
        bool spawnedChildren;

        // Benchmark orchestrator state (Window 0 only)
        DwmFrameProbe dwmProbe;
        int benchConfigIdx;
        int benchWaveInConfig;
        int wavesPerConfig = 2;
        BenchConfig[] benchConfigs;
        double[] benchDwmSamples;
        double[] benchWorkerSamples;
        double benchWaveWallStartMs;
        int benchWaveDoneCount;
        string[] benchSummaryRows;
        bool benchFinished;

        this(int index, int total, bool benchMode, string queueNamespace, string benchOutDir, int wavesPerConfig) @trusted
        {
            this.index = index;
            this.total = total;
            this.benchMode = benchMode;
            this.queueNamespace = queueNamespace;
            this.benchOutDir = benchOutDir;
            this.wavesPerConfig = wavesPerConfig;
            this.selfPid = GetCurrentProcessId();

            LARGE_INTEGER f;
            QueryPerformanceFrequency(&f);
            qpcFreq = f.QuadPart;

            msgToggleStaggered = RegisterWindowMessageW((queueNamespace ~ ".ToggleStaggered").toUTF16z);
            msgToggleSimultaneous = RegisterWindowMessageW((queueNamespace ~ ".ToggleSimul").toUTF16z);
            msgSetDelay = RegisterWindowMessageW((queueNamespace ~ ".SetDelay").toUTF16z);
            msgBenchWaveDone = RegisterWindowMessageW((queueNamespace ~ ".WaveDone").toUTF16z);
            msgCloseAll = RegisterWindowMessageW((queueNamespace ~ ".CloseAll").toUTF16z);

            statusText = State!string(index == 0 ? "Foreground (Priority 0)" : format("Visible Window %d", index));
            selectedDelay = State!uint(delayMs);

            if (benchMode && index == 0)
            {
                benchConfigs = [
                    BenchConfig("simultaneous", false, 0),
                    BenchConfig("queued", true, 0),
                    BenchConfig("queued", true, 25),
                    BenchConfig("queued", true, 50),
                    BenchConfig("queued", true, 75),
                    BenchConfig("queued", true, 100),
                ];
            }
        }

        RECT computeTileRect() const @trusted nothrow
        {
            RECT wa;
            SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0);
            const int waW = wa.right - wa.left;
            const int waH = wa.bottom - wa.top;
            const int cols = total <= 1 ? 1 : (total <= 4 ? 2 : 3);
            const int rows = (total + cols - 1) / cols;
            const int gap = 10;
            const int tileW = max(360, (waW - gap * (cols + 1)) / cols);
            const int tileH = max(260, (waH - gap * (rows + 1)) / rows);
            const int col = index % cols;
            const int row = index / cols;
            RECT r;
            r.left = wa.left + gap + col * (tileW + gap);
            r.top = wa.top + gap + row * (tileH + gap);
            r.right = r.left + tileW;
            r.bottom = r.top + tileH;
            return r;
        }

        Widget buildUi(ref UiBuilder ui) @safe
        {
            const bool isController = (index == 0 && !benchMode);
            Widget[] headerItems;
            headerItems ~= Label(format("DUI Window %d / %d", index + 1, total), LabelStyle.title3).margin(0);
            headerItems ~= Spacer();
            headerItems ~= Badge(isDarkState.value ? "Dark" : "Light", BadgeVariant.secondary);
            headerItems ~= Badge(statusText.value, queue !is null && queue.isActiveTurn() ? BadgeVariant.accent : BadgeVariant.outline);

            Widget[] topControls;
            if (isController)
            {
                Widget[] delayBtns;
                foreach (d; [0u, 25u, 50u, 75u, 100u, 150u])
                {
                    const uint captured = d;
                    delayBtns ~= StyledButton(
                        format("%dms", d),
                        selectedDelay.value == d ? ButtonVariant.accent : ButtonVariant.secondary,
                        () @trusted {
                            delayMs = captured;
                            selectedDelay = captured;
                            if (queue !is null)
                                queue.setInterWindowDelayMs(captured);
                            broadcastToAll(msgSetDelay, captured, 0);
                            statusText = format("Delay set to %d ms", captured);
                        });
                }

                topControls ~= HStack(
                    StyledButton("Toggle Staggered (Queue)", ButtonVariant.accent,
                        () @trusted { triggerInteractiveWave(true); }),
                    StyledButton("Toggle Simultaneous (Old)", ButtonVariant.secondary,
                        () @trusted { triggerInteractiveWave(false); })
                ).spacing(8).alignItems(AlignItems.Center);

                topControls ~= HStack(
                    Label("Inter-window delay:", LabelStyle.secondary).margin(0),
                    HStack(delayBtns).spacing(4)
                ).spacing(8).alignItems(AlignItems.Center);

                if (metricsText.value.length)
                    topControls ~= Label(metricsText.value, LabelStyle.caption).margin(0);
            }

            // Realistic moderately dense dashboard payload so each repaint reflects a real DUI app
            auto sidebar = VStack(
                Label("WORKSPACE", LabelStyle.caption).margin(0),
                Label("Overview", LabelStyle.body).margin(0),
                Label("Activity", LabelStyle.secondary).margin(0),
                Label("Themes", LabelStyle.secondary).margin(0),
                Label("Diagnostics", LabelStyle.secondary).margin(0),
                Label("Settings", LabelStyle.secondary).margin(0),
                Spacer(),
                Label(format("PID %d", selfPid), LabelStyle.caption).margin(0),
            ).spacing(8).padding(12).width(126).alignItems(AlignItems.Stretch);

            auto statRow = HStack(
                Card(VStack(
                    Label("Frame Budget", LabelStyle.caption).margin(0),
                    Label("16.6 ms", LabelStyle.title2).margin(0),
                    MeterBar(0.62f, MeterTone.accent),
                ).spacing(6)).flexGrow(1),
                Card(VStack(
                    Label("Lerp Duration", LabelStyle.caption).margin(0),
                    Label("225 ms", LabelStyle.title2).margin(0),
                    MeterBar(0.45f, MeterTone.success),
                ).spacing(6)).flexGrow(1),
                Card(VStack(
                    Label("Gap Delay", LabelStyle.caption).margin(0),
                    Label(format("%d ms", selectedDelay.value), LabelStyle.title2).margin(0),
                    MeterBar(clamp(selectedDelay.value / 150.0f, 0f, 1f), MeterTone.warning),
                ).spacing(6)).flexGrow(1),
            ).spacing(8).width(Length.percent(100));

            Widget[] rows;
            foreach (r; 0 .. 8)
            {
                rows ~= HStack(
                    Badge(r % 2 == 0 ? "UI" : "DWM", r % 2 == 0 ? BadgeVariant.accent : BadgeVariant.secondary),
                    Label(format("Surface layer #%d — theme token repaint sample", r + 1), LabelStyle.body).flexGrow(1).margin(0),
                    MeterBar(clamp(0.20f + 0.1f * r, 0f, 1f), MeterTone.autoThreshold).width(90),
                ).spacing(8).paddingXY(8, 5).alignItems(AlignItems.Center).width(Length.percent(100));
            }

            Widget[] mainItems;
            mainItems ~= HStack(headerItems).spacing(8).alignItems(AlignItems.Center).width(Length.percent(100));
            if (topControls.length)
                mainItems ~= Card(VStack(topControls).spacing(8)).width(Length.percent(100));
            mainItems ~= statRow;
            mainItems ~= Card(VStack(rows).spacing(4)).flexGrow(1).width(Length.percent(100));

            return HStack(
                hintSurface(sidebar, SurfaceRole.sidebar, false, 0f),
                VStack(mainItems).spacing(10).padding(12).flexGrow(1).alignItems(AlignItems.Stretch)
            ).spacing(0).width(Length.percent(100)).height(Length.percent(100));
        }

        bool createWindow() @trusted
        {
            gDemoHost = this;
            initDuiWin32Measure();
            hInst = GetModuleHandleW(null);
            WNDCLASSW wc;
            wc.lpfnWndProc = &demoWndProc;
            wc.hInstance = hInst;
            wc.hCursor = LoadCursorW(null, IDC_ARROW);
            wc.lpszClassName = "DuiThemeStaggerDemoWnd"w.ptr;
            const auto atom = RegisterClassW(&wc);
            const DWORD regErr = GetLastError();

            const rect = computeTileRect();
            const title = format("DUI Stagger %s %d", benchMode ? "Bench" : "Demo", index);
            hwnd = CreateWindowExW(
                0,
                "DuiThemeStaggerDemoWnd"w.ptr,
                title.toUTF16z,
                WS_OVERLAPPEDWINDOW,
                rect.left, rect.top,
                rect.right - rect.left,
                rect.bottom - rect.top,
                null, null, hInst, null);
            if (hwnd is null)
            {
                writeln("CreateWindowExW failed: err=", GetLastError(), " atom=", atom, " regErr=", regErr,
                    " rect=", rect.left, ",", rect.top, " ", rect.right - rect.left, "x", rect.bottom - rect.top);
                return false;
            }

            const dpi = GetDpiForWindow(hwnd);
            scale = dpi > 0 ? cast(float) dpi / 96.0f : 1.0f;
            setDuiWin32MeasureScale(scale);

            gdi = new DuiWin32DibBackend();
            pacer = new Win32FramePacer();
            app.bind(statusText);
            app.bind(metricsText);
            app.bind(selectedDelay);
            app.bind(isDarkState);
            app.theme.reset(ThemeMode.light);
            prepareDuiWin32Host(app);
            app.init(&buildUi, gdi);

            RECT crc;
            GetClientRect(hwnd, &crc);
            app.dew.syncFromFramebuffer(max(1, crc.right - crc.left), max(1, crc.bottom - crc.top), ScaleFactor.uniform(scale));
            syncNativeWindowFrame(cast(void*) hwnd, app.theme);

            queue = new ThemeTransitionCoordinator(
                cast(void*) hwnd,
                (bool targetDark, float lerpMs) @trusted {
                    startLerpNow(targetDark, lerpMs, true);
                },
                queueNamespace,
                delayMs,
                defaultThemeTransitionLerpMs);
            queue.setCurrentDark(false);
            queue.onTurnTelemetry = (bool targetDark, bool wasQueued, ulong waitMs) @trusted {
                if (!benchMode)
                    statusText = wasQueued ? format("Lerping (waited %d ms)", waitMs) : "Lerping (immediate)";
            };

            pacer.attach(cast(void*) hwnd);
            ShowWindow(hwnd, index == 0 ? SW_SHOWNORMAL : SW_SHOWNOACTIVATE);
            UpdateWindow(hwnd);
            if (index == 0)
                SetForegroundWindow(hwnd);
            return true;
        }

        void startLerpNow(bool targetDark, float lerpMs, bool fromQueue) @trusted
        {
            isDarkState = targetDark;
            app.theme.setMode(targetDark ? ThemeMode.dark : ThemeMode.light, lerpMs);
            syncNativeWindowFrame(cast(void*) hwnd, app.theme);
            if (fromQueue)
                statusText = targetDark ? "Transitioning -> Dark" : "Transitioning -> Light";
            else
                statusText = "Simultaneous lerp";

            trackingWave = true;
            waveStartMs = qpcNowMs(qpcFreq);
            lastFrameMs = waveStartMs;
            waveFrameDeltas.length = 0;

            pacer.setActive(true);
            InvalidateRect(hwnd, null, FALSE);
        }

        void finishLerpTracking() @trusted
        {
            if (!trackingWave)
                return;
            trackingWave = false;
            const double endMs = qpcNowMs(qpcFreq);
            const auto stats = computeStats(waveFrameDeltas);
            if (benchMode)
            {
                try
                {
                    if (!exists(benchOutDir))
                        mkdirRecurse(benchOutDir);
                    string body_ = format("start=%.3f\nend=%.3f\n", waveStartMs, endMs);
                    foreach (d; waveFrameDeltas)
                        body_ ~= format("%.3f\n", d);
                    write(buildPath(benchOutDir, format("w_%d_wave_%d.txt", index, activeWaveId)), body_);
                }
                catch (Exception) {}
                HWND ctrl = FindWindowW("DuiThemeStaggerDemoWnd"w.ptr, "DUI Stagger Bench 0"w.ptr);
                if (ctrl !is null)
                    PostMessageW(ctrl, msgBenchWaveDone, activeWaveId, 0);
            }
            else
            {
                statusText = format("Done (max %.1f ms)", stats.worstMs);
            }
        }

        void spawnWorkers() @trusted
        {
            if (index != 0 || spawnedChildren)
                return;
            spawnedChildren = true;
            const exe = thisExePath();
            foreach (i; 1 .. total)
            {
                string[] args = [
                    exe,
                    "--worker",
                    format("--index=%d", i),
                    format("--total=%d", total),
                    format("--namespace=%s", queueNamespace),
                    format("--delay=%d", delayMs),
                ];
                if (benchMode)
                {
                    args ~= "--bench";
                    args ~= format("--out=%s", benchOutDir);
                }
                spawnProcess(args);
            }
        }

        void collectWorkerHwnds() @trusted
        {
            workerHwnds.length = 0;
            foreach (i; 0 .. total)
            {
                const title = format("DUI Stagger %s %d", benchMode ? "Bench" : "Demo", i);
                HWND h = FindWindowW("DuiThemeStaggerDemoWnd"w.ptr, title.toUTF16z);
                if (h !is null)
                    workerHwnds ~= h;
            }
        }

        void broadcastToAll(UINT msg, WPARAM wp, LPARAM lp) @trusted
        {
            collectWorkerHwnds();
            foreach (h; workerHwnds)
                PostMessageW(h, msg, wp, lp);
        }

        void triggerInteractiveWave(bool staggered) @trusted
        {
            const bool nextDark = !isDarkState.value;
            lastWaveQueued = staggered;
            metricsText = staggered
                ? format("Last wave: Staggered queue (%d ms gap), %d windows", delayMs, total)
                : format("Last wave: Simultaneous (old QPC style), %d windows", total);
            broadcastToAll(staggered ? msgToggleStaggered : msgToggleSimultaneous, nextDark ? 1 : 0, 0);
        }

        void startNextBenchWave() @trusted
        {
            if (benchConfigIdx >= benchConfigs.length)
            {
                finalizeBenchmark();
                return;
            }
            const cfg = benchConfigs[benchConfigIdx];
            const bool targetDark = (benchWaveInConfig % 2 == 0);
            benchWaveDoneCount = 0;
            const int waveId = benchConfigIdx * 10 + benchWaveInConfig;
            activeWaveId = waveId;

            if (cfg.queued)
            {
                delayMs = cfg.delayMs;
                selectedDelay = cfg.delayMs;
                if (queue !is null)
                    queue.setInterWindowDelayMs(cfg.delayMs);
                broadcastToAll(msgSetDelay, cfg.delayMs, 0);
            }

            SetForegroundWindow(hwnd);
            benchWaveWallStartMs = qpcNowMs(qpcFreq);
            dwmProbe.beginWave();
            broadcastToAll(cfg.queued ? msgToggleStaggered : msgToggleSimultaneous, targetDark ? 1 : 0, waveId);
        }

        void onBenchWaveReported(int waveId) @trusted
        {
            benchWaveDoneCount++;
            if (benchWaveDoneCount < total)
                return;

            auto dwmDelta = dwmProbe.endWave();
            const double wallMs = qpcNowMs(qpcFreq) - benchWaveWallStartMs;
            double[] workerDeltas;
            double minStart = double.max;
            double maxEnd = 0;

            foreach (i; 0 .. total)
            {
                const p = buildPath(benchOutDir, format("w_%d_wave_%d.txt", i, waveId));
                if (!exists(p))
                    continue;
                try
                {
                    foreach (line; readText(p).splitLines())
                    {
                        const s = line.strip();
                        if (!s.length) continue;
                        if (s.startsWith("start="))
                            minStart = min(minStart, to!double(s[6 .. $]));
                        else if (s.startsWith("end="))
                            maxEnd = max(maxEnd, to!double(s[4 .. $]));
                        else
                            workerDeltas ~= to!double(s);
                    }
                }
                catch (Exception) {}
            }

            benchDwmSamples ~= dwmDelta;
            benchWorkerSamples ~= workerDeltas;

            benchWaveInConfig++;
            if (benchWaveInConfig >= wavesPerConfig)
            {
                const cfg = benchConfigs[benchConfigIdx];
                const dwmSt = computeStats(benchDwmSamples);
                const wkSt = computeStats(benchWorkerSamples);
                const double avgWaveMs = wallMs; // last wave total wall duration
                benchSummaryRows ~= format(
                    "%-13s | %5d | %10.2f | %8.2f | %8.2f | %8d | %12.2f | %10.2f | %9.0f",
                    cfg.label, cfg.delayMs,
                    dwmSt.worstMs, dwmSt.p95Ms, dwmSt.p99Ms, cast(int) dwmSt.over20Ms,
                    wkSt.worstMs, wkSt.p95Ms, avgWaveMs);

                benchDwmSamples.length = 0;
                benchWorkerSamples.length = 0;
                benchWaveInConfig = 0;
                benchConfigIdx++;
            }

            // Brief settle gap before next wave
            SetTimer(hwnd, 0xBEEF_0002, 450, null);
        }

        void finalizeBenchmark() @trusted
        {
            if (benchFinished)
                return;
            benchFinished = true;
            if (dwmProbe !is null)
                dwmProbe.stop();

            string report = "Mode          | Delay | DWM Worst  | DWM p95  | DWM p99  | DWM>20ms | Worker Worst | Worker p95 | Wave (ms)\n";
            report ~= "--------------|-------|------------|----------|----------|----------|--------------|------------|----------\n";
            foreach (r; benchSummaryRows)
                report ~= r ~ "\n";

            writeln(report);
            stdout.flush();
            try
            {
                if (!exists(benchOutDir))
                    mkdirRecurse(benchOutDir);
                write(buildPath(benchOutDir, "results.txt"), report);
            }
            catch (Exception) {}

            broadcastToAll(msgCloseAll, 0, 0);
            DestroyWindow(hwnd);
        }

        int runLoop() @trusted
        {
            spawnWorkers();
            if (benchMode && index == 0)
            {
                dwmProbe = new DwmFrameProbe();
                dwmProbe.start();
                SetTimer(hwnd, 0xBEEF_0001, 1400, null); // wait for all worker HWNDs to come up
            }

            MSG msg;
            while (GetMessageW(&msg, null, 0, 0) > 0)
            {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
            return cast(int) msg.wParam;
        }

        LRESULT handle(UINT msg, WPARAM wp, LPARAM lp) @trusted
        {
            if (queue !is null && queue.handleWin32Message(msg, wp, lp))
                return 0;

            if (msg == msgToggleStaggered)
            {
                activeWaveId = cast(int) lp;
                if (queue !is null)
                    queue.enqueueTransition(wp != 0, true);
                else
                    startLerpNow(wp != 0, defaultThemeTransitionLerpMs, false);
                return 0;
            }
            if (msg == msgToggleSimultaneous)
            {
                activeWaveId = cast(int) lp;
                startLerpNow(wp != 0, defaultThemeTransitionLerpMs, false);
                return 0;
            }
            if (msg == msgSetDelay)
            {
                delayMs = cast(uint) wp;
                selectedDelay = delayMs;
                if (queue !is null)
                    queue.setInterWindowDelayMs(delayMs);
                return 0;
            }
            if (msg == msgBenchWaveDone && benchMode && index == 0)
            {
                onBenchWaveReported(cast(int) wp);
                return 0;
            }
            if (msg == msgCloseAll)
            {
                DestroyWindow(hwnd);
                return 0;
            }

            switch (msg)
            {
            case WM_ERASEBKGND:
                return 1;
            case WM_PAINT:
                {
                    PAINTSTRUCT ps;
                    auto dc = BeginPaint(hwnd, &ps);
                    scope (exit) EndPaint(hwnd, &ps);
                    gdi.clearColor = app.theme.current.colors.windowBackground;
                    gdi.target = dc;
                    app.frame(0);
                    gdi.target = null;

                    if (trackingWave)
                    {
                        const double nowMs = qpcNowMs(qpcFreq);
                        if (nowMs > lastFrameMs)
                            waveFrameDeltas ~= (nowMs - lastFrameMs);
                        lastFrameMs = nowMs;
                    }

                    import dui.window.win32_live : syncDuiWin32Pacer;
                    syncDuiWin32Pacer(hwnd, pacer, app);
                    if (queue !is null)
                        queue.updateAnimationState(app.theme.animating);
                    if (trackingWave && !app.theme.animating)
                        finishLerpTracking();
                }
                return 0;
            case WM_APP_FRAME_TICK:
                import dui.window.win32_live : handleDuiWin32FrameTick, syncDuiWin32Pacer;
                if (handleDuiWin32FrameTick(pacer, app))
                    InvalidateRect(hwnd, null, FALSE);
                syncDuiWin32Pacer(hwnd, pacer, app);
                if (queue !is null)
                    queue.updateAnimationState(app.theme.animating);
                if (trackingWave && !app.theme.animating)
                    finishLerpTracking();
                return 0;
            case WM_TIMER:
                if (benchMode && index == 0 && wp == 0xBEEF_0001)
                {
                    collectWorkerHwnds();
                    if (workerHwnds.length >= total)
                    {
                        KillTimer(hwnd, 0xBEEF_0001);
                        startNextBenchWave();
                    }
                    return 0;
                }
                if (benchMode && index == 0 && wp == 0xBEEF_0002)
                {
                    KillTimer(hwnd, 0xBEEF_0002);
                    startNextBenchWave();
                    return 0;
                }
                {
                    import dui.window.win32_live : handleDuiWin32BlinkTimer, syncDuiWin32Pacer;
                    if (handleDuiWin32BlinkTimer(wp, app))
                        InvalidateRect(hwnd, null, FALSE);
                    syncDuiWin32Pacer(hwnd, pacer, app);
                }
                break;
            case WM_SETTINGCHANGE:
                if (queue !is null)
                    queue.handleSystemSettingChange(lp, systemPrefersDark());
                break;
            case WM_SIZE:
                if (wp != SIZE_MINIMIZED)
                {
                    RECT rc;
                    GetClientRect(hwnd, &rc);
                    setDuiWin32MeasureScale(scale);
                    import dui.window.win32_live : applyDuiWin32ClientResize;
                    applyDuiWin32ClientResize(app, max(1, rc.right - rc.left), max(1, rc.bottom - rc.top), scale);
                    RedrawWindow(hwnd, null, null, RDW_INVALIDATE_ | RDW_UPDATENOW_ | RDW_NOERASE_);
                }
                return 0;
            case 0x0232: // WM_EXITSIZEMOVE
                if (gdi !is null)
                    gdi.trim();
                InvalidateRect(hwnd, null, FALSE);
                break;
            case WM_DPICHANGED_:
                scale = HIWORD(wp) / 96.0f;
                setDuiWin32MeasureScale(scale);
                InvalidateRect(hwnd, null, FALSE);
                return 0;
            case WM_MOUSEMOVE:
                app.pointer(mouseMove(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale, buttonHeld));
                InvalidateRect(hwnd, null, FALSE);
                return 0;
            case WM_LBUTTONDOWN:
                buttonHeld = true;
                app.pointer(mouseDown(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale));
                InvalidateRect(hwnd, null, FALSE);
                return 0;
            case WM_LBUTTONUP:
                buttonHeld = false;
                app.pointer(mouseUp(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale));
                InvalidateRect(hwnd, null, FALSE);
                return 0;
            case WM_KEYDOWN:
                if (wp == VK_ESCAPE)
                {
                    if (index == 0)
                        broadcastToAll(msgCloseAll, 0, 0);
                    else
                        DestroyWindow(hwnd);
                    return 0;
                }
                break;
            case WM_DESTROY:
                if (index == 0 && !benchMode)
                    broadcastToAll(msgCloseAll, 0, 0);
                if (dwmProbe !is null)
                    dwmProbe.stop();
                if (pacer !is null)
                    pacer.stop();
                if (queue !is null)
                    queue.detach();
                PostQuitMessage(0);
                return 0;
            default:
                break;
            }
            return DefWindowProcW(hwnd, msg, wp, lp);
        }
    }

    private extern (Windows) LRESULT demoWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        try
        {
            if (gDemoHost !is null)
            {
                if (gDemoHost.hwnd is null)
                    gDemoHost.hwnd = hwnd;
                return gDemoHost.handle(msg, wp, lp);
            }
        }
        catch (Exception) {}
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    int main(string[] args)
    {
        SetProcessDPIAware();
        int index = 0;
        int total = 6;
        bool benchMode = false;
        uint delayMs = defaultThemeQueueInterWindowDelayMs;
        int wavesPerConfig = 2;
        string ns = "Dui.StaggerDemo.v1";
        string outDir = "";

        foreach (arg; args[1 .. $])
        {
            if (arg == "--bench")
                benchMode = true;
            else if (arg.startsWith("--index="))
                index = to!int(arg[8 .. $]);
            else if (arg.startsWith("--total=") || arg.startsWith("--windows="))
                total = max(1, min(12, to!int(arg.split("=")[1])));
            else if (arg.startsWith("--delay="))
                delayMs = to!uint(arg[8 .. $]);
            else if (arg.startsWith("--waves-per-config="))
                wavesPerConfig = max(1, to!int(arg.split("=")[1]));
            else if (arg.startsWith("--namespace="))
                ns = arg[12 .. $];
            else if (arg.startsWith("--out="))
                outDir = arg[6 .. $];
        }

        if (benchMode && ns == "Dui.StaggerDemo.v1")
            ns = "Dui.StaggerBench.v1";
        if (benchMode && !outDir.length)
        {
            import std.process : environment;
            const la = environment.get("LOCALAPPDATA", ".");
            outDir = buildPath(la, "AgentWorkspace", "temp", "scratch", "2026-12-28", "theme-stagger-bench");
        }

        auto host = new DemoHost(index, total, benchMode, ns, outDir, wavesPerConfig);
        host.delayMs = delayMs;
        host.selectedDelay = delayMs;
        if (!host.createWindow())
        {
            writeln("Failed to create window");
            return 1;
        }
        return host.runLoop();
    }
}
else
{
    int main()
    {
        writeln("dui-theme-stagger-demo is Windows-only.");
        return 0;
    }
}
