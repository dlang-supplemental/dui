/// Dedicated-thread click-through layered waiting spinner (`beginBusyOverlay` / `endBusyOverlay`).
///
/// Renders at display refresh rate on its own lightweight Win32 UI thread so animations remain
/// fluid even while main app UI threads flush synchronized multi-window theme changes.
module dui.window.busy_overlay;

version (Windows)
{
    import core.atomic : atomicLoad, atomicStore, MemoryOrder;
    import core.sys.windows.windows;
    import core.thread : Thread;
    import std.math : cos, sin, sqrt, PI;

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

    private struct BLENDFUNCTION_
    {
        ubyte BlendOp;
        ubyte BlendFlags;
        ubyte SourceConstantAlpha;
        ubyte AlphaFormat;
    }

    private extern (Windows) nothrow @nogc
    {
        alias DwmFlushFn = HRESULT function();
        BOOL UpdateLayeredWindow(HWND, HDC, POINT*, SIZE*, HDC, POINT*, COLORREF, BLENDFUNCTION_*, DWORD);
        ulong GetTickCount64();
    }

    private shared bool gActive;
    private shared bool gThreadRunning;
    private shared size_t gParentHwnd;
    private shared ulong gStartTick;
    private shared bool gDarkSurface = true;
    private __gshared DwmFlushFn gDwmFlush;
    private __gshared bool gDwmProbed;

    private extern (Windows) LRESULT busyWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    private void renderSpinnerFrame(uint* px, int sz, float angleRad, bool dark) @trusted @nogc pure nothrow
    {
        const float c = sz * 0.5f;
        const float bgR = sz * 0.44f;
        const float ringR = sz * 0.25f;
        const float ringThick = 3.2f;
        const ubyte br = dark ? 24 : 250;
        const ubyte bg = dark ? 24 : 250;
        const ubyte bb = dark ? 30 : 252;
        const ubyte fr = dark ? 242 : 24;
        const ubyte fg = dark ? 244 : 24;
        const ubyte fb = dark ? 248 : 30;
        const ubyte tr = dark ? 90 : 180;
        const ubyte tg = dark ? 96 : 185;
        const ubyte tb = dark ? 112 : 196;

        static float clamp01(float v) @safe @nogc pure nothrow
        {
            return v < 0f ? 0f : (v > 1f ? 1f : v);
        }

        foreach (y; 0 .. sz)
        {
            const float dy = y + 0.5f - c;
            foreach (x; 0 .. sz)
            {
                const float dx = x + 0.5f - c;
                const float dist = sqrt(dx * dx + dy * dy);
                // Soft pill disc backdrop
                const float bgCov = clamp01(bgR - dist + 0.5f);
                if (bgCov <= 0.004f)
                {
                    px[y * sz + x] = 0;
                    continue;
                }
                float outR = br;
                float outG = bg;
                float outB = bb;
                float outA = bgCov * (dark ? 0.88f : 0.92f);

                // Track ring + animated bright arc
                const float ringDist = (dist > ringR) ? (dist - ringR) : (ringR - dist);
                const float ringCov = clamp01(ringThick * 0.5f - ringDist + 0.5f);
                if (ringCov > 0.004f)
                {
                    import std.math : atan2;
                    float a = atan2(dy, dx) - angleRad;
                    while (a < 0) a += 2.0f * cast(float) PI;
                    while (a >= 2.0f * cast(float) PI) a -= 2.0f * cast(float) PI;
                    // Smooth bright leading arc spanning ~110 degrees
                    float arcW = 0.0f;
                    const float arcSpan = 1.95f;
                    if (a < arcSpan)
                        arcW = clamp01(a / arcSpan);
                    const float cr = tr + (fr - tr) * arcW;
                    const float cg = tg + (fg - tg) * arcW;
                    const float cb = tb + (fb - tb) * arcW;
                    const float sa = ringCov * (0.35f + 0.65f * arcW);
                    outR = cr * sa + outR * (1f - sa);
                    outG = cg * sa + outG * (1f - sa);
                    outB = cb * sa + outB * (1f - sa);
                    outA = sa + outA * (1f - sa);
                }

                // Premultiplied BGRA8 for UpdateLayeredWindow
                const ubyte ua = cast(ubyte)(clamp01(outA) * 255f + 0.5f);
                const ubyte pr = cast(ubyte)(outR * outA + 0.5f);
                const ubyte pg = cast(ubyte)(outG * outA + 0.5f);
                const ubyte pb = cast(ubyte)(outB * outA + 0.5f);
                px[y * sz + x] = (cast(uint) ua << 24) | (cast(uint) pr << 16) | (cast(uint) pg << 8) | cast(uint) pb;
            }
        }
    }

    private void spinnerThreadProc() @trusted
    {
        scope (exit)
            atomicStore!(MemoryOrder.rel)(gThreadRunning, false);

        if (!gDwmProbed)
        {
            gDwmProbed = true;
            if (auto h = LoadLibraryW("dwmapi.dll"w.ptr))
                gDwmFlush = cast(DwmFlushFn) GetProcAddress(h, "DwmFlush");
        }

        auto hInst = GetModuleHandleW(null);
        WNDCLASSEXW wc;
        wc.cbSize = WNDCLASSEXW.sizeof;
        wc.lpfnWndProc = &busyWndProc;
        wc.hInstance = hInst;
        wc.hCursor = LoadCursorW(null, IDC_WAIT);
        wc.lpszClassName = "DuiBusySpinnerOverlayWnd"w.ptr;
        RegisterClassExW(&wc);

        enum int sz = 72;
        HWND hwnd = CreateWindowExW(
            WS_EX_LAYERED_ | WS_EX_TRANSPARENT_ | WS_EX_TOPMOST_ | WS_EX_NOACTIVATE_ | WS_EX_TOOLWINDOW_,
            "DuiBusySpinnerOverlayWnd"w.ptr,
            ""w.ptr,
            WS_POPUP_,
            0, 0, sz, sz,
            null, null, hInst, null);
        if (hwnd is null)
            return;
        scope (exit)
            DestroyWindow(hwnd);

        // Center over parent window or primary work area
        RECT target;
        auto parent = cast(HWND) atomicLoad!(MemoryOrder.acq)(gParentHwnd);
        if (parent !is null && GetWindowRect(parent, &target))
        {
        }
        else
        {
            SystemParametersInfoW(SPI_GETWORKAREA, 0, &target, 0);
        }
        const int px = target.left + ((target.right - target.left) - sz) / 2;
        const int py = target.top + ((target.bottom - target.top) - sz) / 2;

        HDC screenDc = GetDC(null);
        HDC memDc = CreateCompatibleDC(screenDc);
        scope (exit)
        {
            DeleteDC(memDc);
            ReleaseDC(null, screenDc);
        }

        BITMAPINFO bi;
        bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
        bi.bmiHeader.biWidth = sz;
        bi.bmiHeader.biHeight = -sz;
        bi.bmiHeader.biPlanes = 1;
        bi.bmiHeader.biBitCount = 32;
        bi.bmiHeader.biCompression = BI_RGB;
        void* bitsPtr = null;
        HBITMAP dib = CreateDIBSection(memDc, &bi, DIB_RGB_COLORS, &bitsPtr, null, 0);
        if (dib is null || bitsPtr is null)
            return;
        auto oldBmp = SelectObject(memDc, dib);
        scope (exit)
        {
            SelectObject(memDc, oldBmp);
            DeleteObject(dib);
        }

        ShowWindow(hwnd, SW_SHOWNOACTIVATE_);
        BLENDFUNCTION_ bf = BLENDFUNCTION_(AC_SRC_OVER_, 0, 255, AC_SRC_ALPHA_);
        POINT ptSrc = POINT(0, 0);
        POINT ptDst = POINT(px, py);
        SIZE wndSz = SIZE(sz, sz);

        while (atomicLoad!(MemoryOrder.acq)(gActive))
        {
            const ulong elapsed = GetTickCount64() - atomicLoad!(MemoryOrder.acq)(gStartTick);
            if (elapsed > 4000) // safety timeout so overlay can never hang
                break;

            MSG msg;
            while (PeekMessageW(&msg, null, 0, 0, PM_REMOVE))
            {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }

            const float angle = (elapsed % 750) / 750.0f * (2.0f * cast(float) PI);
            renderSpinnerFrame(cast(uint*) bitsPtr, sz, angle, atomicLoad!(MemoryOrder.acq)(gDarkSurface));
            UpdateLayeredWindow(hwnd, screenDc, &ptDst, &wndSz, memDc, &ptSrc, 0, &bf, ULW_ALPHA_);

            if (gDwmFlush !is null)
                gDwmFlush();
            else
                Sleep(16);
        }
    }

    /// Show a smooth dedicated-thread spinner overlay centered on `parentHwnd`.
    void beginBusyOverlay(void* parentHwnd = null, bool darkSurface = true) @trusted nothrow
    {
        try
        {
            atomicStore!(MemoryOrder.rel)(gParentHwnd, cast(size_t) parentHwnd);
            atomicStore!(MemoryOrder.rel)(gDarkSurface, darkSurface);
            atomicStore!(MemoryOrder.rel)(gStartTick, GetTickCount64());
            atomicStore!(MemoryOrder.rel)(gActive, true);
            if (!atomicLoad!(MemoryOrder.acq)(gThreadRunning))
            {
                atomicStore!(MemoryOrder.rel)(gThreadRunning, true);
                auto t = new Thread(&spinnerThreadProc);
                t.isDaemon = true;
                t.start();
            }
        }
        catch (Exception)
        {
        }
    }

    /// Dismiss the active dedicated-thread spinner overlay cleanly.
    void endBusyOverlay() @safe @nogc nothrow
    {
        atomicStore!(MemoryOrder.rel)(gActive, false);
    }
}
else
{
    void beginBusyOverlay(void* = null, bool = true) @safe @nogc nothrow {}
    void endBusyOverlay() @safe @nogc nothrow {}
}
