/// Desktop click-through spotlight dim.
///
/// The overlay covers the monitor that holds the focused control, dims that
/// screen except an oval around the control, lets clicks pass through to other
/// apps, and leaves the owning app frozen by its own tour controller.
module dui.window.spotlight_overlay;

import dew : ColorRgba;
import dui.overlays.spotlight : spotlightDimAlpha;

version (Windows)
{
    import core.sys.windows.windows;
    import std.algorithm : max, min;

    pragma(lib, "user32");
    pragma(lib, "gdi32");

    private enum UINT WS_EX_LAYERED_ = 0x00080000;
    private enum UINT WS_EX_TRANSPARENT_ = 0x00000020;
    private enum UINT WS_EX_TOPMOST_ = 0x00000008;
    private enum UINT WS_EX_NOACTIVATE_ = 0x08000000;
    private enum UINT WS_EX_TOOLWINDOW_ = 0x00000080;
    private enum UINT WS_POPUP_ = 0x80000000;
    private enum UINT ULW_ALPHA_ = 0x00000002;
    private enum ubyte AC_SRC_OVER_ = 0x00;
    private enum ubyte AC_SRC_ALPHA_ = 0x01;
    private enum int SW_SHOWNOACTIVATE_ = 4;
    private enum int SM_XVIRTUALSCREEN_ = 76;
    private enum int SM_YVIRTUALSCREEN_ = 77;
    private enum int SM_CXVIRTUALSCREEN_ = 78;
    private enum int SM_CYVIRTUALSCREEN_ = 79;
    private enum int SM_CMONITORS_ = 80;
    private enum DWORD MONITOR_DEFAULTTONEAREST_ = 2;

    private struct MONITORINFO_
    {
        DWORD cbSize;
        RECT rcMonitor;
        RECT rcWork;
        DWORD dwFlags;
    }

    private struct BLENDFUNCTION_
    {
        ubyte BlendOp;
        ubyte BlendFlags;
        ubyte SourceConstantAlpha;
        ubyte AlphaFormat;
    }

    private extern (Windows) nothrow @nogc
    {
        BOOL UpdateLayeredWindow(HWND, HDC, POINT*, SIZE*, HDC, POINT*, COLORREF, BLENDFUNCTION_*, DWORD);
        UINT GetDpiForWindow(HWND);
        HMONITOR MonitorFromWindow(HWND, DWORD);
        HMONITOR MonitorFromPoint(POINT, DWORD);
        BOOL GetMonitorInfoW(HMONITOR, MONITORINFO_*);
    }

    /// Screen rect of the display that holds `focusScreen` when `targetValid`,
    /// otherwise the display that holds `parent`. Falls back to the virtual desktop
    /// only when the monitor query fails.
    bool desktopSpotlightMonitorRect(void* parentHwnd, bool targetValid, int focusScreenX, int focusScreenY,
        out int x, out int y, out int w, out int h) @trusted nothrow
    {
        x = GetSystemMetrics(SM_XVIRTUALSCREEN_);
        y = GetSystemMetrics(SM_YVIRTUALSCREEN_);
        w = max(8, GetSystemMetrics(SM_CXVIRTUALSCREEN_));
        h = max(8, GetSystemMetrics(SM_CYVIRTUALSCREEN_));

        HMONITOR mon = null;
        if (targetValid)
            mon = MonitorFromPoint(POINT(focusScreenX, focusScreenY), MONITOR_DEFAULTTONEAREST_);
        auto parent = cast(HWND) parentHwnd;
        if (mon is null && parent !is null && IsWindow(parent))
            mon = MonitorFromWindow(parent, MONITOR_DEFAULTTONEAREST_);
        if (mon is null)
            return w >= 8 && h >= 8;

        MONITORINFO_ mi;
        mi.cbSize = MONITORINFO_.sizeof;
        if (!GetMonitorInfoW(mon, &mi))
            return w >= 8 && h >= 8;
        x = mi.rcMonitor.left;
        y = mi.rcMonitor.top;
        w = max(8, mi.rcMonitor.right - mi.rcMonitor.left);
        h = max(8, mi.rcMonitor.bottom - mi.rcMonitor.top);
        return true;
    }

    private HWND gHwnd;
    private HWND gParent;
    private HDC gScreenDc;
    private HDC gMemDc;
    private HBITMAP gDib;
    private HGDIOBJ gOldBmp;
    private uint* gBits;
    private int gX, gY, gW, gH;
    private bool gClassRegistered;

    private extern (Windows) LRESULT spotlightWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    private void ensureClass() @trusted nothrow
    {
        if (gClassRegistered)
            return;
        auto hInst = GetModuleHandleW(null);
        WNDCLASSW wc;
        wc.lpfnWndProc = &spotlightWndProc;
        wc.hInstance = hInst;
        wc.lpszClassName = "DuiDesktopSpotlightOverlay"w.ptr;
        RegisterClassW(&wc);
        gClassRegistered = true;
    }

    private void releaseSurface() @trusted nothrow
    {
        if (gMemDc !is null && gOldBmp !is null)
            SelectObject(gMemDc, gOldBmp);
        if (gDib !is null)
            DeleteObject(gDib);
        if (gMemDc !is null)
            DeleteDC(gMemDc);
        if (gScreenDc !is null)
            ReleaseDC(null, gScreenDc);
        gMemDc = null;
        gDib = null;
        gOldBmp = null;
        gBits = null;
        gScreenDc = null;
        gW = 0;
        gH = 0;
    }

    private bool ensureSurface(int x, int y, int w, int h) @trusted nothrow
    {
        if (w < 8 || h < 8)
            return false;
        if (gHwnd is null)
        {
            ensureClass();
            gHwnd = CreateWindowExW(
                WS_EX_LAYERED_ | WS_EX_TRANSPARENT_ | WS_EX_TOPMOST_ | WS_EX_NOACTIVATE_ | WS_EX_TOOLWINDOW_,
                "DuiDesktopSpotlightOverlay"w.ptr,
                ""w.ptr,
                WS_POPUP_,
                x, y, w, h,
                null, null, GetModuleHandleW(null), null);
            if (gHwnd is null)
                return false;
        }
        if (gBits !is null && gW == w && gH == h)
        {
            gX = x;
            gY = y;
            return true;
        }
        releaseSurface();
        gScreenDc = GetDC(null);
        gMemDc = CreateCompatibleDC(gScreenDc);
        BITMAPINFO bi;
        bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
        bi.bmiHeader.biWidth = w;
        bi.bmiHeader.biHeight = -h;
        bi.bmiHeader.biPlanes = 1;
        bi.bmiHeader.biBitCount = 32;
        bi.bmiHeader.biCompression = BI_RGB;
        void* bitsPtr = null;
        gDib = CreateDIBSection(gMemDc, &bi, DIB_RGB_COLORS, &bitsPtr, null, 0);
        if (gDib is null || bitsPtr is null)
        {
            releaseSurface();
            return false;
        }
        gOldBmp = SelectObject(gMemDc, gDib);
        gBits = cast(uint*) bitsPtr;
        gX = x;
        gY = y;
        gW = w;
        gH = h;
        return true;
    }

    private void paintPixels(float cx, float cy, float rx, float ry, ColorRgba dim, ColorRgba outline) @trusted nothrow
    {
        if (gBits is null)
            return;
        const ubyte dimA = dim.a;
        foreach (y; 0 .. gH)
        {
            foreach (x; 0 .. gW)
            {
                const float px = cast(float) x + 0.5f;
                const float py = cast(float) y + 0.5f;
                ubyte a = spotlightDimAlpha(px, py, cx, cy, rx, ry, dimA);
                ubyte r = dim.r;
                ubyte g = dim.g;
                ubyte b = dim.b;
                if (rx > 1f && ry > 1f)
                {
                    const float dx = (px - cx) / rx;
                    const float dy = (py - cy) / ry;
                    import std.math : sqrt;
                    const float d = sqrt(dx * dx + dy * dy);
                    if (d >= 0.96f && d <= 1.06f)
                    {
                        a = 230;
                        r = outline.r;
                        g = outline.g;
                        b = outline.b;
                    }
                }
                const ubyte pr = cast(ubyte)(r * a / 255);
                const ubyte pg = cast(ubyte)(g * a / 255);
                const ubyte pb = cast(ubyte)(b * a / 255);
                gBits[y * gW + x] = (cast(uint) a << 24) | (cast(uint) pr << 16) | (cast(uint) pg << 8) | pb;
            }
        }
    }

    /// Show or refresh the desktop dim. Target coordinates are logical client pixels.
    void syncDesktopSpotlightOverlay(void* parentHwnd, bool active, bool targetValid,
        float targetX, float targetY, float targetW, float targetH,
        ColorRgba dim, ColorRgba outline) @trusted nothrow
    {
        if (!active)
        {
            endDesktopSpotlightOverlay();
            return;
        }
        auto parent = cast(HWND) parentHwnd;
        if (parent is null || !IsWindow(parent))
            return;
        gParent = parent;

        const dpi = GetDpiForWindow(parent);
        const float scale = dpi > 0 ? cast(float) dpi / 96.0f : 1.0f;
        POINT focusPt = POINT(0, 0);
        if (targetValid)
        {
            focusPt = POINT(
                cast(int)((targetX + targetW * 0.5f) * scale + 0.5f),
                cast(int)((targetY + targetH * 0.5f) * scale + 0.5f));
            ClientToScreen(parent, &focusPt);
        }
        int vx, vy, vw, vh;
        if (!desktopSpotlightMonitorRect(parent, targetValid, focusPt.x, focusPt.y, vx, vy, vw, vh))
            return;
        if (!ensureSurface(vx, vy, vw, vh))
            return;

        float cx = cast(float) vw * 0.5f;
        float cy = cast(float) vh * 0.5f;
        float rx = 48f;
        float ry = 36f;
        if (targetValid)
        {
            POINT tl = POINT(cast(int)(targetX * scale + 0.5f), cast(int)(targetY * scale + 0.5f));
            POINT br = POINT(cast(int)((targetX + targetW) * scale + 0.5f),
                cast(int)((targetY + targetH) * scale + 0.5f));
            ClientToScreen(parent, &tl);
            ClientToScreen(parent, &br);
            const float left = cast(float)(tl.x - vx);
            const float top = cast(float)(tl.y - vy);
            const float right = cast(float)(br.x - vx);
            const float bottom = cast(float)(br.y - vy);
            cx = (left + right) * 0.5f;
            cy = (top + bottom) * 0.5f;
            rx = max(28f, (right - left) * 0.5f + 18f * scale);
            ry = max(22f, (bottom - top) * 0.5f + 18f * scale);
        }
        paintPixels(cx, cy, rx, ry, dim, outline);

        ShowWindow(gHwnd, SW_SHOWNOACTIVATE_);
        BLENDFUNCTION_ bf = BLENDFUNCTION_(AC_SRC_OVER_, 0, 255, AC_SRC_ALPHA_);
        POINT ptSrc = POINT(0, 0);
        POINT ptDst = POINT(gX, gY);
        SIZE wndSz = SIZE(gW, gH);
        UpdateLayeredWindow(gHwnd, gScreenDc, &ptDst, &wndSz, gMemDc, &ptSrc, 0, &bf, ULW_ALPHA_);
        SetWindowPos(gHwnd, HWND_TOPMOST, gX, gY, gW, gH, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    }

    /// Hide and destroy the desktop spotlight overlay.
    void endDesktopSpotlightOverlay() @trusted nothrow
    {
        if (gHwnd !is null)
        {
            DestroyWindow(gHwnd);
            gHwnd = null;
        }
        releaseSurface();
        gParent = null;
    }

    bool desktopSpotlightOverlayActive() @safe @nogc nothrow
    {
        return gHwnd !is null;
    }

    unittest
    {
        HWND desk = GetDesktopWindow();
        int x, y, w, h;
        assert(desktopSpotlightMonitorRect(desk, false, 0, 0, x, y, w, h));
        assert(w >= 8 && h >= 8);

        MONITORINFO_ mi;
        mi.cbSize = MONITORINFO_.sizeof;
        auto mon = MonitorFromWindow(desk, MONITOR_DEFAULTTONEAREST_);
        assert(mon !is null);
        assert(GetMonitorInfoW(mon, &mi));
        assert(x == mi.rcMonitor.left);
        assert(y == mi.rcMonitor.top);
        assert(w == mi.rcMonitor.right - mi.rcMonitor.left);
        assert(h == mi.rcMonitor.bottom - mi.rcMonitor.top);

        const int monitors = GetSystemMetrics(SM_CMONITORS_);
        if (monitors > 1)
        {
            const int vw = GetSystemMetrics(SM_CXVIRTUALSCREEN_);
            const int vh = GetSystemMetrics(SM_CYVIRTUALSCREEN_);
            assert(w != vw || h != vh);

            const int vx = GetSystemMetrics(SM_XVIRTUALSCREEN_);
            int sx, sy, sw, sh;
            assert(desktopSpotlightMonitorRect(desk, true, vx + 8, 8, sx, sy, sw, sh));
            auto side = MonitorFromPoint(POINT(vx + 8, 8), MONITOR_DEFAULTTONEAREST_);
            MONITORINFO_ sideInfo;
            sideInfo.cbSize = MONITORINFO_.sizeof;
            assert(side !is null);
            assert(GetMonitorInfoW(side, &sideInfo));
            assert(sx == sideInfo.rcMonitor.left);
            assert(sy == sideInfo.rcMonitor.top);
            assert(sw == sideInfo.rcMonitor.right - sideInfo.rcMonitor.left);
            assert(sh == sideInfo.rcMonitor.bottom - sideInfo.rcMonitor.top);
        }
    }
}
else
{
    /// Non-Windows hosts have no desktop overlay; the rect query is unused.
    bool desktopSpotlightMonitorRect(void*, bool, int, int, out int x, out int y, out int w, out int h) @safe @nogc nothrow
    {
        x = 0;
        y = 0;
        w = 0;
        h = 0;
        return false;
    }

    void syncDesktopSpotlightOverlay(void*, bool, bool, float, float, float, float,
        ColorRgba, ColorRgba) @safe @nogc nothrow
    {
    }

    void endDesktopSpotlightOverlay() @safe @nogc nothrow
    {
    }

    bool desktopSpotlightOverlayActive() @safe @nogc nothrow
    {
        return false;
    }
}
