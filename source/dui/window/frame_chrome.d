/// Native OS window frame chrome sync (Windows DWM dark mode, caption, border, and title text colors).
module dui.window.frame_chrome;

import dew.display_list : ColorRgba;
import dui.theme : ThemeColors, ThemeController, ThemeMode;

/// Convert `ColorRgba` to Win32 `COLORREF` (`0x00BBGGRR`).
uint colorRefBgr(ColorRgba c) @safe @nogc pure nothrow
{
    return cast(uint) c.r | (cast(uint) c.g << 8) | (cast(uint) c.b << 16);
}

version (Windows)
{
    import core.sys.windows.windows : BOOL, DWORD, FALSE, GetProcAddress, HMODULE, HRESULT, HWND,
        LoadLibraryW, SetWindowPos, SWP_FRAMECHANGED, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE,
        SWP_NOZORDER, TRUE;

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
}
