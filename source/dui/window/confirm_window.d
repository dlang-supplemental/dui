/// Dedicated themed confirmation and message windows.
///
/// Windows `MessageBox` cannot follow DUI theme tokens or component chrome.
/// Apps that need Yes/No or OK dialogs should call `showConfirmWindow` and
/// `showMessageWindow`. The call blocks until the person dismisses the window,
/// matching the previous modal contract. Helper windows inherit the parent
/// app theme and dim the parent while they are focused.
module dui.window.confirm_window;

import dew;
import dui.controls.button : SoftCloseButton, StyledButton;
import dui.display.text : Label;
import dui.layout.stack : Separator;
import dui.theme : ButtonVariant, LabelStyle;
import dui.theme_paint : SurfaceRole, hintSurface;
import std.algorithm : max, min;

enum float ConfirmDialogLogicalW = 440f;
enum float ConfirmDialogMinH = 176f;
enum float ConfirmDialogMaxH = 420f;

/// Estimate a readable dialog height from the body text.
int confirmDialogLogicalHeight(const(char)[] body) @safe
{
    int lines = 1;
    int col = 0;
    foreach (c; body)
    {
        if (c == '\n')
        {
            lines++;
            col = 0;
        }
        else
        {
            col++;
            if (col >= 48)
            {
                lines++;
                col = 0;
            }
        }
    }
    return min(cast(int) ConfirmDialogMaxH, max(cast(int) ConfirmDialogMinH, 108 + lines * 18));
}

/// Shared chrome for a confirmation or message window.
Widget ConfirmDialogWindowRoot(const(char)[] title, const(char)[] body, bool confirm,
    const(char)[] acceptLabel, const(char)[] cancelLabel,
    void delegate() @safe onAccept, void delegate() @safe onCancel) @safe
{
    auto closeBtn = SoftCloseButton(() @safe {
        if (onCancel !is null)
            onCancel();
    }, null, false, 32f, 14f).margin(0)
        .hitTestRole(HitTestRole.closeButton).anchorId("confirm-dialog.close");

    auto header = HStack(
        Label(title, LabelStyle.title3).margin(0).flexGrow(1)
            .windowDragRegion(true),
        closeBtn
    ).spacing(8).paddingXY(14, 10).width(Length.percent(100)).alignItems(AlignItems.Center);

    auto bodyLabel = Label(body, LabelStyle.body).wrap(true).width(Length.percent(100))
        .anchorId("confirm-dialog.body");

    Widget[] actions;
    if (confirm)
    {
        actions ~= StyledButton(cancelLabel.length ? cancelLabel : "No", ButtonVariant.bordered, () @safe {
            if (onCancel !is null)
                onCancel();
        }).anchorId("confirm-dialog.cancel");
        actions ~= StyledButton(acceptLabel.length ? acceptLabel : "Yes", ButtonVariant.accent, () @safe {
            if (onAccept !is null)
                onAccept();
        }).anchorId("confirm-dialog.accept");
    }
    else
    {
        actions ~= StyledButton(acceptLabel.length ? acceptLabel : "OK", ButtonVariant.accent, () @safe {
            if (onAccept !is null)
                onAccept();
        }).anchorId("confirm-dialog.accept");
    }

    auto footer = hintSurface(
        HStack(Spacer(), HStack(actions).spacing(8))
            .spacing(8).paddingXY(14, 10).width(Length.percent(100)).alignItems(AlignItems.Center),
        SurfaceRole.toolbar, false);

    return hintSurface(
        VStack(
            header,
            Separator(false),
            VStack(bodyLabel).spacing(0).paddingXY(16, 12).width(Length.percent(100))
                .flexGrow(1).alignItems(AlignItems.Stretch),
            footer
        ).spacing(0)
            .width(Length.percent(100)).height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.dialogSurface, true
    );
}

version (Windows)
{
    import core.sys.windows.windows;
    import dew;
    import dui.app : DuiApp;
    import dui.theme : ThemeMode, ThemeTokens, tryGetActiveTheme;
    import dui.window.attention_child : beginAttentionChild, endAttentionChild, noteAttentionChildActivate;
    import dui.window.frame_chrome : syncHelperWindowFrame;
    import dui.window.frame_pacer : Win32FramePacer, WM_APP_FRAME_TICK;
    import dui.window.parent_theme : registerParentThemeFollower, unregisterParentThemeFollower;
    import dui.window.win32_host_backend : DuiWin32DibBackend, initDuiWin32Measure, setDuiWin32MeasureScale;
    import dui.window.win32_live : applyDuiWin32ClientResize, handleDuiWin32BlinkTimer, handleDuiWin32FrameTick,
        syncDuiWin32Pacer, WM_ENTERSIZEMOVE_LIVE, WM_EXITSIZEMOVE_LIVE;
    import dui.window.win32_startup : prepareDuiWin32Host;
    import std.algorithm : max;

    pragma(lib, "user32");
    pragma(lib, "gdi32");
    pragma(lib, "dwmapi");

    private extern (Windows) nothrow @nogc UINT GetDpiForWindow(HWND);

    private enum UINT WM_DPICHANGED_ = 0x02E0;
    private enum UINT WM_NCMOUSEMOVE_ = 0x00A0;
    private enum UINT WM_NCMOUSELEAVE_ = 0x02A2;
    private enum UINT WM_MOUSELEAVE_ = 0x02A3;
    private enum DWORD TME_LEAVE_ = 0x00000002;
    private enum DWORD TME_NONCLIENT_ = 0x00000010;
    private enum UINT RDW_INVALIDATE_ = 0x0001;
    private enum UINT RDW_NOERASE_ = 0x0020;
    private enum UINT RDW_UPDATENOW_ = 0x0100;
    private enum DWORD DWMWA_WINDOW_CORNER_PREFERENCE_ = 33;
    private enum DWORD DWMWCP_ROUND_ = 2;
    private enum float ConfirmCornerPx = 12f;

    private alias DwmSetAttrFn = extern (Windows) HRESULT function(
        HWND hwnd, DWORD dwAttribute, const(void)* pvAttribute, DWORD cbAttribute) nothrow @nogc;

    private __gshared DwmSetAttrFn gDwmSetAttr;
    private __gshared bool gDwmProbed;
    private __gshared ConfirmDialogPopup gDialog;
    private __gshared bool gLastDialogShown;

    private void ensureDwm() @trusted nothrow
    {
        if (gDwmProbed)
            return;
        gDwmProbed = true;
        auto dwm = LoadLibraryW("dwmapi.dll"w.ptr);
        if (dwm !is null)
            gDwmSetAttr = cast(DwmSetAttrFn) GetProcAddress(dwm, "DwmSetWindowAttribute");
    }

    private final class ConfirmDialogPopup
    {
        HWND hwnd;
        HWND owner;
        DuiApp app;
        DuiWin32DibBackend gdi;
        Win32FramePacer pacer;
        float scale = 1.0f;
        bool buttonHeld;
        bool middleHeld;
        string title;
        string body;
        bool confirm;
        string acceptLabel;
        string cancelLabel;
        bool accepted;
        bool closing;
        bool hasExplicitTheme;
        ThemeTokens explicitTokens;
        bool dark;

        this() @trusted
        {
            initDuiWin32Measure();
            gdi = new DuiWin32DibBackend();
            pacer = new Win32FramePacer();
        }

        Widget buildRoot(ref UiBuilder ui) @safe
        {
            return ConfirmDialogWindowRoot(title, body, confirm, acceptLabel, cancelLabel,
                () @safe { finish(true); },
                () @safe { finish(false); });
        }

        void finish(bool yes) @safe
        {
            accepted = yes;
            requestClose();
        }

        void applyRoundedChrome() @trusted nothrow
        {
            if (hwnd is null)
                return;
            RECT rc;
            GetClientRect(hwnd, &rc);
            const pw = max(1, rc.right - rc.left);
            const ph = max(1, rc.bottom - rc.top);
            const int radius = max(8, cast(int)(ConfirmCornerPx * scale + 0.5f));
            auto rgn = CreateRoundRectRgn(0, 0, pw + 1, ph + 1, radius * 2, radius * 2);
            if (rgn !is null)
                SetWindowRgn(hwnd, rgn, TRUE);
            ensureDwm();
            if (gDwmSetAttr !is null)
            {
                DWORD pref = DWMWCP_ROUND_;
                gDwmSetAttr(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE_, &pref, DWORD.sizeof);
            }
            syncHelperWindowFrame(cast(void*) hwnd, app.theme);
        }

        bool open(HWND parent) @trusted
        {
            owner = parent;
            auto hInst = GetModuleHandleW(null);
            const clsName = "DlangSupplementalDuiConfirmWindow"w;
            WNDCLASSW wc;
            wc.lpfnWndProc = &confirmWndProc;
            wc.hInstance = hInst;
            wc.lpszClassName = clsName.ptr;
            wc.hCursor = LoadCursorW(null, IDC_ARROW);
            wc.style = CS_HREDRAW | CS_VREDRAW;
            RegisterClassW(&wc);

            int px = cast(int) ConfirmDialogLogicalW;
            int py = confirmDialogLogicalHeight(body);
            hwnd = CreateWindowExW(
                WS_EX_TOOLWINDOW,
                clsName.ptr,
                "Confirm"w.ptr,
                WS_POPUP | WS_CLIPCHILDREN,
                CW_USEDEFAULT, CW_USEDEFAULT, px, py,
                owner, null, hInst, null);
            if (hwnd is null)
                return false;

            const dpi = GetDpiForWindow(hwnd);
            scale = dpi > 0 ? cast(float) dpi / 96.0f : 1.0f;
            setDuiWin32MeasureScale(scale);
            px = cast(int)(ConfirmDialogLogicalW * scale + 0.5f);
            py = cast(int)(confirmDialogLogicalHeight(body) * scale + 0.5f);

            int x = 80, y = 80;
            if (owner !is null)
            {
                RECT pr;
                GetWindowRect(owner, &pr);
                x = pr.left + ((pr.right - pr.left) - px) / 2;
                y = pr.top + ((pr.bottom - pr.top) - py) / 2;
            }
            else
            {
                RECT wa;
                SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0);
                x = wa.left + ((wa.right - wa.left) - px) / 2;
                y = wa.top + ((wa.bottom - wa.top) - py) / 2;
            }
            SetWindowPos(hwnd, HWND_TOP, x, y, px, py, SWP_SHOWWINDOW);

            prepareDuiWin32Host(app);
            ThemeTokens inheritedTokens;
            ThemeMode inheritedMode;
            if (hasExplicitTheme)
            {
                app.theme.setTokens(explicitTokens, dark ? ThemeMode.dark : ThemeMode.light, 0f);
            }
            else
            {
                app.followParentTheme();
                if (tryGetActiveTheme(inheritedTokens, inheritedMode))
                {
                    dark = (inheritedMode == ThemeMode.dark);
                    app.theme.setTokens(inheritedTokens, inheritedMode, 0f);
                }
                else
                {
                    app.theme.reset(dark ? ThemeMode.dark : ThemeMode.light);
                }
            }
            app.init((ref UiBuilder ui) @safe => buildRoot(ui), gdi);
            if (!hasExplicitTheme)
                registerParentThemeFollower(cast(void*) hwnd);
            RECT cr;
            GetClientRect(hwnd, &cr);
            app.dew.syncFromFramebuffer(max(1, cr.right - cr.left), max(1, cr.bottom - cr.top),
                ScaleFactor.uniform(scale));
            app.dew.backend = gdi;
            gdi.clearColor = app.theme.targetTokens().colors.windowBackground;
            applyRoundedChrome();
            pacer.attach(cast(void*) hwnd);
            ShowWindow(hwnd, SW_SHOWNORMAL);
            UpdateWindow(hwnd);
            SetForegroundWindow(hwnd);
            beginAttentionChild(cast(void*) owner, cast(void*) hwnd);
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

        void trackMouseLeave(bool nonClient) @trusted nothrow
        {
            if (hwnd is null)
                return;
            TRACKMOUSEEVENT tme;
            tme.cbSize = TRACKMOUSEEVENT.sizeof;
            tme.dwFlags = TME_LEAVE_ | (nonClient ? TME_NONCLIENT_ : 0);
            tme.hwndTrack = hwnd;
            TrackMouseEvent(&tme);
        }

        void clearHoverAndPaint() @trusted
        {
            app.clearHover();
            syncPacer();
            invalidate();
        }

        void pointerAtClient(float physX, float physY, bool pressed) @trusted
        {
            const s = scale > 0f ? scale : 1f;
            app.pointer(mouseMove(physX / s, physY / s, pressed,
                middleHeld ? PointerButton.Middle : PointerButton.Left));
            syncPacer();
            invalidate();
        }

        void requestClose() @trusted nothrow
        {
            if (hwnd !is null)
                PostMessageW(hwnd, WM_CLOSE, 0, 0);
        }

        LRESULT handle(UINT msg, WPARAM wp, LPARAM lp) @trusted
        {
            switch (msg)
            {
            case WM_ACTIVATE:
                noteAttentionChildActivate(cast(void*) hwnd, wp != WA_INACTIVE);
                break;
            case WM_ERASEBKGND:
                return 1;
            case WM_PAINT:
                {
                    PAINTSTRUCT ps;
                    auto dc = BeginPaint(hwnd, &ps);
                    scope (exit) EndPaint(hwnd, &ps);
                    syncHelperWindowFrame(cast(void*) hwnd, app.theme);
                    gdi.clearColor = app.theme.current.colors.windowBackground;
                    gdi.target = dc;
                    app.frame(0);
                    gdi.target = null;
                }
                return 0;
            case WM_SIZE:
                if (wp != SIZE_MINIMIZED)
                {
                    RECT rc;
                    GetClientRect(hwnd, &rc);
                    applyDuiWin32ClientResize(app, max(1, rc.right - rc.left), max(1, rc.bottom - rc.top), scale);
                    applyRoundedChrome();
                    RedrawWindow(hwnd, null, null, RDW_INVALIDATE_ | RDW_UPDATENOW_ | RDW_NOERASE_);
                }
                return 0;
            case WM_DPICHANGED_:
                scale = HIWORD(wp) / 96.0f;
                setDuiWin32MeasureScale(scale);
                invalidate();
                return 0;
            case WM_NCHITTEST:
                {
                    POINT pt = POINT(cast(short)(lp & 0xFFFF), cast(short)((lp >> 16) & 0xFFFF));
                    ScreenToClient(hwnd, &pt);
                    const s = scale > 0f ? scale : 1f;
                    const role = hitTestWindowRole(app.dew.ui.store, app.dew.root,
                        pt.x / s, pt.y / s);
                    if (role == HitTestRole.caption)
                        return HTCAPTION;
                    return HTCLIENT;
                }
            case WM_NCMOUSEMOVE_:
                {
                    trackMouseLeave(true);
                    POINT pt = POINT(cast(short)(lp & 0xFFFF), cast(short)((lp >> 16) & 0xFFFF));
                    ScreenToClient(hwnd, &pt);
                    const s = scale > 0f ? scale : 1f;
                    const role = hitTestWindowRole(app.dew.ui.store, app.dew.root,
                        pt.x / s, pt.y / s);
                    if (role == HitTestRole.caption)
                    {
                        if (app.hoveredNode.valid || app.pressedNode.valid)
                            clearHoverAndPaint();
                    }
                    else
                        pointerAtClient(pt.x, pt.y, buttonHeld || middleHeld);
                }
                return 0;
            case WM_NCMOUSELEAVE_:
            case WM_MOUSELEAVE_:
                clearHoverAndPaint();
                return 0;
            case WM_MOUSEMOVE:
                trackMouseLeave(false);
                pointerAtClient(cast(short) LOWORD(lp), cast(short) HIWORD(lp),
                    buttonHeld || middleHeld);
                return 0;
            case WM_LBUTTONDOWN:
                SetCapture(hwnd);
                buttonHeld = true;
                app.pointer(mouseDown(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale));
                syncPacer();
                invalidate();
                return 0;
            case WM_LBUTTONUP:
                ReleaseCapture();
                buttonHeld = false;
                app.pointer(mouseUp(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale));
                syncPacer();
                invalidate();
                return 0;
            case WM_MBUTTONDOWN:
                SetCapture(hwnd);
                middleHeld = true;
                app.pointer(mouseDown(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale,
                    PointerButton.Middle));
                syncPacer();
                invalidate();
                return 0;
            case WM_MBUTTONUP:
                if (!buttonHeld)
                    ReleaseCapture();
                middleHeld = false;
                app.pointer(mouseUp(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale,
                    PointerButton.Middle));
                syncPacer();
                invalidate();
                return 0;
            case WM_SETCURSOR:
                if (LOWORD(lp) == HTCLIENT)
                {
                    POINT pt;
                    GetCursorPos(&pt);
                    ScreenToClient(hwnd, &pt);
                    const cs = app.hoveredCursor(pt.x / scale, pt.y / scale);
                    LPCWSTR cur = IDC_ARROW;
                    switch (cs)
                    {
                    case CursorShape.Pointer: cur = IDC_HAND; break;
                    case CursorShape.IBeam: cur = IDC_IBEAM; break;
                    case CursorShape.ScrollNS: cur = IDC_SIZENS; break;
                    case CursorShape.ScrollN: cur = IDC_SIZENS; break;
                    case CursorShape.ScrollS: cur = IDC_SIZENS; break;
                    default: cur = IDC_ARROW; break;
                    }
                    SetCursor(LoadCursorW(null, cur));
                    return 1;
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
                if (gdi !is null)
                    gdi.trim();
                invalidate();
                break;
            case WM_KEYDOWN:
                if (wp == VK_ESCAPE)
                {
                    finish(false);
                    return 0;
                }
                if (wp == VK_RETURN)
                {
                    finish(true);
                    return 0;
                }
                break;
            case WM_CLOSE:
                closing = true;
                DestroyWindow(hwnd);
                return 0;
            case WM_DESTROY:
                endAttentionChild();
                unregisterParentThemeFollower(cast(void*) hwnd);
                if (pacer !is null)
                    pacer.stop();
                hwnd = null;
                gdi.shutdown();
                if (gDialog is this)
                    gDialog = null;
                return 0;
            default:
                break;
            }
            return DefWindowProcW(hwnd, msg, wp, lp);
        }
    }

    private extern (Windows) LRESULT confirmWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        try
        {
            if (gDialog !is null && (gDialog.hwnd is hwnd || gDialog.hwnd is null))
            {
                if (gDialog.hwnd is null)
                    gDialog.hwnd = hwnd;
                return gDialog.handle(msg, wp, lp);
            }
        }
        catch (Exception)
        {
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    private bool runModal(HWND owner) @trusted
    {
        const bool ownerWasEnabled = owner !is null && IsWindowEnabled(owner) != 0;
        if (owner !is null)
        {
            EnableWindow(owner, FALSE);
            InvalidateRect(owner, null, FALSE);
            UpdateWindow(owner);
        }
        while (gDialog !is null && gDialog.hwnd !is null)
        {
            MSG msg;
            const got = GetMessageW(&msg, null, 0, 0);
            if (got == 0)
            {
                PostQuitMessage(cast(int) msg.wParam);
                break;
            }
            if (got == -1)
                break;
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        if (owner !is null && ownerWasEnabled)
        {
            EnableWindow(owner, TRUE);
            SetForegroundWindow(owner);
            InvalidateRect(owner, null, FALSE);
        }
        return gDialog is null;
    }

    private bool showDialog(void* parentHwnd, string title, string body, bool confirm,
        string acceptLabel, string cancelLabel, const(ThemeTokens)* themeTokens, bool dark) @trusted
    {
        gLastDialogShown = false;
        if (gDialog !is null)
            return false;
        auto popup = new ConfirmDialogPopup();
        popup.title = title;
        popup.body = body;
        popup.confirm = confirm;
        popup.acceptLabel = acceptLabel;
        popup.cancelLabel = cancelLabel;
        popup.dark = dark;
        if (themeTokens !is null)
        {
            popup.hasExplicitTheme = true;
            popup.explicitTokens = *themeTokens;
        }
        gDialog = popup;
        HWND parent = parentHwnd is null ? GetActiveWindow() : cast(HWND) parentHwnd;
        if (!popup.open(parent))
        {
            gDialog = null;
            return false;
        }
        gLastDialogShown = true;
        runModal(parent);
        return popup.accepted;
    }

    /// Blocking Yes/No confirmation window. Returns true when the person accepts.
    bool showConfirmWindow(void* parentHwnd, string title, string body,
        string confirmLabel = "Yes", string cancelLabel = "No",
        const(ThemeTokens)* themeTokens = null, bool dark = false) @trusted
    {
        return showDialog(parentHwnd, title, body, true, confirmLabel, cancelLabel, themeTokens, dark);
    }

    /// Blocking OK message window.
    void showMessageWindow(void* parentHwnd, string title, string body,
        string okLabel = "OK", const(ThemeTokens)* themeTokens = null, bool dark = false) @trusted
    {
        showDialog(parentHwnd, title, body, false, okLabel, null, themeTokens, dark);
    }

    bool isConfirmWindowOpen() @trusted nothrow
    {
        return gDialog !is null && gDialog.hwnd !is null;
    }

    /// True when the last `showConfirmWindow` / `showMessageWindow` actually opened a window.
    bool confirmDialogWasShown() @trusted nothrow
    {
        return gLastDialogShown;
    }
}
else
{
    import dui.theme : ThemeTokens;

    bool showConfirmWindow(void* parentHwnd, string title, string body,
        string confirmLabel = "Yes", string cancelLabel = "No",
        const(ThemeTokens)* themeTokens = null, bool dark = false) @trusted
    {
        return false;
    }

    void showMessageWindow(void* parentHwnd, string title, string body,
        string okLabel = "OK", const(ThemeTokens)* themeTokens = null, bool dark = false) @trusted
    {
    }

    bool isConfirmWindowOpen() @safe nothrow
    {
        return false;
    }

    bool confirmDialogWasShown() @safe nothrow
    {
        return false;
    }
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dew.event : mouseDown, mouseUp;
    import dew.probe : findNodeByAnchor;
    import dui.app : DuiApp;

    int accepts;
    int cancels;
    DuiApp app;
    app.init((ref UiBuilder ui) @safe => ConfirmDialogWindowRoot(
            "Install DevHome", "Install DevHome for this user?", true, "Yes", "No",
            () @safe { accepts++; }, () @safe { cancels++; }),
        new SoftwareBackend(440, 220));
    app.dew.resize(440, 220);
    app.frame();

    auto accept = findNodeByAnchor(app.dew.ui.store, app.dew.root, "confirm-dialog.accept");
    auto cancel = findNodeByAnchor(app.dew.ui.store, app.dew.root, "confirm-dialog.cancel");
    auto closeBtn = findNodeByAnchor(app.dew.ui.store, app.dew.root, "confirm-dialog.close");
    assert(accept.valid && cancel.valid && closeBtn.valid);

    const n = app.dew.ui.store[accept];
    const cx = n.x + n.w * 0.5f;
    const cy = n.y + n.h * 0.5f;
    app.pointerAndFrame(mouseDown(cx, cy));
    app.pointerAndFrame(mouseUp(cx, cy));
    assert(accepts == 1 && cancels == 0);

    const c = app.dew.ui.store[cancel];
    app.pointerAndFrame(mouseDown(c.x + c.w * 0.5f, c.y + c.h * 0.5f));
    app.pointerAndFrame(mouseUp(c.x + c.w * 0.5f, c.y + c.h * 0.5f));
    assert(cancels == 1);

    assert(confirmDialogLogicalHeight("short") >= ConfirmDialogMinH);
    assert(confirmDialogLogicalHeight("a\nb\nc\nd\ne\nf\ng\nh\ni\nj\nk\nl\nm\nn") <= ConfirmDialogMaxH);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dew.probe : findNodeByAnchor;
    import dui.app : DuiApp;

    DuiApp app;
    app.init((ref UiBuilder ui) @safe => ConfirmDialogWindowRoot(
            "Saved", "Settings were saved.", false, "OK", null, null, null),
        new SoftwareBackend(440, 196));
    app.dew.resize(440, 196);
    app.frame();
    assert(findNodeByAnchor(app.dew.ui.store, app.dew.root, "confirm-dialog.accept").valid);
    assert(!findNodeByAnchor(app.dew.ui.store, app.dew.root, "confirm-dialog.cancel").valid);
}
