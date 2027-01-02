/// Native Win32 ClearType DIB/GDI host for DUI Demo (zero external DLL dependencies).
/// Supports resource icon `1` + `.ico` fallback, DWM dark frame sync, `Win32FramePacer`,
/// COM Common Item Dialogs (`dui.window.file_dialog`), `WM_APP_POST` thread marshaling for live RPC edits,
/// mouse Back/Forward nav, `Ctrl++`/`-`/`0`/wheel zoom, `Ctrl+S`/`Z`/`Y`/`F12`, and PNG dumps.
module dui_demo.win32_host;

version (Windows):

import core.sys.windows.windows;
import dew;
import dui;
import dui.window.backdrop : BackdropMaterial, BackdropSettings, detectHostBackdropCapabilities,
    isTranslucentBackdrop, resolveBackdropTokens, resolveEffectiveBackdrop;
import dui.window.color_profile : DisplayColorProfile, monitorHandleForWindow, probeWindowDisplayColorProfile;
import dui.window.backdrop_preview : openBackdropExampleWindow;
import dui.window.busy_overlay : beginBusyOverlay, endBusyOverlay;
import dui.window.file_dialog : FileDialogFilter, openFileDialog, saveFileDialog;
import dui.window.font_defaults : resolveDuiDefaultFontFamily;
import dui.window.frame_chrome : applyWindowBackdrop, syncNativeWindowFrame;
import dui.window.frame_pacer : Win32FramePacer, WM_APP_FRAME_TICK;
import dui.window.theme_queue : ThemeTransitionCoordinator;
import dui.window.win32_cursor : applyDuiWin32HoverCursor;
import dui.window.win32_host_backend : DuiWin32DibBackend, duiUtf8ToUtf16, initDuiWin32Measure, setDuiWin32MeasureScale;
import dui.window.win32_live : applyDuiWin32ClientResize, handleDuiWin32BlinkTimer, handleDuiWin32FrameTick,
    syncDuiWin32Pacer, WM_ENTERSIZEMOVE_LIVE, WM_EXITSIZEMOVE_LIVE;
import dui.window.win32_startup : prepareDuiWin32Host;
import std.algorithm : max;
import std.conv : to;
import std.file : exists, getcwd, thisExePath;
import std.path : buildPath, dirName;
import std.utf : toUTF16z;

private enum UINT IMAGE_ICON_ = 1;
private enum UINT LR_LOADFROMFILE_ = 0x0010;
private enum UINT LR_DEFAULTSIZE_ = 0x0040;
private enum UINT WM_DPICHANGED_ = 0x02E0;
private enum UINT WM_XBUTTONUP_ = 0x020C;
private enum UINT WM_APP_POST = WM_APP + 11;
private enum UINT XBUTTON1_ = 0x0001;
private enum UINT XBUTTON2_ = 0x0002;
private enum int CLEARTYPE_NATURAL_QUALITY_ = 6;
private enum int ANTIALIASED_QUALITY_ = 4;
private enum UINT RDW_INVALIDATE_ = 0x0001;
private enum UINT RDW_NOERASE_ = 0x0020;
private enum UINT RDW_UPDATENOW_ = 0x0100;

pragma(lib, "user32");
pragma(lib, "gdi32");
pragma(lib, "advapi32");
pragma(lib, "shell32");
pragma(lib, "ole32");
pragma(lib, "dwmapi");

private extern (Windows) nothrow @nogc
{
    BOOL AttachConsole(DWORD);
    UINT GetDpiForWindow(HWND);
    BOOL SetProcessDpiAwarenessContext(void*);
    BOOL RedrawWindow(HWND, const(RECT)*, HRGN, UINT);
}

/// Attach to parent console when invoked with CLI args from a terminal (never opens a console window).
void attachParentConsoleForCli() @trusted nothrow
{
    enum DWORD ATTACH_PARENT_PROCESS_ = 0xFFFFFFFF;
    AttachConsole(ATTACH_PARENT_PROCESS_);
}

/// Create Start Menu shortcut (`$SMPROGRAMS\DUI Demo.lnk`) silently without flashing a console.
bool installDemoStartMenuShortcut() @trusted nothrow
{
    try
    {
        import std.process : Config, execute;
        const exe = thisExePath();
        const workDir = dirName(exe);
        const script =
            "$ws = New-Object -ComObject WScript.Shell; "
            ~ "$lnk = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'DUI Demo.lnk')); "
            ~ "$lnk.TargetPath = '" ~ exe.replace("'", "''") ~ "'; "
            ~ "$lnk.WorkingDirectory = '" ~ workDir.replace("'", "''") ~ "'; "
            ~ "$lnk.IconLocation = '" ~ exe.replace("'", "''") ~ ",0'; "
            ~ "$lnk.Description = 'Official pure-stock DUI component showcase'; "
            ~ "$lnk.Save()";
        auto res = execute(["powershell.exe", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", script],
            null, Config.suppressConsole);
        return res.status == 0;
    }
    catch (Exception)
    {
        return false;
    }
}

/// Remove Start Menu shortcut (`$SMPROGRAMS\DUI Demo.lnk`) silently.
bool removeDemoStartMenuShortcut() @trusted nothrow
{
    try
    {
        import std.process : Config, execute;
        const script = "$p = Join-Path ([Environment]::GetFolderPath('Programs')) 'DUI Demo.lnk'; if (Test-Path $p) { Remove-Item -Force $p }";
        auto res = execute(["powershell.exe", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", script],
            null, Config.suppressConsole);
        return res.status == 0;
    }
    catch (Exception)
    {
        return false;
    }
}

import std.string : replace;

private __gshared Win32DemoHost[HWND] gHosts;

/// Native Win32 window host with embedded icon resource `1`, DWM chrome/backdrop sync, and RPC thread marshaling.
final class Win32DemoHost
{
    DuiApp* app;
    HWND hwnd;
    DuiWin32DibBackend gdi;
    Win32FramePacer pacer;
    ThemeTransitionCoordinator themeQueue;
    BackdropSettings activeBackdrop;
    DisplayColorProfile displayProfile;
    void* lastMonitor;
    float scale = 1.0f;
    bool buttonHeld;
    void delegate() @trusted[] postQueue;

    void delegate(DisplayColorProfile) @trusted onDisplayProfileChanged;
    void delegate() @trusted onSaveShortcut;
    void delegate() @trusted onUndoShortcut;
    void delegate() @trusted onRedoShortcut;
    void delegate() @trusted onNavBack;
    void delegate() @trusted onNavForward;

    this(DuiApp* app) @trusted
    {
        this.app = app;
        initDuiWin32Measure();
        gdi = new DuiWin32DibBackend();
        pacer = new Win32FramePacer();
    }

    bool create(string title, int logicalW, int logicalH) @trusted
    {
        SetProcessDpiAwarenessContext(cast(void*) -4); // PER_MONITOR_AWARE_V2
        auto hInst = GetModuleHandleW(null);
        const clsName = "DlangSupplementalDuiDemoWindow"w;
        WNDCLASSW wc;
        wc.lpfnWndProc = &demoWndProc;
        wc.hInstance = hInst;
        wc.lpszClassName = clsName.ptr;
        wc.hCursor = LoadCursorW(null, IDC_ARROW);
        auto hBig = loadAppIcon(hInst, 32);
        wc.hIcon = hBig;
        RegisterClassW(&wc);

        hwnd = CreateWindowExW(0, clsName.ptr, title.toUTF16z,
            WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, logicalW, logicalH,
            null, null, hInst, null);
        if (hwnd is null)
            return false;

        gHosts[hwnd] = this;
        auto hSmall = loadAppIcon(hInst, 16);
        if (hBig !is null)
            SendMessageW(hwnd, WM_SETICON, ICON_BIG, cast(LPARAM) hBig);
        if (hSmall !is null)
            SendMessageW(hwnd, WM_SETICON, ICON_SMALL, cast(LPARAM) hSmall);

        const dpi = GetDpiForWindow(hwnd);
        scale = dpi > 0 ? cast(float) dpi / 96.0f : 1.0f;
        setDuiWin32MeasureScale(scale);

        RECT rc;
        GetClientRect(hwnd, &rc);
        const pw = max(1, rc.right - rc.left);
        const ph = max(1, rc.bottom - rc.top);

        prepareDuiWin32Host(*app);
        app.dew.syncFromFramebuffer(pw, ph, ScaleFactor.uniform(scale));
        app.dew.backend = gdi;

        syncDisplayProfile(true);
        syncBackdrop(activeBackdrop, app.theme.mode == ThemeMode.dark);
        themeQueue = new ThemeTransitionCoordinator(
            cast(void*) hwnd,
            (bool targetDark, float lerpMs) @trusted {
                if (app is null)
                    return;
                const float dur = app.anims.reducedMotion ? 0f : lerpMs;
                app.theme.setMode(targetDark ? ThemeMode.dark : ThemeMode.light, dur);
                syncBackdrop(activeBackdrop, targetDark);
                pacer.setActive(true);
                invalidate();
            });
        themeQueue.setCurrentDark(app.theme.mode == ThemeMode.dark);
        pacer.attach(cast(void*) hwnd);
        ShowWindow(hwnd, SW_SHOWNORMAL);
        UpdateWindow(hwnd);
        syncDuiWin32Pacer(hwnd, pacer, *app);
        return true;
    }

    void syncDisplayProfile(bool forceRefresh = false) @trusted nothrow
    {
        if (hwnd is null)
            return;
        lastMonitor = monitorHandleForWindow(cast(void*) hwnd);
        displayProfile = probeWindowDisplayColorProfile(cast(void*) hwnd, forceRefresh);
        if (gdi !is null)
            gdi.displayProfile = displayProfile;
        if (onDisplayProfileChanged !is null)
        {
            try onDisplayProfileChanged(displayProfile);
            catch (Exception) {}
        }
    }

    void syncBackdrop(BackdropSettings bs, bool isDark) @trusted nothrow
    {
        activeBackdrop = bs;
        if (hwnd is null || app is null)
            return;
        const caps = detectHostBackdropCapabilities();
        const eff = resolveEffectiveBackdrop(bs.material, caps);
        gdi.translucentBackdrop = isTranslucentBackdrop(eff);

        auto face = resolveDuiDefaultFontFamily();
        if (!face.length)
            face = "Segoe UI";
        auto lightBase = Theme.light().tokens;
        auto darkBase = Theme.dark().tokens;
        lightBase.metrics.fontFamily = face;
        darkBase.metrics.fontFamily = face;
        app.theme.setThemePair(
            resolveBackdropTokens(lightBase, ThemeMode.light, eff, bs.glass),
            resolveBackdropTokens(darkBase, ThemeMode.dark, eff, bs.glass),
            false);

        const mode = isDark ? ThemeMode.dark : ThemeMode.light;
        const solidColors = isDark ? darkBase.colors : lightBase.colors;
        gdi.clearColor = app.theme.targetTokens().colors.windowBackground;
        applyWindowBackdrop(cast(void*) hwnd, cast(int) eff, mode, solidColors);
    }

    void openBackdropExample(BackdropMaterial mat, bool isDark) @trusted
    {
        openBackdropExampleWindow(mat, isDark ? ThemeMode.dark : ThemeMode.light,
            activeBackdrop.glass, cast(void*) hwnd);
    }

    void syncThemeChrome() @trusted nothrow
    {
        syncBackdrop(activeBackdrop, app !is null && app.theme.mode == ThemeMode.dark);
    }

    void flashBusyOverlay(uint ms = 800) @trusted
    {
        if (hwnd is null)
            return;
        import core.thread : Thread;
        import core.time : msecs;
        beginBusyOverlay(cast(void*) hwnd, app.theme.mode == ThemeMode.dark);
        auto t = new Thread(() @trusted {
            Thread.sleep(ms.msecs);
            endBusyOverlay();
        });
        t.isDaemon = true;
        t.start();
    }

    string openFileDialog(string title = "Open DUI Design or Source") @trusted
    {
        static immutable FileDialogFilter[] filters = [
            FileDialogFilter("DUI Designs & D Source", "*.dui.kdl;*.kdl;*.json;*.d"),
            FileDialogFilter("All Files", "*.*"),
        ];
        return dui.window.file_dialog.openFileDialog(cast(void*) hwnd, title, filters);
    }

    string saveFileDialog(string defaultName = "design.dui.kdl", string title = "Save DUI Design") @trusted
    {
        static immutable FileDialogFilter[] filters = [
            FileDialogFilter("DUI KDL", "*.dui.kdl"),
            FileDialogFilter("Pure D Source", "*.d"),
            FileDialogFilter("JSON Node Map", "*.json"),
            FileDialogFilter("All Files", "*.*"),
        ];
        return dui.window.file_dialog.saveFileDialog(cast(void*) hwnd, title, defaultName, filters, "kdl");
    }

    void post(void delegate() @trusted fn) @trusted nothrow
    {
        try
        {
            synchronized (this)
                postQueue ~= fn;
            if (hwnd !is null)
                PostMessageW(hwnd, WM_APP_POST, 0, 0);
        }
        catch (Exception)
        {
        }
    }

    /// Execute `fn` synchronously on the UI thread with a bounded 5s timeout (for live RPC edits).
    void marshalSync(void delegate() @trusted fn) @trusted
    {
        import core.sync.condition : Condition;
        import core.sync.mutex : Mutex;
        import core.time : msecs;

        if (hwnd is null)
        {
            fn();
            return;
        }
        auto mtx = new Mutex();
        auto cond = new Condition(mtx);
        bool done = false;
        Throwable captured;

        post(() @trusted {
            try
                fn();
            catch (Throwable ex)
                captured = ex;
            synchronized (mtx)
            {
                done = true;
                cond.notify();
            }
        });

        synchronized (mtx)
        {
            if (!done)
                cond.wait(5000.msecs);
        }
        if (captured !is null)
            throw new Exception(captured.msg);
    }

    void invalidate() @trusted nothrow
    {
        if (hwnd !is null)
            InvalidateRect(hwnd, null, FALSE);
    }

    void closeWindow() @trusted nothrow
    {
        if (hwnd !is null)
            PostMessageW(hwnd, WM_CLOSE, 0, 0);
    }

    int runMessageLoop() @trusted
    {
        MSG msg;
        while (GetMessageW(&msg, null, 0, 0) > 0)
        {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        return cast(int) msg.wParam;
    }

    private static HICON loadAppIcon(HINSTANCE hInst, int px) @trusted nothrow
    {
        // Primary: compiled Win32 icon resource #1 (`assets/icons/dui-demo.res`).
        auto hRes = cast(HICON) LoadImageW(hInst, cast(LPCWSTR) 1, IMAGE_ICON_, px, px, 0);
        if (hRes !is null)
            return hRes;
        try
        {
            const exeDir = dirName(thisExePath());
            foreach (cand; [
                buildPath(exeDir, "dui-demo.ico"),
                buildPath(exeDir, "assets", "icons", "dui-demo.ico"),
                buildPath(getcwd(), "assets", "icons", "dui-demo.ico"),
            ])
            {
                if (exists(cand))
                {
                    auto h = cast(HICON) LoadImageW(null, cand.toUTF16z, IMAGE_ICON_, px, px,
                        LR_LOADFROMFILE_ | (px == 0 ? LR_DEFAULTSIZE_ : 0));
                    if (h !is null)
                        return h;
                }
            }
        }
        catch (Exception)
        {
        }
        return LoadIconW(null, IDI_APPLICATION);
    }

    LRESULT handle(UINT msg, WPARAM wp, LPARAM lp) @trusted
    {
        if (themeQueue !is null && themeQueue.handleWin32Message(msg, cast(size_t) wp, cast(ptrdiff_t) lp))
            return 0;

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
                syncDuiWin32Pacer(hwnd, pacer, *app);
                if (themeQueue !is null)
                    themeQueue.updateAnimationState(app.theme.animating);
            }
            return 0;
        case WM_APP_FRAME_TICK:
            if (handleDuiWin32FrameTick(pacer, *app))
                invalidate();
            syncDuiWin32Pacer(hwnd, pacer, *app);
            if (themeQueue !is null)
                themeQueue.updateAnimationState(app.theme.animating);
            return 0;
        case WM_TIMER:
            if (handleDuiWin32BlinkTimer(wp, *app))
                invalidate();
            syncDuiWin32Pacer(hwnd, pacer, *app);
            return 0;
        case WM_ENTERSIZEMOVE_LIVE:
            syncDuiWin32Pacer(hwnd, pacer, *app);
            break;
        case WM_EXITSIZEMOVE_LIVE:
            if (gdi !is null)
                gdi.trim();
            invalidate();
            break;
        case WM_ACTIVATE:
            if (wp != 0)
                syncBackdrop(activeBackdrop, app.theme.mode == ThemeMode.dark);
            break;
        case WM_DISPLAYCHANGE:
            syncDisplayProfile(true);
            app.requestRebuild();
            invalidate();
            break;
        case WM_WINDOWPOSCHANGED:
            {
                auto curMon = monitorHandleForWindow(cast(void*) hwnd);
                if (curMon !is null && curMon != lastMonitor)
                {
                    syncDisplayProfile(false);
                    app.requestRebuild();
                    invalidate();
                }
            }
            break;
        case WM_SETTINGCHANGE:
            {
                const bool prevRM = app.anims.reducedMotion;
                const bool nextRM = systemPrefersReducedMotion();
                app.anims.reducedMotion = nextRM;
                if (nextRM != prevRM)
                {
                    app.snapAnimations();
                    app.requestRebuild();
                }
                detectHostBackdropCapabilities(true);
                syncDisplayProfile(true);
                if (themeQueue !is null)
                    themeQueue.handleSystemSettingChange(cast(ptrdiff_t) lp, systemPrefersDark());
                syncBackdrop(activeBackdrop, app.theme.mode == ThemeMode.dark);
                invalidate();
            }
            break;
        case WM_SIZE:
            if (wp != SIZE_MINIMIZED)
            {
                RECT rc;
                GetClientRect(hwnd, &rc);
                const pw = max(1, rc.right - rc.left);
                const ph = max(1, rc.bottom - rc.top);
                setDuiWin32MeasureScale(scale);
                applyDuiWin32ClientResize(*app, pw, ph, scale);
                RedrawWindow(hwnd, null, null, RDW_INVALIDATE_ | RDW_UPDATENOW_ | RDW_NOERASE_);
            }
            return 0;
        case WM_DPICHANGED_:
            scale = HIWORD(wp) / 96.0f;
            setDuiWin32MeasureScale(scale);
            invalidate();
            return 0;
        case WM_SETCURSOR:
            if (LOWORD(lp) == HTCLIENT)
                return applyDuiWin32HoverCursor(hwnd, app, scale) ? 1 : 0;
            break;
        case WM_MOUSEMOVE:
            app.pointer(mouseMove(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale, buttonHeld));
            if (app.needsRebuild || app.isResizing() || app.scrollbars.isDragging())
                RedrawWindow(hwnd, null, null, RDW_INVALIDATE_ | RDW_UPDATENOW_ | RDW_NOERASE_);
            else
                invalidate();
            syncDuiWin32Pacer(hwnd, pacer, *app);
            return 0;
        case WM_LBUTTONDOWN:
            SetCapture(hwnd);
            buttonHeld = true;
            app.pointer(mouseDown(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale));
            invalidate();
            syncDuiWin32Pacer(hwnd, pacer, *app);
            return 0;
        case WM_LBUTTONUP:
            ReleaseCapture();
            buttonHeld = false;
            app.pointer(mouseUp(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale));
            invalidate();
            syncDuiWin32Pacer(hwnd, pacer, *app);
            return 0;
        case WM_MBUTTONDOWN:
            SetCapture(hwnd);
            app.pointer(mouseDown(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale, PointerButton.Middle));
            invalidate();
            syncDuiWin32Pacer(hwnd, pacer, *app);
            return 0;
        case WM_MBUTTONUP:
            if (!buttonHeld) ReleaseCapture();
            app.pointer(mouseUp(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale, PointerButton.Middle));
            invalidate();
            syncDuiWin32Pacer(hwnd, pacer, *app);
            return 0;
        case WM_XBUTTONUP_:
            {
                const xb = HIWORD(wp);
                if (xb == XBUTTON1_ && onNavBack !is null)
                    onNavBack();
                else if (xb == XBUTTON2_ && onNavForward !is null)
                    onNavForward();
                invalidate();
            }
            return 1;
        case WM_MOUSEWHEEL:
            {
                const ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
                const delta = cast(short) HIWORD(wp);
                if (ctrl)
                {
                    if (delta > 0) app.dew.zoomIn();
                    else if (delta < 0) app.dew.zoomOut();
                    app.requestRebuild();
                    invalidate();
                    return 0;
                }
                POINT pt = POINT(cast(short) LOWORD(lp), cast(short) HIWORD(lp));
                ScreenToClient(hwnd, &pt);
                if (app.wheel(wheelEvent(pt.x / scale, pt.y / scale, 0, delta / 120.0f)))
                {
                    invalidate();
                    syncDuiWin32Pacer(hwnd, pacer, *app);
                }
            }
            return 0;
        case WM_KEYDOWN:
            {
                const ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
                const shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
                const alt = (GetKeyState(VK_MENU) & 0x8000) != 0;
                if (wp == VK_F12)
                {
                    app.inspectorEnabled = !app.inspectorEnabled;
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == 'S' || wp == 's') && onSaveShortcut !is null)
                {
                    onSaveShortcut();
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == 'Z' || wp == 'z') && onUndoShortcut !is null)
                {
                    onUndoShortcut();
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == 'Y' || wp == 'y') && onRedoShortcut !is null)
                {
                    onRedoShortcut();
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == 0xBB /* VK_OEM_PLUS */ || wp == VK_ADD))
                {
                    app.dew.zoomIn();
                    app.requestRebuild();
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == 0xBD /* VK_OEM_MINUS */ || wp == VK_SUBTRACT))
                {
                    app.dew.zoomOut();
                    app.requestRebuild();
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == '0' || wp == VK_NUMPAD0))
                {
                    app.dew.resetZoom();
                    app.requestRebuild();
                    invalidate();
                    return 0;
                }
                if (alt && wp == VK_LEFT && onNavBack !is null)
                {
                    onNavBack();
                    invalidate();
                    return 0;
                }
                if (alt && wp == VK_RIGHT && onNavForward !is null)
                {
                    onNavForward();
                    invalidate();
                    return 0;
                }
                string name;
                switch (wp)
                {
                case VK_BACK: name = "Backspace"; break;
                case VK_DELETE: name = "Delete"; break;
                case VK_RETURN: name = "Enter"; break;
                case VK_TAB: name = "Tab"; break;
                case VK_ESCAPE: name = "Escape"; break;
                case VK_LEFT: name = "Left"; break;
                case VK_RIGHT: name = "Right"; break;
                case VK_UP: name = "Up"; break;
                case VK_DOWN: name = "Down"; break;
                case VK_HOME: name = "Home"; break;
                case VK_END: name = "End"; break;
                default: break;
                }
                if (name.length)
                {
                    KeyEvent ev;
                    ev.key = name;
                    ev.phase = KeyPhase.Down;
                    ev.ctrl = ctrl;
                    ev.shift = shift;
                    ev.alt = alt;
                    app.key(ev);
                    invalidate();
                    return 0;
                }
            }
            break;
        case WM_CHAR:
            {
                if ((GetKeyState(VK_CONTROL) & 0x8000) != 0)
                    return 0;
                const wc = cast(wchar) wp;
                if (wc < 32 || wc == 127)
                    return 0;
                app.textInput(textInput(to!string(cast(dchar) wc)));
                invalidate();
            }
            return 0;
        case WM_APP_POST:
            void delegate() @trusted[] batch;
            synchronized (this)
            {
                batch = postQueue;
                postQueue = null;
            }
            foreach (fn; batch)
            {
                try fn();
                catch (Exception) {}
            }
            invalidate();
            syncDuiWin32Pacer(hwnd, pacer, *app);
            return 0;
        case WM_DESTROY:
            if (themeQueue !is null)
            {
                themeQueue.detach();
                themeQueue = null;
            }
            pacer.stop();
            if (gdi !is null) { gdi.shutdown(); gdi = null; }
            gHosts.remove(hwnd);
            PostQuitMessage(0);
            return 0;
        default:
            break;
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
}

/// Render an offscreen PNG screenshot via `DuiWin32DibBackend` (for `--dump-shots`).
/// Performs a warm layout frame, snaps spring/transition indicators to destination, then paints.
bool renderOffscreenPng(ref DuiApp app, uint w, uint h, string outPath) @trusted
{
    prepareDuiWin32Host(app);
    initDuiWin32Measure();
    setDuiWin32MeasureScale(1.0f);
    auto dib = new DuiWin32DibBackend();
    dib.translucentBackdrop = false;
    scope (exit) dib.shutdown();
    auto prev = app.dew.backend;
    app.dew.backend = dib;
    scope (exit) app.dew.backend = prev;
    app.dew.setContentScale(ScaleFactor.uniform(1.0f));
    app.dew.resize(w, h);
    app.requestRebuild();
    app.frame(0);
    app.snapAnimations();
    app.requestRebuild();
    app.frame(0);
    return dib.writePng(outPath);
}

private extern (Windows) LRESULT demoWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
{
    try
    {
        if (auto p = hwnd in gHosts)
            return (*p).handle(msg, wp, lp);
    }
    catch (Throwable)
    {
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}
