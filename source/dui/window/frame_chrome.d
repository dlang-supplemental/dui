/// Native OS window frame chrome sync (Windows DWM dark mode, caption, border, and title text colors).
module dui.window.frame_chrome;

import dew.display_list : ColorRgba;
import dui.theme : ThemeColors, ThemeController, ThemeMode;

/// Convert `ColorRgba` to Win32 `COLORREF` (`0x00BBGGRR`).
uint colorRefBgr(ColorRgba c) @safe @nogc pure nothrow
{
    return cast(uint) c.r | (cast(uint) c.g << 8) | (cast(uint) c.b << 16);
}

/// Win32 style for an in-process helper window: popup, resizable, no OS caption.
enum uint HelperWindowPopupStyle = 0x8000_0000 | 0x0004_0000 | 0x0008_0000 | 0x0200_0000;

/// Title bar integration mode for DUI desktop windows.
/// On Windows 10/11, `extendedSeamless` extends client rendering to `y = 0` via
/// `WM_NCCALCSIZE` + `DwmExtendFrameIntoClientArea(0,0,1,0)` so top gradients, tall
/// icons, and custom controls blend seamlessly across the caption while preserving
/// real OS rounded corners, drop shadow, Aero Snap, system menu, and Win11 Snap
/// Layouts (via `HTMAXBUTTON`). Note: DWM does not auto-paint native min/max/close
/// glyphs over an extended top client frame, so hosts pair it with `WindowCaptionButtons`.
/// On platforms without extended-frame support, hosts fall back to `standardNative`.
enum TitleBarMode : ubyte
{
    standardNative,
    extendedSeamless,
}

/// Geometry options for a seamless extended title bar.
struct ExtendedTitleBarConfig
{
    TitleBarMode mode = TitleBarMode.standardNative;
    float heightPx = 46f;
    float captionButtonsWidthPx = 138f; // 3 * 46px exact Win11 caption button cluster
    float topResizeBorderPx = 6f;
}

version (Windows)
{
    import core.sys.windows.windows : BOOL, DWORD, FALSE, GetClientRect, GetSystemMetrics,
        GetWindowRect, GetProcAddress, HMODULE, HRESULT, HWND, IsZoomed, LPARAM, LRESULT,
        LoadLibraryW, NCCALCSIZE_PARAMS, POINT, RECT, ScreenToClient, SetWindowPos,
        SM_CXFRAME, SM_CYFRAME, SWP_FRAMECHANGED, SWP_NOACTIVATE,
        SWP_NOMOVE, SWP_NOSIZE, SWP_NOZORDER, TRUE, WPARAM,
        HTBOTTOM, HTBOTTOMLEFT, HTBOTTOMRIGHT, HTCAPTION, HTCLIENT, HTCLOSE,
        HTLEFT, HTMAXBUTTON, HTMINBUTTON, HTRIGHT, HTTOP, HTTOPLEFT, HTTOPRIGHT;

    private struct DwmMargins { int cxLeftWidth, cxRightWidth, cyTopHeight, cyBottomHeight; }
    private alias DwmSetAttrFn = extern (Windows) HRESULT function(
        HWND hwnd, DWORD dwAttribute, const(void)* pvAttribute, DWORD cbAttribute) nothrow @nogc;
    private alias DwmExtendFn = extern (Windows) HRESULT function(HWND, const(DwmMargins)*) nothrow @nogc;

    private __gshared bool gDwmProbed;
    private __gshared DwmSetAttrFn gDwmSetAttr;
    private __gshared DwmExtendFn gDwmExtend;

    private void ensureDwm() @trusted nothrow
    {
        if (gDwmProbed)
            return;
        gDwmProbed = true;
        HMODULE dwm = LoadLibraryW("dwmapi.dll"w.ptr);
        if (dwm !is null)
        {
            gDwmSetAttr = cast(DwmSetAttrFn) GetProcAddress(dwm, "DwmSetWindowAttribute");
            gDwmExtend = cast(DwmExtendFn) GetProcAddress(dwm, "DwmExtendFrameIntoClientArea");
        }
    }
}

/// Synchronize the native window frame (title bar, outer border, caption text) with the active theme.
/// On Windows, applies DWM attributes (`DWMWA_USE_IMMERSIVE_DARK_MODE`, `DWMWA_CAPTION_COLOR`,
/// `DWMWA_BORDER_COLOR`, `DWMWA_TEXT_COLOR`) and triggers a non-client frame refresh.
bool syncNativeWindowFrame(void* nativeWindowHandle, ThemeMode mode, const ref ThemeColors colors) @trusted nothrow
{
    if (nativeWindowHandle is null)
        return false;

    version (Windows)
    {
        ensureDwm();
        if (gDwmSetAttr is null)
            return false;

        HWND hwnd = cast(HWND) nativeWindowHandle;

        // DWMWA_USE_IMMERSIVE_DARK_MODE (20 on Win10 20H1+/Win11, 19 on Win10 1903-1909).
        enum DWORD DWMWA_USE_IMMERSIVE_DARK_MODE_OLD = 19;
        enum DWORD DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
        enum DWORD DWMWA_WINDOW_CORNER_PREFERENCE = 33;
        enum DWORD DWMWA_BORDER_COLOR = 34;
        enum DWORD DWMWA_CAPTION_COLOR = 35;
        enum DWORD DWMWA_TEXT_COLOR = 36;
        enum DWORD DWMWCP_ROUND = 2;

        BOOL dark = (mode == ThemeMode.dark) ? TRUE : FALSE;
        if (gDwmSetAttr(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, BOOL.sizeof) != 0)
            gDwmSetAttr(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE_OLD, &dark, BOOL.sizeof);

        // Win11 (build 22000+) rounded corners + caption synced to toolbarBackground (seamless chrome).
        DWORD corner = DWMWCP_ROUND;
        gDwmSetAttr(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, DWORD.sizeof);

        DWORD cap = colorRefBgr(colors.toolbarBackground);
        gDwmSetAttr(hwnd, DWMWA_CAPTION_COLOR, &cap, DWORD.sizeof);

        DWORD border = colorRefBgr(colors.controlBorder);
        gDwmSetAttr(hwnd, DWMWA_BORDER_COLOR, &border, DWORD.sizeof);

        DWORD text = colorRefBgr(colors.label);
        gDwmSetAttr(hwnd, DWMWA_TEXT_COLOR, &text, DWORD.sizeof);

        SetWindowPos(hwnd, null, 0, 0, 0, 0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
        return true;
    }
    else
    {
        return false;
    }
}

/// Apply a Windows 11 system backdrop material (`Solid`, `Mica`, `Mica Alt`, `Acrylic`, `Glass`)
/// with graceful fallback on older builds (`DWMWA_SYSTEMBACKDROP_TYPE` + `DwmExtendFrameIntoClientArea`).
bool applyWindowBackdrop(void* nativeWindowHandle, int materialId, ThemeMode mode,
    const ref ThemeColors solidColors) @trusted nothrow
{
    if (nativeWindowHandle is null)
        return false;

    version (Windows)
    {
        import dui.window.backdrop : BackdropMaterial, detectHostBackdropCapabilities, resolveEffectiveBackdrop;
        ensureDwm();
        if (gDwmSetAttr is null)
            return false;

        HWND hwnd = cast(HWND) nativeWindowHandle;
        const caps = detectHostBackdropCapabilities();
        const req = cast(BackdropMaterial) materialId;
        const eff = resolveEffectiveBackdrop(req, caps);

        enum DWORD DWMWA_USE_IMMERSIVE_DARK_MODE_OLD = 19;
        enum DWORD DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
        enum DWORD DWMWA_WINDOW_CORNER_PREFERENCE = 33;
        enum DWORD DWMWA_BORDER_COLOR = 34;
        enum DWORD DWMWA_CAPTION_COLOR = 35;
        enum DWORD DWMWA_TEXT_COLOR = 36;
        enum DWORD DWMWA_SYSTEMBACKDROP_TYPE = 38;
        enum DWORD DWMWA_COLOR_NONE = 0xFFFFFFFE;
        enum DWORD DWMWCP_ROUND = 2;
        enum DWORD DWMSBT_NONE = 1;
        enum DWORD DWMSBT_MAINWINDOW = 2;     // Mica
        enum DWORD DWMSBT_TRANSIENTWINDOW = 3; // Acrylic
        enum DWORD DWMSBT_TABBEDWINDOW = 4;    // Mica Alt

        DWORD sbt = DWMSBT_NONE;
        DwmMargins mg = DwmMargins(0, 0, 0, 0);
        final switch (eff)
        {
        case BackdropMaterial.solid:
            sbt = DWMSBT_NONE;
            mg = DwmMargins(0, 0, 0, 0);
            break;
        case BackdropMaterial.mica:
            sbt = DWMSBT_MAINWINDOW;
            mg = DwmMargins(-1, -1, -1, -1);
            break;
        case BackdropMaterial.micaAlt:
            sbt = DWMSBT_TABBEDWINDOW;
            mg = DwmMargins(-1, -1, -1, -1);
            break;
        case BackdropMaterial.acrylic:
        case BackdropMaterial.glass:
            sbt = DWMSBT_TRANSIENTWINDOW;
            mg = DwmMargins(-1, -1, -1, -1);
            break;
        }

        if (gDwmExtend !is null)
            gDwmExtend(hwnd, &mg);

        BOOL dark = (mode == ThemeMode.dark) ? TRUE : FALSE;
        if (gDwmSetAttr(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, BOOL.sizeof) != 0)
            gDwmSetAttr(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE_OLD, &dark, BOOL.sizeof);

        DWORD corner = DWMWCP_ROUND;
        gDwmSetAttr(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, DWORD.sizeof);

        DWORD border = colorRefBgr(solidColors.controlBorder);
        gDwmSetAttr(hwnd, DWMWA_BORDER_COLOR, &border, DWORD.sizeof);

        DWORD text = colorRefBgr(solidColors.label);
        gDwmSetAttr(hwnd, DWMWA_TEXT_COLOR, &text, DWORD.sizeof);

        if (caps.osBuild >= 22621)
        {
            gDwmSetAttr(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, &sbt, DWORD.sizeof);
            DWORD cap = (eff == BackdropMaterial.solid) ? colorRefBgr(solidColors.toolbarBackground) : DWMWA_COLOR_NONE;
            gDwmSetAttr(hwnd, DWMWA_CAPTION_COLOR, &cap, DWORD.sizeof);
        }
        else if (eff == BackdropMaterial.solid)
        {
            DWORD cap = colorRefBgr(solidColors.toolbarBackground);
            gDwmSetAttr(hwnd, DWMWA_CAPTION_COLOR, &cap, DWORD.sizeof);
        }

        SetWindowPos(hwnd, null, 0, 0, 0, 0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
        return true;
    }
    else
    {
        return false;
    }
}

/// Resolve the destination frame colors for `theme` (never stale pre-transition colors at `t = 0`).
ThemeColors resolvedFrameColors(const ref ThemeController theme) @safe @nogc pure nothrow
{
    return theme.targetTokens().colors;
}

/// Convenience overload reading mode and target semantic colors directly from `ThemeController`.
bool syncNativeWindowFrame(void* nativeWindowHandle, const ref ThemeController theme) @trusted nothrow
{
    const colors = resolvedFrameColors(theme);
    return syncNativeWindowFrame(nativeWindowHandle, theme.mode, colors);
}

/// Sync an in-process helper window: dark-mode DWM attributes and a dark-grey
/// border distinct from the window background. The host paints its own caption.
bool syncHelperWindowFrame(void* nativeWindowHandle, ThemeMode mode, const ref ThemeColors colors) @trusted nothrow
{
    import dui.theme : helperWindowFrameColor;
    if (!syncNativeWindowFrame(nativeWindowHandle, mode, colors))
        return false;

    version (Windows)
    {
        ensureDwm();
        if (gDwmSetAttr is null)
            return false;
        HWND hwnd = cast(HWND) nativeWindowHandle;
        enum DWORD DWMWA_BORDER_COLOR = 34;
        DWORD border = colorRefBgr(helperWindowFrameColor(colors));
        gDwmSetAttr(hwnd, DWMWA_BORDER_COLOR, &border, DWORD.sizeof);
        SetWindowPos(hwnd, null, 0, 0, 0, 0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
        return true;
    }
    else
    {
        return true;
    }
}

/// Convenience overload for helper windows.
bool syncHelperWindowFrame(void* nativeWindowHandle, const ref ThemeController theme) @trusted nothrow
{
    const colors = resolvedFrameColors(theme);
    return syncHelperWindowFrame(nativeWindowHandle, theme.mode, colors);
}

unittest
{
    import dui.theme : Theme;

    assert(colorRefBgr(ColorRgba.rgb(0x12, 0x34, 0x56)) == 0x00563412);
    assert(!syncNativeWindowFrame(null, ThemeMode.dark, Theme.dark().tokens.colors));

    // Regression: calling syncNativeWindowFrame immediately after setMode() must resolve
    // the NEW target mode's colors, never the stale pre-transition current colors at t = 0.
    ThemeController ctrl;
    ctrl.reset(ThemeMode.light);
    assert(resolvedFrameColors(ctrl).windowBackground == Theme.light().tokens.colors.windowBackground);

    ctrl.setMode(ThemeMode.dark);
    assert(ctrl.animating);
    assert(ctrl.current.colors.windowBackground.r > 200);
    assert(resolvedFrameColors(ctrl).windowBackground == Theme.dark().tokens.colors.windowBackground);
    assert(resolvedFrameColors(ctrl).windowBackground.r < 40);
    assert(resolvedFrameColors(ctrl).label == Theme.dark().tokens.colors.label);

    ctrl.tick(300f);
    assert(!ctrl.animating);
    ctrl.setMode(ThemeMode.light);
    assert(ctrl.animating);
    assert(ctrl.current.colors.windowBackground.r < 40);
    assert(resolvedFrameColors(ctrl).windowBackground == Theme.light().tokens.colors.windowBackground);
    assert(resolvedFrameColors(ctrl).windowBackground.r > 200);
    assert(resolvedFrameColors(ctrl).label == Theme.light().tokens.colors.label);
    ThemeController helperCtrl;
    helperCtrl.reset(ThemeMode.dark);
    assert(!syncHelperWindowFrame(null, helperCtrl));
}

/// Extend DWM's 1px top frame glass border into the client area so a seamless custom
/// title bar retains native Windows 11 rounded corners and drop shadow.
bool applyExtendedTitleBarFrame(void* nativeWindowHandle) @trusted nothrow
{
    if (nativeWindowHandle is null)
        return false;
    version (Windows)
    {
        ensureDwm();
        if (gDwmExtend is null)
            return false;
        HWND hwnd = cast(HWND) nativeWindowHandle;
        DwmMargins mg = DwmMargins(0, 0, 1, 0);
        gDwmExtend(hwnd, &mg);
        if (gDwmSetAttr !is null)
        {
            enum DWORD DWMWA_WINDOW_CORNER_PREFERENCE = 33;
            enum DWORD DWMWCP_ROUND = 2;
            DWORD corner = DWMWCP_ROUND;
            gDwmSetAttr(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, DWORD.sizeof);
        }
        SetWindowPos(hwnd, null, 0, 0, 0, 0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
        return true;
    }
    else
    {
        return false;
    }
}

version (Windows)
{
    /// Handle `WM_NCCALCSIZE` for a seamless extended title bar. Keeps `top` at the window
    /// edge so client content starts at `y = 0`, while preserving native resize borders and
    /// compensating for Windows's maximized-window overhang.
    LRESULT handleExtendedTitleBarNcCalcSize(HWND hwnd, WPARAM wParam, LPARAM lParam) @trusted nothrow
    {
        if (wParam == 0)
            return 0;
        auto params = cast(NCCALCSIZE_PARAMS*) lParam;
        if (params is null)
            return 0;
        enum int SM_CXPADDEDBORDER_ = 92;
        const int padX = GetSystemMetrics(SM_CXFRAME) + GetSystemMetrics(SM_CXPADDEDBORDER_);
        const int padY = GetSystemMetrics(SM_CYFRAME) + GetSystemMetrics(SM_CXPADDEDBORDER_);
        if (IsZoomed(hwnd))
        {
            params.rgrc[0].left += padX;
            params.rgrc[0].right -= padX;
            params.rgrc[0].top += padY;
            params.rgrc[0].bottom -= padY;
        }
        else
        {
            params.rgrc[0].left += padX;
            params.rgrc[0].right -= padX;
            params.rgrc[0].bottom -= padY;
        }
        return 0;
    }

    /// Perform non-client hit-testing for a seamless extended title bar host, returning
    /// native resize border hits, `HTCAPTION` for dragging, and `HTMINBUTTON` / `HTMAXBUTTON`
    /// (enabling Windows 11 Snap Layouts!) / `HTCLOSE` when over caption buttons.
    /// Pass `isOverInteractiveControl = true` when the pointer is over a normal client widget
    /// inside the title bar (such as Search or `+ New Email`).
    LRESULT hitTestExtendedTitleBar(HWND hwnd, int screenX, int screenY, float scale,
        float barHeightLogical, bool isOverInteractiveControl,
        float captionBtnW = 46f, float captionBtnH = 32f,
        float resizeBorderPx = 6f) @trusted nothrow
    {
        RECT wr;
        GetWindowRect(hwnd, &wr);
        const int bw = cast(int)(resizeBorderPx * (scale > 0f ? scale : 1f) + 0.5f);
        if (!IsZoomed(hwnd))
        {
            const bool onL = screenX < wr.left + bw;
            const bool onR = screenX >= wr.right - bw;
            const bool onT = screenY < wr.top + bw;
            const bool onB = screenY >= wr.bottom - bw;
            if (onT && onL) return HTTOPLEFT;
            if (onT && onR) return HTTOPRIGHT;
            if (onB && onL) return HTBOTTOMLEFT;
            if (onB && onR) return HTBOTTOMRIGHT;
            if (onT) return HTTOP;
            if (onB) return HTBOTTOM;
            if (onL) return HTLEFT;
            if (onR) return HTRIGHT;
        }
        POINT pt = POINT(screenX, screenY);
        ScreenToClient(hwnd, &pt);
        RECT cr;
        GetClientRect(hwnd, &cr);
        const float lx = pt.x / (scale > 0f ? scale : 1f);
        const float ly = pt.y / (scale > 0f ? scale : 1f);
        const float cw = (cr.right - cr.left) / (scale > 0f ? scale : 1f);

        if (ly >= 0f && ly < captionBtnH && lx >= cw - captionBtnW * 3f && lx <= cw)
        {
            const float rel = lx - (cw - captionBtnW * 3f);
            if (rel < captionBtnW) return HTMINBUTTON;
            if (rel < captionBtnW * 2f) return HTMAXBUTTON;
            return HTCLOSE;
        }
        if (ly >= 0f && ly < barHeightLogical && !isOverInteractiveControl)
            return HTCAPTION;
        return HTCLIENT;
    }

    /// Hit-test a popup helper window: resize edges, then caption drag, else client.
    LRESULT hitTestHelperWindow(HWND hwnd, int screenX, int screenY, float scale,
        bool overCaption, float resizeBorderPx = 6f) @trusted nothrow
    {
        RECT wr;
        GetWindowRect(hwnd, &wr);
        const int bw = cast(int)(resizeBorderPx * (scale > 0f ? scale : 1f) + 0.5f);
        if (!IsZoomed(hwnd))
        {
            const bool onL = screenX < wr.left + bw;
            const bool onR = screenX >= wr.right - bw;
            const bool onT = screenY < wr.top + bw;
            const bool onB = screenY >= wr.bottom - bw;
            if (onT && onL) return HTTOPLEFT;
            if (onT && onR) return HTTOPRIGHT;
            if (onB && onL) return HTBOTTOMLEFT;
            if (onB && onR) return HTBOTTOMRIGHT;
            if (onT) return HTTOP;
            if (onB) return HTBOTTOM;
            if (onL) return HTLEFT;
            if (onR) return HTRIGHT;
        }
        if (overCaption)
            return HTCAPTION;
        return HTCLIENT;
    }
}
