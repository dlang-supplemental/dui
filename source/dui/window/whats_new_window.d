/// Decoupled edgeless "What's new" popup window (close only, rounded corners).
/// Created on the caller's UI thread so the host message loop dispatches to it.
module dui.window.whats_new_window;

import dui.whats_new;

version (Windows)
{
    import core.sys.windows.windows;
    import dew;
    import dui.app : DuiApp;
    import dui.theme : ThemeMode, ThemeTokens, tryGetActiveTheme;
    import dui.window.parent_theme : registerParentThemeFollower, unregisterParentThemeFollower;
    import dui.window.attention_child : beginAttentionChild, endAttentionChild, noteAttentionChildActivate;
    import dui.window.font_defaults : loadDuiDefaultFonts, resolveDuiDefaultFontFamily;
    import dui.window.frame_chrome : syncHelperWindowFrame;
    import dui.window.frame_pacer : Win32FramePacer, WM_APP_FRAME_TICK;
    import dui.window.win32_host_backend : DuiWin32DibBackend, initDuiWin32Measure, setDuiWin32MeasureScale;
    import dui.window.win32_live : applyDuiWin32ClientResize, handleDuiWin32BlinkTimer, handleDuiWin32FrameTick,
        syncDuiWin32Pacer, WM_ENTERSIZEMOVE_LIVE, WM_EXITSIZEMOVE_LIVE;
    import dui.window.win32_startup : duiGdiFontQuality, prepareDuiWin32Host;
    import std.algorithm : max, min;
    import std.math : ceil;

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
    private enum int WhatsNewLogicalW = 460;
    private enum int WhatsNewLogicalH = 640;
    private enum float WhatsNewCornerPx = 12f;

    private alias DwmSetAttrFn = extern (Windows) HRESULT function(
        HWND hwnd, DWORD dwAttribute, const(void)* pvAttribute, DWORD cbAttribute) nothrow @nogc;

    private __gshared DwmSetAttrFn gDwmSetAttr;
    private __gshared bool gDwmProbed;
    private __gshared HDC gMeasureDc;
    private __gshared float gMeasureScale = 1.0f;
    private __gshared HFONT[2][257] gFontCache;
    private __gshared FontSmoothingMode gFontSmoothing = FontSmoothingMode.osDefault;
    private __gshared int gFontQuality = 6;
    private __gshared WhatsNewPopup gPopup;

    private void ensureDwm() @trusted nothrow
    {
        if (gDwmProbed)
            return;
        gDwmProbed = true;
        auto dwm = LoadLibraryW("dwmapi.dll"w.ptr);
        if (dwm !is null)
            gDwmSetAttr = cast(DwmSetAttrFn) GetProcAddress(dwm, "DwmSetWindowAttribute");
    }

    private size_t utf8ToUtf16(const(char)[] s, wchar[] outBuf) @trusted @nogc nothrow
    {
        size_t o = 0;
        size_t i = 0;
        while (i < s.length && o < outBuf.length)
        {
            const ubyte b0 = s[i++];
            if (b0 < 0x80)
                outBuf[o++] = b0;
            else if ((b0 & 0xE0) == 0xC0 && i < s.length)
            {
                const ubyte b1 = s[i++];
                outBuf[o++] = cast(wchar)(((b0 & 0x1F) << 6) | (b1 & 0x3F));
            }
            else if ((b0 & 0xF0) == 0xE0 && i + 1 < s.length)
            {
                const ubyte b1 = s[i++];
                const ubyte b2 = s[i++];
                outBuf[o++] = cast(wchar)(((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F));
            }
            else if ((b0 & 0xF8) == 0xF0 && i + 2 < s.length && o + 1 < outBuf.length)
            {
                const ubyte b1 = s[i++];
                const ubyte b2 = s[i++];
                const ubyte b3 = s[i++];
                uint cp = ((b0 & 0x07) << 18) | ((b1 & 0x3F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F);
                cp -= 0x10000;
                outBuf[o++] = cast(wchar)(0xD800 + (cp >> 10));
                outBuf[o++] = cast(wchar)(0xDC00 + (cp & 0x3FF));
            }
        }
        return o;
    }

    private HFONT fontFor(int px, bool bold, const(char)[] fam = null) @trusted @nogc nothrow
    {
        px = max(1, min(256, px));
        const bi = bold ? 1 : 0;
        const defFace = resolveDuiDefaultFontFamily();
        const bool isDefault = !fam.length || fam == defFace;
        if (isDefault && gFontCache[px][bi] !is null)
            return gFontCache[px][bi];
        const int qual = duiGdiFontQuality(gFontSmoothing);
        auto face = isDefault ? defFace : fam;
        wchar[64] wbuf = 0;
        const n = utf8ToUtf16(face, wbuf[0 .. $ - 1]);
        wbuf[n] = 0;
        auto f = CreateFontW(-px, 0, 0, 0, bold ? FW_SEMIBOLD : FW_NORMAL, 0, 0, 0,
            DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, qual,
            DEFAULT_PITCH | FF_SWISS, wbuf.ptr);
        if (isDefault)
            gFontCache[px][bi] = f;
        return f;
    }

    private float measureGdi(const(char)[] text, float fontSize, bool bold, const(char)[] fam) @trusted @nogc nothrow
    {
        if (!text.length || gMeasureDc is null)
            return defaultTextMeasure(text, fontSize, bold);
        const s = gMeasureScale > 0 ? gMeasureScale : 1.0f;
        const physPx = max(1, cast(int)(fontSize * s + 0.5f));
        wchar[2048] buf = void;
        const n = utf8ToUtf16(text, buf[]);
        auto f = fontFor(physPx, bold, fam);
        if (f !is null)
            SelectObject(gMeasureDc, f);
        SIZE sz;
        if (!GetTextExtentPoint32W(gMeasureDc, buf.ptr, cast(int) n, &sz))
            return defaultTextMeasure(text, fontSize, bold);
        return ceil(cast(float) sz.cx / s) + 1.0f;
    }

    private float measureGdi3(const(char)[] text, float fontSize, bool bold) @trusted @nogc nothrow
    {
        return measureGdi(text, fontSize, bold, null);
    }

    private void initGdiMeasure() @trusted
    {
        loadDuiDefaultFonts();
        if (gMeasureDc is null)
            gMeasureDc = CreateCompatibleDC(null);
        setTextMeasure(&measureGdi3);
        setTextMeasureWithFont(&measureGdi);
    }


    private final class WhatsNewPopup
    {
        HWND hwnd;
        HWND owner;
        DuiApp app;
        DuiWin32DibBackend gdi;
        Win32FramePacer pacer;
        float scale = 1.0f;
        bool buttonHeld;
        bool middleHeld;
        string appName;
        string version_;
        WhatsNewRelease[] releases;
        WhatsNewActions actions;
        bool dark;
        bool hasExplicitTheme;
        ThemeTokens explicitTokens;
        bool closing;

        this() @trusted
        {
            initDuiWin32Measure();
            gdi = new DuiWin32DibBackend();
            pacer = new Win32FramePacer();
        }

        Widget buildRoot(ref UiBuilder ui) @safe
        {
            return WhatsNewWindowRoot(appName, version_, releases, actions);
        }

        void applyRoundedChrome() @trusted nothrow
        {
            if (hwnd is null)
                return;
            RECT rc;
            GetClientRect(hwnd, &rc);
            const pw = max(1, rc.right - rc.left);
            const ph = max(1, rc.bottom - rc.top);
            const int radius = max(8, cast(int)(WhatsNewCornerPx * scale + 0.5f));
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
            const clsName = "DlangSupplementalDuiWhatsNewWindow"w;
            WNDCLASSW wc;
            wc.lpfnWndProc = &whatsNewWndProc;
            wc.hInstance = hInst;
            wc.lpszClassName = clsName.ptr;
            wc.hCursor = LoadCursorW(null, IDC_ARROW);
            wc.style = CS_HREDRAW | CS_VREDRAW;
            RegisterClassW(&wc);

            int px = WhatsNewLogicalW;
            int py = WhatsNewLogicalH;
            hwnd = CreateWindowExW(
                WS_EX_TOOLWINDOW,
                clsName.ptr,
                "What's new"w.ptr,
                WS_POPUP | WS_CLIPCHILDREN,
                CW_USEDEFAULT, CW_USEDEFAULT, px, py,
                owner, null, hInst, null);
            if (hwnd is null)
                return false;

            const dpi = GetDpiForWindow(hwnd);
            scale = dpi > 0 ? cast(float) dpi / 96.0f : 1.0f;
            setDuiWin32MeasureScale(scale);
            px = cast(int)(WhatsNewLogicalW * scale + 0.5f);
            py = cast(int)(WhatsNewLogicalH * scale + 0.5f);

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
            case WM_KEYDOWN:
                if (wp == VK_ESCAPE)
                {
                    if (app.scrollbars.isAutoScrolling())
                    {
                        app.scrollbars.cancelAutoScroll();
                        syncPacer();
                        invalidate();
                        return 0;
                    }
                    requestClose();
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
                if (gPopup is this)
                    gPopup = null;
                return 0;
            default:
                break;
            }
            return DefWindowProcW(hwnd, msg, wp, lp);
        }
    }

    private extern (Windows) LRESULT whatsNewWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        try
        {
            if (gPopup !is null && (gPopup.hwnd is hwnd || gPopup.hwnd is null))
            {
                if (gPopup.hwnd is null)
                    gPopup.hwnd = hwnd;
                return gPopup.handle(msg, wp, lp);
            }
        }
        catch (Exception)
        {
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    /// Show the edgeless What's new window. Automatically inherits the parent app's active
    /// theme (including preset & chroma tint) unless `themeTokens` is explicitly supplied.
    bool showWhatsNewWindow(void* parentHwnd, string appName, string version_,
        const(WhatsNewRelease)[] releases, WhatsNewActions actions, bool dark,
        const(ThemeTokens)* themeTokens = null) @trusted
    {
        auto popup = new WhatsNewPopup();
        popup.appName = appName;
        popup.version_ = version_;
        popup.releases = releases.dup;
        popup.dark = dark;
        if (themeTokens !is null)
        {
            popup.hasExplicitTheme = true;
            popup.explicitTokens = *themeTokens;
        }
        popup.actions = actions;
        auto innerClose = actions.onClose;
        popup.actions.onClose = () @safe {
            closeWhatsNewWindow();
            if (innerClose !is null)
                innerClose();
        };
        auto innerSetting = actions.onOpenSetting;
        popup.actions.onOpenSetting = (string target) @safe {
            closeWhatsNewWindow();
            if (innerSetting !is null)
                innerSetting(target);
        };
        auto innerOpenInSettings = actions.onOpenInSettings;
        if (innerOpenInSettings !is null)
        {
            popup.actions.onOpenInSettings = () @safe {
                closeWhatsNewWindow();
                innerOpenInSettings();
            };
        }
        closeWhatsNewWindow();
        gPopup = popup;
        HWND parent = parentHwnd is null ? GetActiveWindow() : cast(HWND) parentHwnd;
        if (!popup.open(parent))
        {
            gPopup = null;
            return false;
        }
        return true;
    }

    void closeWhatsNewWindow() @trusted nothrow
    {
        if (gPopup is null)
            return;
        auto p = gPopup;
        if (p.hwnd !is null)
        {
            DestroyWindow(p.hwnd);
            p.hwnd = null;
        }
        if (gPopup is p)
            gPopup = null;
    }

    bool isWhatsNewWindowOpen() @trusted nothrow
    {
        return gPopup !is null && gPopup.hwnd !is null;
    }
}
else
{
    import dui.theme : ThemeTokens;

    bool showWhatsNewWindow(void* parentHwnd, string appName, string version_,
        const(WhatsNewRelease)[] releases, WhatsNewActions actions, bool dark,
        const(ThemeTokens)* themeTokens = null) @trusted
    {
        return false;
    }

    void closeWhatsNewWindow() @safe nothrow
    {
    }

    bool isWhatsNewWindowOpen() @safe nothrow
    {
        return false;
    }
}
