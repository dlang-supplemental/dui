/**
 * Detachable Panel & Hot-Loaded Warm Window Cache pattern.
 *
 * Reused across Settings windows and embedded Virtual Terminals:
 * - Supports instant hot-loading by pre-warming a hidden companion window
 *   (`WarmWindowState.warmHidden`) so opening it takes <5ms instead of
 *   cold-initializing a GPU/window host on click.
 * - Supports toggling between `docked` (inside the parent window) and
 *   `detached` (context-linked standalone window independent of the parent's
 *   re-renders).
 */
module dui.window.detachable;

import dew;
import dui.controls.button : VectorIconButton;
import dui.icons_lucide : lucideExternalLink;
import dui.theme : ButtonVariant;
import dui.theme_paint : SurfaceRole;

/// Current attachment state of a detachable Settings or Terminal panel.
enum PanelAttachment : ubyte
{
    docked,
    detached,
}

/// Warm-cache lifecycle for hot-loading secondary windows (e.g. Settings).
enum WarmWindowState : ubyte
{
    cold,
    warming,
    warmHidden,
    visible,
}

/// Reusable policy defaults for hot-loaded companion windows.
struct WarmWindowPolicy
{
    bool keepAliveOnClose = true;       /// Hide instead of DestroyWindow so re-open is instant
    bool prewarmAfterParentShow = true; /// Pre-create hidden host once parent is visible
    bool preferFastCpuBackend = true;   /// Avoid cold GPU device spin-up on utility windows
}

/// Coordinates Dock ↔ Detach transitions and warm hidden window lifecycle.
final class DetachablePanelController
{
    PanelAttachment attachment = PanelAttachment.docked;
    WarmWindowState warmState = WarmWindowState.cold;
    WarmWindowPolicy policy;

    void delegate() @trusted onWarmInit;
    void delegate() @trusted onShowFast;
    void delegate() @trusted onHideKeepWarm;
    void delegate() @trusted onDetach;
    void delegate() @trusted onReattach;

    this(WarmWindowPolicy policy = WarmWindowPolicy.init) @safe nothrow
    {
        this.policy = policy;
    }

    /// Pre-warm the hidden secondary window so the first user click is instantaneous.
    void prewarm() @trusted
    {
        if (warmState != WarmWindowState.cold)
            return;
        warmState = WarmWindowState.warming;
        if (onWarmInit !is null)
            onWarmInit();
        warmState = WarmWindowState.warmHidden;
    }

    /// Show the window immediately, pre-warming first only if still cold.
    void show() @trusted
    {
        if (warmState == WarmWindowState.cold)
            prewarm();
        warmState = WarmWindowState.visible;
        if (onShowFast !is null)
            onShowFast();
    }

    /// Close handler: keep the window warm/hidden when `keepAliveOnClose` is enabled.
    void close() @trusted
    {
        if (policy.keepAliveOnClose)
        {
            warmState = WarmWindowState.warmHidden;
            if (onHideKeepWarm !is null)
                onHideKeepWarm();
        }
        else
        {
            warmState = WarmWindowState.cold;
        }
    }

    /// Toggle between docked (in-window) and detached (standalone window).
    void toggleAttachment() @trusted
    {
        if (attachment == PanelAttachment.docked)
        {
            attachment = PanelAttachment.detached;
            if (onDetach !is null)
                onDetach();
            show();
        }
        else
        {
            attachment = PanelAttachment.docked;
            close();
            if (onReattach !is null)
                onReattach();
        }
    }
}

/// Compact header button to detach or reattach a panel.
Widget DetachToggleButton(PanelAttachment mode, ClickHandler onToggle) @trusted
{
    const label = mode == PanelAttachment.docked ? "Detach to window" : "Dock back into window";
    return VectorIconButton(lucideExternalLink(), onToggle, ButtonVariant.plain, false, 28, 15,
        SurfaceRole.listRow, label);
}

unittest
{
    int warmCount, showCount, hideCount, detachCount, reattachCount;
    auto ctrl = new DetachablePanelController();
    ctrl.onWarmInit = () @trusted { warmCount++; };
    ctrl.onShowFast = () @trusted { showCount++; };
    ctrl.onHideKeepWarm = () @trusted { hideCount++; };
    ctrl.onDetach = () @trusted { detachCount++; };
    ctrl.onReattach = () @trusted { reattachCount++; };

    // Prewarm once -> hot show -> hide keeps warm -> second show skips cold init.
    ctrl.prewarm();
    assert(ctrl.warmState == WarmWindowState.warmHidden);
    assert(warmCount == 1);

    ctrl.show();
    assert(ctrl.warmState == WarmWindowState.visible);
    assert(showCount == 1);

    ctrl.close();
    assert(ctrl.warmState == WarmWindowState.warmHidden);
    assert(hideCount == 1);

    ctrl.show();
    assert(warmCount == 1);
    assert(showCount == 2);

    // Detach / reattach toggle
    ctrl.toggleAttachment();
    assert(ctrl.attachment == PanelAttachment.detached && detachCount == 1);
    ctrl.toggleAttachment();
    assert(ctrl.attachment == PanelAttachment.docked && reattachCount == 1);
}

// ── Reusable detached Settings companion window host ────────────────────────

version (Windows)
{
    import core.sys.windows.windows;
    import dui.app : DuiApp;
    import dui.theme : ThemeMode, ThemeTokens, tryGetActiveTheme;
    import dui.window.parent_theme : registerParentThemeFollower, unregisterParentThemeFollower;
    import dui.layout.chrome : HelperWindowChrome;
    import dui.window.frame_chrome : HelperWindowPopupStyle, hitTestHelperWindow, syncHelperWindowFrame;
    import dui.window.frame_pacer : Win32FramePacer, WM_APP_FRAME_TICK;
    import dui.window.win32_host_backend : DuiWin32DibBackend, initDuiWin32Measure, setDuiWin32MeasureScale;
    import dui.window.win32_live : applyDuiWin32ClientResize, handleDuiWin32BlinkTimer, handleDuiWin32FrameTick,
        syncDuiWin32Pacer, WM_ENTERSIZEMOVE_LIVE, WM_EXITSIZEMOVE_LIVE;
    import dui.window.win32_startup : prepareDuiWin32Host;
    import std.algorithm : max;
    import std.utf : toUTF16z;

    private extern (Windows) nothrow @nogc UINT GetDpiForWindow(HWND);
    private enum UINT WM_DPICHANGED_DET_ = 0x02E0;
    private enum UINT RDW_INVALIDATE_DET_ = 0x0001;
    private enum UINT RDW_NOERASE_DET_ = 0x0020;
    private enum UINT RDW_UPDATENOW_DET_ = 0x0100;

    private __gshared DetachedSettingsHost gDetachedSettings;

    private final class DetachedSettingsHost
    {
        HWND hwnd;
        HWND owner;
        DuiApp app;
        DuiWin32DibBackend backend;
        Win32FramePacer pacer;
        float scale = 1.0f;
        bool leftHeld;
        bool middleHeld;
        string title;
        Widget delegate(ref UiBuilder ui, float viewW) @safe buildContent;
        void delegate() @safe onClosed;
        bool hasExplicitTheme;
        ThemeTokens explicitTokens;
        bool explicitDark = true;

        this() @trusted
        {
            initDuiWin32Measure();
            backend = new DuiWin32DibBackend();
            pacer = new Win32FramePacer();
        }

        bool open(HWND parent, int logicalW, int logicalH) @trusted
        {
            owner = parent;
            auto hInst = GetModuleHandleW(null);
            const clsName = "DlangSupplementalDuiDetachedSettings"w;
            WNDCLASSW wc;
            wc.lpfnWndProc = &detachedSettingsWndProc;
            wc.hInstance = hInst;
            wc.lpszClassName = clsName.ptr;
            wc.hCursor = LoadCursorW(null, IDC_ARROW);
            wc.style = CS_HREDRAW | CS_VREDRAW;
            RegisterClassW(&wc);

            hwnd = CreateWindowExW(
                0,
                clsName.ptr,
                (title.length ? title : "Settings").toUTF16z,
                HelperWindowPopupStyle,
                CW_USEDEFAULT, CW_USEDEFAULT, logicalW, logicalH,
                owner, null, hInst, null);
            if (hwnd is null)
                return false;

            const dpi = GetDpiForWindow(hwnd);
            scale = dpi > 0 ? cast(float) dpi / 96.0f : 1.0f;
            setDuiWin32MeasureScale(scale);
            const px = cast(int)(logicalW * scale + 0.5f);
            const py = cast(int)(logicalH * scale + 0.5f);
            int x = 100, y = 80;
            if (owner !is null)
            {
                RECT pr;
                GetWindowRect(owner, &pr);
                x = pr.left + 40;
                y = pr.top + 40;
            }
            SetWindowPos(hwnd, HWND_TOP, x, y, px, py, SWP_SHOWWINDOW);

            prepareDuiWin32Host(app);
            app.rebuildOnResize = true;
            ThemeTokens inheritedTokens;
            ThemeMode inheritedMode;
            if (hasExplicitTheme)
                app.theme.setTokens(explicitTokens, explicitDark ? ThemeMode.dark : ThemeMode.light, 0f);
            else
            {
                app.followParentTheme();
                if (tryGetActiveTheme(inheritedTokens, inheritedMode))
                    app.theme.setTokens(inheritedTokens, inheritedMode, 0f);
                else
                    app.theme.reset(explicitDark ? ThemeMode.dark : ThemeMode.light);
            }

            auto host = this;
            app.init((ref UiBuilder ui) @safe {
                const vw = app.dew.width > 0 ? app.dew.width : cast(float) logicalW;
                auto body = buildContent !is null ? buildContent(ui, vw) : Container();
                return HelperWindowChrome(title.length ? title : "Settings", body, () @trusted {
                    if (host.hwnd !is null)
                        PostMessageW(host.hwnd, WM_CLOSE, 0, 0);
                });
            }, backend);
            if (!hasExplicitTheme)
                registerParentThemeFollower(cast(void*) hwnd);
            RECT cr;
            GetClientRect(hwnd, &cr);
            app.dew.syncFromFramebuffer(max(1, cr.right - cr.left), max(1, cr.bottom - cr.top),
                ScaleFactor.uniform(scale));
            app.dew.backend = backend;
            syncHelperWindowFrame(cast(void*) hwnd, app.theme);
            pacer.attach(cast(void*) hwnd);
            ShowWindow(hwnd, SW_SHOWNORMAL);
            UpdateWindow(hwnd);
            SetForegroundWindow(hwnd);
            return true;
        }

        void syncPacer() @trusted
        {
            if (pacer !is null)
            {
                syncDuiWin32Pacer(hwnd, pacer, app);
            }
        }

        void invalidate() @trusted nothrow
        {
            if (hwnd !is null)
                InvalidateRect(hwnd, null, FALSE);
        }

        LRESULT handle(UINT msg, WPARAM wp, LPARAM lp) @trusted
        {
            switch (msg)
            {
            case WM_NCCALCSIZE:
                if (wp != 0)
                    return 0;
                break;
            case WM_NCHITTEST:
                {
                    POINT pt = POINT(cast(short)(lp & 0xFFFF), cast(short)((lp >> 16) & 0xFFFF));
                    POINT client = pt;
                    ScreenToClient(hwnd, &client);
                    const s = scale > 0f ? scale : 1f;
                    const role = hitTestWindowRole(app.dew.ui.store, app.dew.root,
                        client.x / s, client.y / s);
                    return hitTestHelperWindow(hwnd, pt.x, pt.y, s, role == HitTestRole.caption);
                }
            case WM_ERASEBKGND:
                return 1;
            case WM_PAINT:
                {
                    PAINTSTRUCT ps;
                    auto dc = BeginPaint(hwnd, &ps);
                    scope (exit) EndPaint(hwnd, &ps);
                    syncHelperWindowFrame(cast(void*) hwnd, app.theme);
                    backend.clearColor = app.theme.current.colors.windowBackground;
                    backend.target = dc;
                    app.frame(0);
                    backend.target = null;
                }
                return 0;
            case WM_SIZE:
                if (wp != SIZE_MINIMIZED)
                {
                    RECT rc;
                    GetClientRect(hwnd, &rc);
                    applyDuiWin32ClientResize(app, max(1, rc.right - rc.left), max(1, rc.bottom - rc.top), scale);
                    RedrawWindow(hwnd, null, null, RDW_INVALIDATE_DET_ | RDW_UPDATENOW_DET_ | RDW_NOERASE_DET_);
                }
                return 0;
            case WM_DPICHANGED_DET_:
                scale = HIWORD(wp) / 96.0f;
                setDuiWin32MeasureScale(scale);
                invalidate();
                return 0;
            case WM_MOUSEMOVE:
                app.pointer(mouseMove(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale,
                    leftHeld || middleHeld, middleHeld ? PointerButton.Middle : PointerButton.Left));
                syncPacer();
                if (app.needsRebuild || app.isResizing() || app.scrollbars.isDragging())
                    RedrawWindow(hwnd, null, null, RDW_INVALIDATE_DET_ | RDW_UPDATENOW_DET_ | RDW_NOERASE_DET_);
                else
                    invalidate();
                return 0;
            case WM_LBUTTONDOWN:
                SetCapture(hwnd);
                leftHeld = true;
                app.pointer(mouseDown(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale));
                syncPacer();
                invalidate();
                return 0;
            case WM_LBUTTONUP:
                ReleaseCapture();
                leftHeld = false;
                app.pointer(mouseUp(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale));
                syncPacer();
                invalidate();
                return 0;
            case WM_MBUTTONDOWN:
                SetCapture(hwnd);
                middleHeld = true;
                app.pointer(mouseDown(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale, PointerButton.Middle));
                syncPacer();
                invalidate();
                return 0;
            case WM_MBUTTONUP:
                if (!leftHeld) ReleaseCapture();
                middleHeld = false;
                app.pointer(mouseUp(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale, PointerButton.Middle));
                syncPacer();
                invalidate();
                return 0;
            case WM_MOUSEWHEEL:
                {
                    const delta = cast(short) HIWORD(wp);
                    POINT pt = POINT(cast(short) LOWORD(lp), cast(short) HIWORD(lp));
                    ScreenToClient(hwnd, &pt);
                    if (app.wheel(wheelEvent(pt.x / scale, pt.y / scale, 0, delta / 120.0f)))
                    {
                        syncPacer();
                        invalidate();
                    }
                }
                return 0;
            case WM_CHAR:
                if (wp >= 32)
                {
                    import std.utf : encode;
                    char[4] u8;
                    const len = encode(u8, cast(dchar) wp);
                    app.textInput(TextInputEvent(u8[0 .. len].idup));
                    invalidate();
                    return 0;
                }
                break;
            case WM_KEYDOWN:
                {
                    string kname;
                    switch (wp)
                    {
                    case VK_ESCAPE: kname = "Escape"; break;
                    case VK_RETURN: kname = "Enter"; break;
                    case VK_BACK: kname = "Backspace"; break;
                    case VK_DELETE: kname = "Delete"; break;
                    case VK_LEFT: kname = "ArrowLeft"; break;
                    case VK_RIGHT: kname = "ArrowRight"; break;
                    case VK_TAB: kname = "Tab"; break;
                    default:
                        if (wp >= 'A' && wp <= 'Z')
                            kname = [cast(char) wp].idup;
                        break;
                    }
                    if (kname.length)
                    {
                        const bool ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
                        const bool shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
                        const bool alt = (GetKeyState(VK_MENU) & 0x8000) != 0;
                        KeyEvent ev;
                        ev.phase = KeyPhase.Down;
                        ev.key = kname;
                        ev.ctrl = ctrl;
                        ev.alt = alt;
                        ev.shift = shift;
                        app.key(ev);
                        invalidate();
                        if (wp == VK_ESCAPE)
                            return 0;
                    }
                }
                break;
            case WM_APP_FRAME_TICK:
                if (handleDuiWin32FrameTick(pacer, app))
                    invalidate();
                syncPacer();
                return 0;
            case WM_TIMER:
                if (handleDuiWin32BlinkTimer(wp, app))
                    invalidate();
                syncPacer();
                return 0;
            case WM_ENTERSIZEMOVE_LIVE:
                syncPacer();
                break;
            case WM_EXITSIZEMOVE_LIVE:
                if (backend !is null)
                    backend.trim();
                invalidate();
                break;
            case WM_CLOSE:
                DestroyWindow(hwnd);
                return 0;
            case WM_DESTROY:
                unregisterParentThemeFollower(cast(void*) hwnd);
                if (pacer !is null) pacer.stop();
                hwnd = null;
                backend.shutdown();
                if (gDetachedSettings is this)
                    gDetachedSettings = null;
                if (onClosed !is null)
                {
                    auto cb = onClosed;
                    onClosed = null;
                    cb();
                }
                return 0;
            default:
                break;
            }
            return DefWindowProcW(hwnd, msg, wp, lp);
        }
    }

    private extern (Windows) LRESULT detachedSettingsWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        try
        {
            if (gDetachedSettings !is null && (gDetachedSettings.hwnd is hwnd || gDetachedSettings.hwnd is null))
            {
                if (gDetachedSettings.hwnd is null)
                    gDetachedSettings.hwnd = hwnd;
                return gDetachedSettings.handle(msg, wp, lp);
            }
        }
        catch (Exception)
        {
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    /// Open a reusable detached Settings window inheriting the parent app's active theme.
    bool showDetachedSettingsWindow(void* parentHwnd, string title,
        Widget delegate(ref UiBuilder ui, float viewW) @safe buildContent,
        void delegate() @safe onClosed = null,
        int logicalW = 920, int logicalH = 680,
        const(ThemeTokens)* themeTokens = null, bool dark = true) @trusted
    {
        closeDetachedSettingsWindow();
        auto host = new DetachedSettingsHost();
        host.title = title;
        host.buildContent = buildContent;
        host.onClosed = onClosed;
        host.explicitDark = dark;
        if (themeTokens !is null)
        {
            host.hasExplicitTheme = true;
            host.explicitTokens = *themeTokens;
        }
        gDetachedSettings = host;
        if (!host.open(parentHwnd is null ? GetActiveWindow() : cast(HWND) parentHwnd, logicalW, logicalH))
        {
            gDetachedSettings = null;
            return false;
        }
        return true;
    }

    void closeDetachedSettingsWindow() @trusted nothrow
    {
        if (gDetachedSettings is null)
            return;
        auto h = gDetachedSettings;
        if (h.hwnd !is null)
        {
            DestroyWindow(h.hwnd);
            h.hwnd = null;
        }
        if (gDetachedSettings is h)
            gDetachedSettings = null;
    }

    void invalidateDetachedSettingsWindow() @trusted nothrow
    {
        if (gDetachedSettings !is null && gDetachedSettings.hwnd !is null)
        {
            gDetachedSettings.app.requestRebuild();
            gDetachedSettings.invalidate();
        }
    }

    bool isDetachedSettingsWindowOpen() @trusted nothrow
    {
        return gDetachedSettings !is null && gDetachedSettings.hwnd !is null;
    }
}
else
{
    import dui.theme : ThemeTokens;

    bool showDetachedSettingsWindow(void* parentHwnd, string title,
        Widget delegate(ref UiBuilder ui, float viewW) @safe buildContent,
        void delegate() @safe onClosed = null,
        int logicalW = 920, int logicalH = 680,
        const(ThemeTokens)* themeTokens = null, bool dark = true) @trusted
    {
        return false;
    }

    void closeDetachedSettingsWindow() @safe nothrow {}
    void invalidateDetachedSettingsWindow() @safe nothrow {}
    bool isDetachedSettingsWindowOpen() @safe nothrow { return false; }
}
