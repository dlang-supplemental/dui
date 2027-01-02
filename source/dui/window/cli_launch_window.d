/// Small DUI window for a CLI that was started from a file manager.
/// Shows a plain explanation and the command output. Names a designated GUI
/// by window title and never launches it. The notice runs in its own process
/// so it stays open after the command exits.
module dui.window.cli_launch_window;

import dui.cli_launch;
import std.json : JSONType, JSONValue;

enum cliLaunchNoticeFlag = "--dui-cli-notice";

/// Run `body`. When this process was started from a file manager, capture
/// stdout and stderr, hand the frozen output to a separate notice process,
/// and return. The notice stays open until the person closes it.
/// Shell and script launches call `body` unchanged.
/// A relaunch with `--dui-cli-notice` shows that notice and does not run `body`.
int runCliWithLaunchWindow(CliLaunchSpec spec, int delegate() body) @trusted
{
    int hostCode;
    if (consumeCliLaunchNoticeHost(hostCode))
        return hostCode;
    if (!launchedFromFileManager())
        return body();
    hideOwnedConsole();
    auto captured = captureCliOutput(body);
    if (!spawnCliLaunchNotice(spec, captured.text, captured.exitCode, false, 0, "", "", ""))
        showCliLaunchWindow(spec, captured.text, captured.exitCode, false);
    return captured.exitCode;
}

/// Like `runCliWithLaunchWindow`, but `body` keeps running after the notice opens.
/// The notice is a separate process. Closing it does not stop the service.
/// When the service exits, the notice stays open with the output frozen.
int runServiceWithLaunchWindow(CliLaunchSpec spec, int delegate() body) @trusted
{
    int hostCode;
    if (consumeCliLaunchNoticeHost(hostCode))
        return hostCode;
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

/// Payload the detached notice process reads. Public for tests.
struct CliLaunchNoticePayload
{
    CliLaunchSpec spec;
    string output;
    int exitCode;
    bool stillRunning;
    bool live;
    uint pid;
    string outPath;
    string errPath;
    string statusPath;
}

string encodeCliLaunchNoticePayload(const CliLaunchNoticePayload p) @trusted
{
    import std.json : JSONValue;
    JSONValue[string] obj;
    obj["tool"] = p.spec.toolName;
    obj["gui"] = p.spec.designatedGuiTitle;
    obj["command"] = p.spec.commandLine;
    obj["output"] = p.output;
    obj["exit"] = p.exitCode;
    obj["running"] = p.stillRunning;
    obj["live"] = p.live;
    obj["pid"] = p.pid;
    obj["out"] = p.outPath;
    obj["err"] = p.errPath;
    obj["status"] = p.statusPath;
    return JSONValue(obj).toString();
}

CliLaunchNoticePayload decodeCliLaunchNoticePayload(string text) @trusted
{
    import std.json : parseJSON;
    auto v = parseJSON(text);
    CliLaunchNoticePayload p;
    p.spec.toolName = jsonString(v, "tool");
    p.spec.designatedGuiTitle = jsonString(v, "gui");
    p.spec.commandLine = jsonString(v, "command");
    p.output = jsonString(v, "output");
    p.exitCode = jsonInt(v, "exit");
    p.stillRunning = jsonBool(v, "running");
    p.live = jsonBool(v, "live");
    p.pid = cast(uint) jsonInt(v, "pid");
    p.outPath = jsonString(v, "out");
    p.errPath = jsonString(v, "err");
    p.statusPath = jsonString(v, "status");
    return p;
}

private string jsonString(const ref JSONValue v, string key) @trusted
{
    if (v.type != JSONType.object)
        return "";
    auto obj = v.object;
    if (key !in obj || obj[key].type != JSONType.string)
        return "";
    return obj[key].str;
}

private int jsonInt(const ref JSONValue v, string key) @trusted
{
    if (v.type != JSONType.object)
        return 0;
    auto obj = v.object;
    if (key !in obj)
        return 0;
    if (obj[key].type == JSONType.integer)
        return cast(int) obj[key].integer;
    return 0;
}

private bool jsonBool(const ref JSONValue v, string key) @trusted
{
    if (v.type != JSONType.object)
        return false;
    auto obj = v.object;
    if (key !in obj)
        return false;
    return obj[key].type == JSONType.true_;
}

unittest
{
    CliLaunchNoticePayload p;
    p.spec.toolName = "App Updater";
    p.spec.designatedGuiTitle = "App Updater";
    p.output = "status: ready\n";
    p.exitCode = 0;
    p.live = true;
    p.pid = 42;
    auto round = decodeCliLaunchNoticePayload(encodeCliLaunchNoticePayload(p));
    assert(round.spec.toolName == "App Updater");
    assert(round.output == "status: ready\n");
    assert(round.live);
    assert(round.pid == 42);
}

private int runServiceNotice(CliLaunchSpec spec, int delegate() body) @trusted
{
    import core.thread : Thread;
    import std.file : exists, tempDir, write;
    import std.path : buildPath;
    import std.stdio : stderr, stdout;
    import std.uuid : randomUUID;

    stdout.flush();
    stderr.flush();
    auto id = randomUUID().toString();
    auto outPath = buildPath(tempDir(), "dui-cli-launch-" ~ id ~ ".out.txt");
    auto errPath = buildPath(tempDir(), "dui-cli-launch-" ~ id ~ ".err.txt");
    auto statusPath = buildPath(tempDir(), "dui-cli-launch-" ~ id ~ ".status.json");
    auto savedOut = stdout;
    auto savedErr = stderr;
    hideOwnedConsole();
    try
    {
        stdout = FileOpen(outPath);
        stderr = FileOpen(errPath);
    }
    catch (Exception)
    {
        return body();
    }
    auto pid = currentPid();
    bool detached = spawnCliLaunchNotice(spec, "", 0, true, pid, outPath, errPath, statusPath);
    auto state = new ServiceRunState();
    if (!detached)
    {
        auto worker = new Thread({
            runServiceBody(state, body);
        });
        worker.start();
        showCliLaunchWindowLive(spec, outPath, errPath, () => state.finished, () => state.code);
        worker.join();
        stdout = savedOut;
        stderr = savedErr;
        removeQuiet(outPath);
        removeQuiet(errPath);
        return state.code;
    }
    runServiceBody(state, body);
    stdout.flush();
    stderr.flush();
    stdout = savedOut;
    stderr = savedErr;
    try
        write(statusPath, "{\"done\":true,\"exit\":" ~ intToString(state.code) ~ "}");
    catch (Exception)
    {
    }
    return state.code;
}

private void runServiceBody(ServiceRunState state, int delegate() body) @trusted
{
    import std.stdio : stderr, stdout;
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
}

private string intToString(int n) @safe
{
    import std.conv : to;
    return n.to!string;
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

private void removeQuiet(string path) @trusted
{
    import std.file : exists, remove;
    try { if (path.length && exists(path)) remove(path); } catch (Exception) {}
}

private uint currentPid() @trusted nothrow
{
    version (Windows)
    {
        import core.sys.windows.windows : GetCurrentProcessId;
        return GetCurrentProcessId();
    }
    else
    {
        import core.sys.posix.unistd : getpid;
        return cast(uint) getpid();
    }
}

private bool consumeCliLaunchNoticeHost(out int code) @trusted
{
    import core.runtime : Runtime;
    auto args = Runtime.args;
    string payloadPath;
    foreach (i, arg; args)
    {
        if (arg == cliLaunchNoticeFlag && i + 1 < args.length)
        {
            payloadPath = args[i + 1];
            break;
        }
    }
    if (!payloadPath.length)
        return false;
    code = showCliLaunchNoticeFromFile(payloadPath);
    return true;
}

private int showCliLaunchNoticeFromFile(string payloadPath) @trusted
{
    import std.file : exists, readText;
    if (!exists(payloadPath))
        return 1;
    CliLaunchNoticePayload payload;
    try
        payload = decodeCliLaunchNoticePayload(readText(payloadPath));
    catch (Exception)
        return 1;
    removeQuiet(payloadPath);
    if (payload.live)
    {
        showCliLaunchWindowLiveDetached(payload);
        removeQuiet(payload.outPath);
        removeQuiet(payload.errPath);
        removeQuiet(payload.statusPath);
        return 0;
    }
    showCliLaunchWindow(payload.spec, payload.output, payload.exitCode, payload.stillRunning);
    return payload.exitCode;
}

private bool spawnCliLaunchNotice(CliLaunchSpec spec, string output, int exitCode, bool live,
    uint pid, string outPath, string errPath, string statusPath) @trusted
{
    import std.file : tempDir, thisExePath, write;
    import std.path : buildPath;
    import std.process : Config, spawnProcess;
    import std.uuid : randomUUID;

    CliLaunchNoticePayload payload;
    payload.spec = spec;
    payload.output = output;
    payload.exitCode = exitCode;
    payload.stillRunning = live;
    payload.live = live;
    payload.pid = pid;
    payload.outPath = outPath;
    payload.errPath = errPath;
    payload.statusPath = statusPath;
    auto payloadPath = buildPath(tempDir(), "dui-cli-launch-" ~ randomUUID().toString() ~ ".notice.json");
    try
    {
        write(payloadPath, encodeCliLaunchNoticePayload(payload));
        // Do not inherit the caller's pipes. A redirected reader would otherwise
        // wait until the notice window closes.
        version (Windows)
            auto sink = File("NUL", "wb");
        else
            auto sink = File("/dev/null", "wb");
        version (Windows)
            auto source = File("NUL", "rb");
        else
            auto source = File("/dev/null", "rb");
        version (Windows)
        {
            // CreateProcess inherits every inheritable handle. A redirected
            // stdout pipe would otherwise stay open until the notice closes.
            auto saved = detachParentStdHandles();
            scope (exit) restoreParentStdHandles(saved);
            spawnProcess([thisExePath(), cliLaunchNoticeFlag, payloadPath], source, sink, sink, null,
                Config.detached | Config.suppressConsole);
        }
        else
        {
            spawnProcess([thisExePath(), cliLaunchNoticeFlag, payloadPath], source, sink, sink, null,
                Config.detached | Config.suppressConsole);
        }
        return true;
    }
    catch (Exception)
    {
        removeQuiet(payloadPath);
        return false;
    }
}

version (Windows)
{
    private struct StdHandleInherit
    {
        import core.sys.windows.windows : HANDLE;
        HANDLE[3] handles;
        uint[3] flags;
    }

    private StdHandleInherit detachParentStdHandles() @trusted nothrow
    {
        import core.sys.windows.windows;
        StdHandleInherit saved;
        saved.handles[0] = GetStdHandle(STD_INPUT_HANDLE);
        saved.handles[1] = GetStdHandle(STD_OUTPUT_HANDLE);
        saved.handles[2] = GetStdHandle(STD_ERROR_HANDLE);
        foreach (i, h; saved.handles)
        {
            DWORD flags = 0;
            if (h !is null && h != INVALID_HANDLE_VALUE && GetHandleInformation(h, &flags))
            {
                saved.flags[i] = flags;
                if (flags & HANDLE_FLAG_INHERIT)
                    SetHandleInformation(h, HANDLE_FLAG_INHERIT, 0);
            }
        }
        return saved;
    }

    private void restoreParentStdHandles(StdHandleInherit saved) @trusted nothrow
    {
        import core.sys.windows.windows;
        foreach (i, h; saved.handles)
        {
            if (h !is null && h != INVALID_HANDLE_VALUE && (saved.flags[i] & HANDLE_FLAG_INHERIT))
                SetHandleInformation(h, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
        }
    }
}

private bool readStatusFile(string statusPath, out int exitCode) @trusted
{
    import std.file : exists, readText;
    import std.json : parseJSON;
    if (!statusPath.length || !exists(statusPath))
        return false;
    try
    {
        auto v = parseJSON(readText(statusPath));
        if (v.type != JSONType.object)
            return false;
        auto obj = v.object;
        if ("exit" in obj && obj["exit"].type == JSONType.integer)
            exitCode = cast(int) obj["exit"].integer;
        return ("done" in obj) !is null;
    }
    catch (Exception)
        return false;
}

version (Windows)
{
    import core.sys.windows.windows;
    import dew;
    import dui.app : DuiApp;
    import dui.controls.button : StyledButton;
    import dui.display.text : Label;
    import dui.theme : ButtonVariant, LabelStyle, systemPrefersDark, ThemeMode;
    import dui.theme_paint : SurfaceRole, hintSurface;
    import dui.window.frame_chrome : syncNativeWindowFrame;
    import dui.window.win32_host_backend : DuiWin32DibBackend, initDuiWin32Measure, setDuiWin32MeasureScale;
    import dui.window.win32_live : applyDuiWin32ClientResize, WM_EXITSIZEMOVE_LIVE;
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
        string statusPath;
        uint pid;
        bool delegate() finished;
        int delegate() exitCodeNow;
        bool dark;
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
                auto outputBlock = hintSurface(
                    ScrollView(VStack(lines).spacing(2).alignItems(AlignItems.Stretch))
                        .width(Length.percent(100))
                        .flexGrow(1)
                        .minHeight(0)
                        .clipContent(true)
                        .padding(8),
                    SurfaceRole.card, true);
                auto content = VStack(
                    Label(spec.toolName.length ? spec.toolName : "Command", LabelStyle.title3).wrap(true).width(Length.percent(100)),
                    Label(explanation, LabelStyle.body).wrap(true).width(Length.percent(100)),
                    outputBlock
                ).spacing(10).padding(16).alignItems(AlignItems.Stretch)
                    .width(Length.percent(100)).flexGrow(1).minHeight(0);
                auto bar = hintSurface(
                    HStack(
                        Spacer(),
                        StyledButton("Close", ButtonVariant.secondary, () @safe { requestClose(); })
                    ).spacing(8).paddingXY(12, 8).width(Length.percent(100)).alignItems(AlignItems.Center),
                    SurfaceRole.toolbar, true);
                return VStack(content, bar)
                    .spacing(0)
                    .alignItems(AlignItems.Stretch)
                    .width(Length.percent(100))
                    .height(Length.percent(100));
            }, gdi);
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
                applyDuiWin32ClientResize(host.app, max(1, rc.right - rc.left), max(1, rc.bottom - rc.top), host.scale);
                InvalidateRect(hwnd, null, FALSE);
            }
            return 0;
        case WM_EXITSIZEMOVE_LIVE:
            if (host.gdi !is null)
                host.gdi.trim();
            InvalidateRect(hwnd, null, FALSE);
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
            InvalidateRect(hwnd, null, FALSE);
            return 0;
        case WM_MOUSEWHEEL:
            {
                POINT pt = POINT(cast(short) LOWORD(lp), cast(short) HIWORD(lp));
                ScreenToClient(hwnd, &pt);
                const delta = cast(short) HIWORD(wp);
                if (host.app.wheel(wheelEvent(pt.x / host.scale, pt.y / host.scale, 0, delta / 120.0f)))
                {
                    SetTimer(hwnd, 2, 16, null);
                    InvalidateRect(hwnd, null, FALSE);
                }
            }
            return 0;
        case WM_TIMER:
            if (wp == 2)
            {
                if (host.app.tickAnimations())
                    InvalidateRect(hwnd, null, FALSE);
                else
                    KillTimer(hwnd, 2);
                return 0;
            }
            if (host.live)
                refreshLiveHost(host, hwnd);
            return 0;
        case WM_SETTINGCHANGE:
            host.dark = systemPrefersDark();
            host.app.theme.setMode(host.dark ? ThemeMode.dark : ThemeMode.light, 0f);
            host.app.requestRebuild();
            syncNativeWindowFrame(cast(void*) hwnd, host.app.theme);
            InvalidateRect(hwnd, null, TRUE);
            return 0;
        case WM_CLOSE:
            host.closed = true;
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            if (host.hwnd !is null)
            {
                KillTimer(hwnd, 1);
                KillTimer(hwnd, 2);
            }
            host.hwnd = null;
            PostQuitMessage(0);
            return 0;
        default:
            return DefWindowProcW(hwnd, msg, wp, lp);
        }
    }

    private void refreshLiveHost(CliLaunchHost host, HWND hwnd) @trusted
    {
        auto next = readLaunchOutput(host.outPath, host.errPath);
        bool running;
        int code = host.exitCode;
        if (host.pid != 0)
        {
            running = processAlive(host.pid);
            if (!running)
            {
                int statusCode;
                if (readStatusFile(host.statusPath, statusCode))
                    code = statusCode;
            }
        }
        else
        {
            running = host.finished is null || !host.finished();
            if (host.exitCodeNow !is null)
                code = host.exitCodeNow();
        }
        if (next != host.output || running != host.stillRunning || code != host.exitCode)
        {
            host.output = next;
            host.stillRunning = running;
            host.exitCode = code;
            host.app.requestRebuild();
            InvalidateRect(hwnd, null, TRUE);
        }
    }

    private bool processAlive(uint pid) @trusted nothrow
    {
        if (pid == 0)
            return false;
        HANDLE proc = OpenProcess(0x1000, FALSE, pid);
        if (proc is null)
            return false;
        scope (exit) CloseHandle(proc);
        DWORD code = 0;
        if (!GetExitCodeProcess(proc, &code))
            return false;
        return code == 259; // STILL_ACTIVE
    }

    /// Show the notice and block until it closes. Hides the console this launch owns.
    bool showCliLaunchWindow(CliLaunchSpec spec, string output, int exitCode, bool stillRunning = false) @trusted
    {
        return showCliLaunchWindowHost(spec, output, exitCode, stillRunning, false, "", "", "", 0, null, null);
    }

    bool showCliLaunchWindowLive(CliLaunchSpec spec, string outPath, string errPath,
        bool delegate() finished, int delegate() exitCodeNow) @trusted
    {
        return showCliLaunchWindowHost(spec, readLaunchOutput(outPath, errPath), 0, true, true,
            outPath, errPath, "", 0, finished, exitCodeNow);
    }

    private bool showCliLaunchWindowLiveDetached(CliLaunchNoticePayload payload) @trusted
    {
        bool running = processAlive(payload.pid);
        int code = payload.exitCode;
        if (!running)
        {
            int statusCode;
            if (readStatusFile(payload.statusPath, statusCode))
                code = statusCode;
        }
        return showCliLaunchWindowHost(payload.spec, readLaunchOutput(payload.outPath, payload.errPath),
            code, running, true, payload.outPath, payload.errPath, payload.statusPath, payload.pid, null, null);
    }

    private bool showCliLaunchWindowHost(CliLaunchSpec spec, string output, int exitCode, bool stillRunning,
        bool live, string outPath, string errPath, string statusPath, uint pid,
        bool delegate() finished, int delegate() exitCodeNow) @trusted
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
        host.statusPath = statusPath;
        host.pid = pid;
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

    private bool showCliLaunchWindowLiveDetached(CliLaunchNoticePayload payload) @trusted
    {
        return showCliLaunchWindow(payload.spec, readLaunchOutput(payload.outPath, payload.errPath),
            payload.exitCode, false);
    }

    void hideOwnedConsole() @safe nothrow
    {
    }
}
