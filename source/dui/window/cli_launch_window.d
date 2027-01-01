/// Small DUI window for a CLI that was started from a file manager.
/// Shows a plain explanation and the command output. Names a designated GUI
/// by window title and never launches it.
module dui.window.cli_launch_window;

import dui.cli_launch;

/// Run `body`. When this process was started from a file manager, capture
/// stdout and stderr, then show the notice until the person closes it.
/// Returns the body's exit code. Shell and script launches call `body` unchanged.
int runCliWithLaunchWindow(CliLaunchSpec spec, int delegate() body) @trusted
{
    if (!launchedFromFileManager())
        return body();
    auto captured = captureCliOutput(body);
    showCliLaunchWindow(spec, captured.text, captured.exitCode, false);
    return captured.exitCode;
}

/// Like `runCliWithLaunchWindow`, but `body` keeps running after the notice opens.
/// Closing the notice does not stop the service. The process stays up until `body` returns.
int runServiceWithLaunchWindow(CliLaunchSpec spec, int delegate() body) @trusted
{
    if (!launchedFromFileManager())
        return body();
    return runServiceNotice(spec, body);
}

struct CapturedCliOutput
{
    string text;
    int exitCode;
}

/// Redirect stdout and stderr for one call, then restore them.
CapturedCliOutput captureCliOutput(int delegate() body) @trusted
{
    import std.file : exists, readText, remove, tempDir;
    import std.path : buildPath;
    import std.stdio : stderr, stdout;
    import std.uuid : randomUUID;

    stdout.flush();
    stderr.flush();
    auto id = randomUUID().toString();
    auto outPath = buildPath(tempDir(), "dui-cli-launch-" ~ id ~ ".out.txt");
    auto errPath = buildPath(tempDir(), "dui-cli-launch-" ~ id ~ ".err.txt");
    auto savedOut = stdout;
    auto savedErr = stderr;
    int code = 1;
    try
    {
        stdout = FileOpen(outPath);
        stderr = FileOpen(errPath);
        code = body();
        stdout.flush();
        stderr.flush();
    }
    catch (Exception e)
    {
        try
        {
            stderr.writeln(e.msg);
            stderr.flush();
        }
        catch (Exception)
        {
        }
        code = 1;
    }
    stdout = savedOut;
    stderr = savedErr;
    string text;
    if (exists(outPath))
        text ~= readText(outPath);
    if (exists(errPath))
    {
        auto err = readText(errPath);
        if (err.length)
        {
            if (text.length && text[$ - 1] != '\n')
                text ~= "\n";
            text ~= err;
        }
    }
    try { if (exists(outPath)) remove(outPath); } catch (Exception) {}
    try { if (exists(errPath)) remove(errPath); } catch (Exception) {}
    CapturedCliOutput got;
    got.text = text;
    got.exitCode = code;
    return got;
}

private import std.stdio : File;

private File FileOpen(string path)
{
    return File(path, "wb");
}

private int runServiceNotice(CliLaunchSpec spec, int delegate() body) @trusted
{
    import core.thread : Thread;
    import std.file : exists, remove, tempDir;
    import std.path : buildPath;
    import std.stdio : stderr, stdout;
    import std.uuid : randomUUID;

    stdout.flush();
    stderr.flush();
    auto id = randomUUID().toString();
    auto outPath = buildPath(tempDir(), "dui-cli-launch-" ~ id ~ ".out.txt");
    auto errPath = buildPath(tempDir(), "dui-cli-launch-" ~ id ~ ".err.txt");
    auto savedOut = stdout;
    auto savedErr = stderr;
    auto state = new ServiceRunState();
    try
    {
        stdout = FileOpen(outPath);
        stderr = FileOpen(errPath);
    }
    catch (Exception)
    {
        return body();
    }
    auto worker = new Thread({
        try
        {
            state.code = body();
            stdout.flush();
            stderr.flush();
        }
        catch (Exception e)
        {
            try
            {
                stderr.writeln(e.msg);
                stderr.flush();
            }
            catch (Exception)
            {
            }
            state.code = 1;
        }
        state.finished = true;
    });
    worker.start();
    showCliLaunchWindowLive(spec, outPath, errPath, () => state.finished, () => state.code);
    worker.join();
    stdout = savedOut;
    stderr = savedErr;
    try { if (exists(outPath)) remove(outPath); } catch (Exception) {}
    try { if (exists(errPath)) remove(errPath); } catch (Exception) {}
    return state.code;
}

private final class ServiceRunState
{
    int code = 1;
    bool finished;
}

private string readLaunchOutput(string outPath, string errPath) @trusted
{
    import std.file : exists, readText;
    string text;
    try
    {
        if (exists(outPath))
            text ~= readText(outPath);
        if (exists(errPath))
        {
            auto err = readText(errPath);
            if (err.length)
            {
                if (text.length && text[$ - 1] != '\n')
                    text ~= "\n";
                text ~= err;
            }
        }
    }
    catch (Exception)
    {
    }
    return text;
}

version (Windows)
{
    import core.sys.windows.windows;
    import dew;
    import dui.app : DuiApp;
    import dui.controls.button : StyledButton;
    import dui.display.text : Label;
    import dui.theme : ButtonVariant, LabelStyle, systemPrefersDark, ThemeMode;
    import dui.window.frame_chrome : syncNativeWindowFrame;
    import dui.window.win32_host_backend : DuiWin32DibBackend, initDuiWin32Measure, setDuiWin32MeasureScale;
    import dui.window.win32_startup : prepareDuiWin32Host;
    import std.algorithm : max;
    import std.string : splitLines;
    import std.utf : toUTF16z;

    pragma(lib, "user32");
    pragma(lib, "gdi32");

    private extern (Windows) nothrow @nogc UINT GetDpiForWindow(HWND);
    private extern (Windows) nothrow @nogc BOOL SetProcessDpiAwarenessContext(void*);
    private extern (Windows) nothrow @nogc DWORD GetConsoleProcessList(DWORD* list, DWORD count);

    private __gshared CliLaunchHost gHost;

    private final class CliLaunchHost
    {
        HWND hwnd;
        DuiApp app;
        DuiWin32DibBackend gdi;
        CliLaunchSpec spec;
        string output;
        int exitCode;
        bool stillRunning;
        bool live;
        string outPath;
        string errPath;
        bool delegate() finished;
        int delegate() exitCodeNow;
        bool dark;
        bool themeManual;
        float scale = 1f;
        bool closed;

        void build() @trusted
        {
            app.theme.reset(dark ? ThemeMode.dark : ThemeMode.light);
            prepareDuiWin32Host(app);
            app.init((ref UiBuilder ui) {
                auto explanation = cliLaunchExplanation(spec, exitCode, stillRunning);
                Widget[] lines;
                foreach (line; output.splitLines())
                    lines ~= Label(line.length ? line : " ", LabelStyle.secondary).wrap(true).width(Length.percent(100));
                if (!lines.length)
                    lines ~= Label("(no output)", LabelStyle.secondary).wrap(true).width(Length.percent(100));
                auto outputBlock = ScrollView(VStack(lines).spacing(2).alignItems(AlignItems.Stretch))
                    .width(Length.percent(100))
                    .height(220)
                    .clipContent(true);
                return VStack(
                    Label(spec.toolName.length ? spec.toolName : "Command", LabelStyle.title3).wrap(true).width(Length.percent(100)),
                    Label(explanation, LabelStyle.body).wrap(true).width(Length.percent(100)),
                    outputBlock,
                    HStack(
                        StyledButton(dark ? "Light" : "Dark", ButtonVariant.secondary, () @safe { toggleTheme(); }),
                        StyledButton("Close", ButtonVariant.accent, () @safe { requestClose(); })
                    ).spacing(8).alignItems(AlignItems.Center)
                ).spacing(10).padding(16).alignItems(AlignItems.Stretch);
            }, gdi);
        }

        void toggleTheme() @trusted
        {
            themeManual = true;
            dark = !dark;
            app.theme.setMode(dark ? ThemeMode.dark : ThemeMode.light, 0f);
            app.requestRebuild();
            if (hwnd !is null)
            {
                syncNativeWindowFrame(cast(void*) hwnd, app.theme);
                InvalidateRect(hwnd, null, TRUE);
            }
        }

        void requestClose() @trusted nothrow
        {
            closed = true;
            if (hwnd !is null)
                PostMessageW(hwnd, WM_CLOSE, 0, 0);
        }
    }

    private extern (Windows) LRESULT cliLaunchWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        try
            return cliLaunchWndProcImpl(hwnd, msg, wp, lp);
        catch (Exception)
            return DefWindowProcW(hwnd, msg, wp, lp);
    }

    private LRESULT cliLaunchWndProcImpl(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) @trusted
    {
        auto host = gHost;
        if (host is null)
            return DefWindowProcW(hwnd, msg, wp, lp);
        switch (msg)
        {
        case WM_ERASEBKGND:
            return 1;
        case WM_PAINT:
            {
                PAINTSTRUCT ps;
                auto dc = BeginPaint(hwnd, &ps);
                scope (exit) EndPaint(hwnd, &ps);
                if (host.gdi !is null)
                {
                    host.gdi.clearColor = host.app.theme.current.colors.windowBackground;
                    host.gdi.target = dc;
                    host.app.frame(0);
                    host.gdi.target = null;
                }
            }
            return 0;
        case WM_SIZE:
            if (wp != SIZE_MINIMIZED && host.gdi !is null)
            {
                RECT rc;
                GetClientRect(hwnd, &rc);
                host.app.dew.resize(max(1, rc.right - rc.left), max(1, rc.bottom - rc.top));
                host.app.requestRebuild();
                InvalidateRect(hwnd, null, TRUE);
            }
            return 0;
        case WM_LBUTTONDOWN:
            SetCapture(hwnd);
            host.app.pointer(mouseDown(cast(short) LOWORD(lp) / host.scale, cast(short) HIWORD(lp) / host.scale));
            InvalidateRect(hwnd, null, FALSE);
            return 0;
        case WM_LBUTTONUP:
            ReleaseCapture();
            host.app.pointer(mouseUp(cast(short) LOWORD(lp) / host.scale, cast(short) HIWORD(lp) / host.scale));
            InvalidateRect(hwnd, null, FALSE);
            return 0;
        case WM_MOUSEMOVE:
            host.app.pointer(mouseMove(cast(short) LOWORD(lp) / host.scale, cast(short) HIWORD(lp) / host.scale));
            return 0;
        case WM_MOUSEWHEEL:
            {
                POINT pt = POINT(cast(short) LOWORD(lp), cast(short) HIWORD(lp));
                ScreenToClient(hwnd, &pt);
                const delta = cast(short) HIWORD(wp);
                if (host.app.wheel(wheelEvent(pt.x / host.scale, pt.y / host.scale, 0, delta / 120.0f)))
                    InvalidateRect(hwnd, null, FALSE);
            }
            return 0;
        case WM_TIMER:
            if (host.live)
            {
                auto next = readLaunchOutput(host.outPath, host.errPath);
                bool running = host.finished is null || !host.finished();
                int code = host.exitCodeNow is null ? host.exitCode : host.exitCodeNow();
                if (next != host.output || running != host.stillRunning || code != host.exitCode)
                {
                    host.output = next;
                    host.stillRunning = running;
                    host.exitCode = code;
                    host.app.requestRebuild();
                    InvalidateRect(hwnd, null, TRUE);
                }
            }
            return 0;
        case WM_SETTINGCHANGE:
            if (!host.themeManual)
            {
                host.dark = systemPrefersDark();
                host.app.theme.setMode(host.dark ? ThemeMode.dark : ThemeMode.light, 0f);
                host.app.requestRebuild();
                syncNativeWindowFrame(cast(void*) hwnd, host.app.theme);
                InvalidateRect(hwnd, null, TRUE);
            }
            return 0;
        case WM_CLOSE:
            host.closed = true;
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            host.hwnd = null;
            PostQuitMessage(0);
            return 0;
        default:
            return DefWindowProcW(hwnd, msg, wp, lp);
        }
    }

    /// Show the notice and block until it closes. Hides the console this launch owns.
    bool showCliLaunchWindow(CliLaunchSpec spec, string output, int exitCode, bool stillRunning = false) @trusted
    {
        return showCliLaunchWindowHost(spec, output, exitCode, stillRunning, false, "", "", null, null);
    }

    bool showCliLaunchWindowLive(CliLaunchSpec spec, string outPath, string errPath,
        bool delegate() finished, int delegate() exitCodeNow) @trusted
    {
        return showCliLaunchWindowHost(spec, readLaunchOutput(outPath, errPath), 0, true, true,
            outPath, errPath, finished, exitCodeNow);
    }

    private bool showCliLaunchWindowHost(CliLaunchSpec spec, string output, int exitCode, bool stillRunning,
        bool live, string outPath, string errPath, bool delegate() finished, int delegate() exitCodeNow) @trusted
    {
        hideOwnedConsole();
        SetProcessDpiAwarenessContext(cast(void*) -4);
        initDuiWin32Measure();

        auto host = new CliLaunchHost();
        host.spec = spec;
        host.output = output;
        host.exitCode = exitCode;
        host.stillRunning = stillRunning;
        host.live = live;
        host.outPath = outPath;
        host.errPath = errPath;
        host.finished = finished;
        host.exitCodeNow = exitCodeNow;
        host.dark = systemPrefersDark();
        host.gdi = new DuiWin32DibBackend();
        host.build();
        gHost = host;

        auto hInst = GetModuleHandleW(null);
        WNDCLASSW wc;
        wc.lpfnWndProc = &cliLaunchWndProc;
        wc.hInstance = hInst;
        wc.hbrBackground = cast(HBRUSH) (COLOR_WINDOW + 1);
        wc.lpszClassName = "DuiCliLaunchNotice"w.ptr;
        wc.hCursor = LoadCursorW(null, IDC_ARROW);
        RegisterClassW(&wc);

        auto title = (spec.toolName.length ? spec.toolName : "Command") ~ " — started from a file manager";
        host.hwnd = CreateWindowExW(0, wc.lpszClassName, title.toUTF16z,
            WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_THICKFRAME,
            CW_USEDEFAULT, CW_USEDEFAULT, 640, 520, null, null, hInst, null);
        if (host.hwnd is null)
        {
            gHost = null;
            return false;
        }
        auto dpi = GetDpiForWindow(host.hwnd);
        host.scale = dpi > 0 ? dpi / 96f : 1f;
        setDuiWin32MeasureScale(host.scale);
        syncNativeWindowFrame(cast(void*) host.hwnd, host.app.theme);
        ShowWindow(host.hwnd, SW_SHOW);
        UpdateWindow(host.hwnd);
        if (live)
            SetTimer(host.hwnd, 1, 400, null);

        MSG msg;
        while (GetMessageW(&msg, null, 0, 0) > 0)
        {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        gHost = null;
        return true;
    }

    void hideOwnedConsole() @trusted nothrow
    {
        auto console = GetConsoleWindow();
        if (console is null)
            return;
        DWORD[4] ids;
        if (GetConsoleProcessList(ids.ptr, 4) == 1)
            ShowWindow(console, SW_HIDE);
    }
}
else
{
    /// POSIX hosts print the same notice on stderr when no window toolkit is wired.
    bool showCliLaunchWindow(CliLaunchSpec spec, string output, int exitCode, bool stillRunning = false) @trusted
    {
        import std.stdio : stderr;
        stderr.writeln(cliLaunchExplanation(spec, exitCode, stillRunning));
        if (output.length)
            stderr.write(output);
        return false;
    }

    bool showCliLaunchWindowLive(CliLaunchSpec spec, string outPath, string errPath,
        bool delegate() finished, int delegate() exitCodeNow) @trusted
    {
        import core.thread : Thread;
        import core.time : msecs;
        while (finished !is null && !finished())
            Thread.sleep(200.msecs);
        auto code = exitCodeNow is null ? 0 : exitCodeNow();
        return showCliLaunchWindow(spec, readLaunchOutput(outPath, errPath), code, false);
    }

    void hideOwnedConsole() @safe nothrow
    {
    }
}
