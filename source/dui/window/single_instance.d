/// Single-instance guard, reliable Win32 foreground activation, and brief accent pulse glow.
module dui.window.single_instance;

import dew.display_list : ColorRgba;
import std.algorithm : clamp;
import std.math : cos, PI, sin;

/// Default duration of the brief foreground activation pulse glow in milliseconds.
enum uint defaultPulseGlowDurationMs = 750;

/// Sanitize an exact app version string for Win32 mutex names, window classes, and lockfiles.
/// Preserves prerelease (`-rc.1`) and build metadata (`+sha`) so distinct versions never collide.
string sanitizeVersionToken(string appVersion) @safe pure nothrow
{
    import std.string : strip;

    const trimmed = appVersion.strip;
    if (!trimmed.length)
        return null;
    char[] buf;
    buf.reserve(trimmed.length);
    foreach (char c; trimmed)
    {
        const bool ok = (c >= 'A' && c <= 'Z')
            || (c >= 'a' && c <= 'z')
            || (c >= '0' && c <= '9')
            || c == '.' || c == '_' || c == '+' || c == '-';
        buf ~= ok ? c : '_';
    }
    return buf.idup;
}

/// Scope a single-instance mutex/lock name to an exact app version string.
string versionScopedSingletonName(string baseName, string appVersion) @safe pure nothrow
{
    const tok = sanitizeVersionToken(appVersion);
    return tok.length ? (baseName ~ ".v" ~ tok) : baseName;
}

/// Scope a Win32 window class name to an exact app version string.
string versionScopedWindowClass(string baseClass, string appVersion) @safe pure nothrow
{
    const tok = sanitizeVersionToken(appVersion);
    return tok.length ? (baseClass ~ "_v" ~ tok) : baseClass;
}

/// Compute normalized pulse glow intensity in [0, 1] for normalized progress `t ∈ [0, 1]`.
/// Smooth quick rise, subtle soft double-swell, clean decay to 0 at both endpoints.
float pulseGlowEnvelope(float t) @safe @nogc pure nothrow
{
    if (!(t > 0f) || !(t < 1f))
        return 0f;
    const float base = sin(cast(float) PI * t);
    const float swell = 0.85f - 0.15f * cos(2f * cast(float) PI * t);
    return clamp(base * swell, 0f, 1f);
}

/// Linearly interpolate two opaque RGB colors (`t` clamped to `[0, 1]`).
ColorRgba lerpColorRgb(ColorRgba a, ColorRgba b, float t) @safe @nogc pure nothrow
{
    const float u = clamp(t, 0f, 1f);
    const float v = 1f - u;
    return ColorRgba(
        cast(ubyte)(a.r * v + b.r * u + 0.5f),
        cast(ubyte)(a.g * v + b.g * u + 0.5f),
        cast(ubyte)(a.b * v + b.b * u + 0.5f),
        255
    );
}

/// Process-wide single-instance guard handle (Win32 named mutex on Windows; no-op elsewhere).
struct SingleInstanceGuard
{
    void* handle;
    bool alreadyRunning;

    void release() @trusted nothrow
    {
        version (Windows)
        {
            import core.sys.windows.windows : CloseHandle, HANDLE;
            if (handle !is null)
            {
                CloseHandle(cast(HANDLE) handle);
                handle = null;
            }
        }
        else
        {
            handle = null;
        }
    }
}

version (Windows)
{
    import core.atomic : atomicLoad, atomicOp, atomicStore;
    import core.sys.windows.windows;
    import core.thread : Thread;
    import core.time : msecs;
    import std.algorithm : max, min;
    import std.math : sqrt;
    import std.utf : toUTF16z;

    pragma(lib, "user32");
    pragma(lib, "gdi32");
    pragma(lib, "dwmapi");

    private enum DWORD ASFW_ANY_ = 0xFFFFFFFF;
    private enum DWORD ERROR_ALREADY_EXISTS_ = 183;
    private enum UINT SMTO_ABORTIFHUNG_ = 0x0002;
    private enum DWORD DWMWA_EXTENDED_FRAME_BOUNDS_ = 9;
    private enum DWORD DWMWA_BORDER_COLOR_ = 34;
    private enum DWORD DWMWA_COLOR_DEFAULT_ = 0xFFFFFFFF;
    private enum UINT SPI_GETCLIENTAREAANIMATION_ = 0x1042;
    private enum DWORD MONITOR_DEFAULTTONULL_ = 0;
    private enum DWORD WS_EX_LAYERED_ = 0x00080000;
    private enum DWORD WS_EX_TRANSPARENT_ = 0x00000020;
    private enum DWORD WS_EX_TOOLWINDOW_ = 0x00000080;
    private enum DWORD WS_EX_NOACTIVATE_ = 0x08000000;
    private enum DWORD WS_POPUP_ = 0x80000000;
    private enum DWORD ULW_ALPHA_ = 0x00000002;
    private enum ubyte AC_SRC_OVER_ = 0x00;
    private enum ubyte AC_SRC_ALPHA_ = 0x01;
    private enum UINT WM_COPYDATA_ = 0x004A;
    private enum UINT SWP_SHOWWINDOW_ = 0x0040;
    private enum UINT SWP_NOACTIVATE_ = 0x0010;
    private enum UINT SWP_NOSIZE_ = 0x0001;
    private enum UINT SWP_NOMOVE_ = 0x0002;

    private struct CopyDataStruct_
    {
        ULONG_PTR dwData;
        DWORD cbData;
        PVOID lpData;
    }

    private struct BlendFunction_
    {
        ubyte BlendOp;
        ubyte BlendFlags;
        ubyte SourceConstantAlpha;
        ubyte AlphaFormat;
    }

    extern (Windows) nothrow @nogc
    {
        private HANDLE CreateMutexW(void*, BOOL, LPCWSTR);
        private BOOL AllowSetForegroundWindow(DWORD);
        private BOOL AttachThreadInput(DWORD, DWORD, BOOL);
        private BOOL IsZoomed(HWND);
        private BOOL IsIconic(HWND);
        private BOOL IsWindowVisible(HWND);
        private HWND GetForegroundWindow();
        private HWND SetActiveWindow(HWND);
        private BOOL BringWindowToTop(HWND);
        private BOOL SetForegroundWindow(HWND);
        private HMONITOR MonitorFromWindow(HWND, DWORD);
        private LRESULT SendMessageTimeoutW(HWND, UINT, WPARAM, LPARAM, UINT, UINT, size_t*);
        private UINT GetDpiForWindow(HWND);
        private BOOL UpdateLayeredWindow(HWND, HDC, POINT*, SIZE*, HDC, POINT*, COLORREF, BlendFunction_*, DWORD);
        private HRESULT DwmGetWindowAttribute(HWND, DWORD, PVOID, DWORD);
        private HRESULT DwmSetWindowAttribute(HWND, DWORD, const(void)*, DWORD);
        private ulong GetTickCount64();
    }

    private shared ulong gPulseGeneration;
    private __gshared bool gHaloClassRegistered;

    private uint colorRefBgr_(ColorRgba c) @safe @nogc pure nothrow
    {
        return cast(uint) c.r | (cast(uint) c.g << 8) | (cast(uint) c.b << 16);
    }

    /// Grant foreground activation permission to any process (e.g. before signaling a named event).
    void allowAnyForeground() @trusted nothrow @nogc
    {
        AllowSetForegroundWindow(ASFW_ANY_);
    }

    /// Signed distance to a rounded rectangle centered at `(cx, cy)` with half-extents `(hw, hh)` and corner radius `r`.
    private float roundedRectSdf(float px, float py, float cx, float cy, float hw, float hh, float r) @safe @nogc pure nothrow
    {
        const float dx = (px > cx ? px - cx : cx - px) - (hw - r);
        const float dy = (py > cy ? py - cy : cy - py) - (hh - r);
        const float ox = dx > 0f ? dx : 0f;
        const float oy = dy > 0f ? dy : 0f;
        const float outside = sqrt(ox * ox + oy * oy);
        const float inside = min(max(dx, dy), 0f);
        return outside + inside - r;
    }

    private bool clientAnimationsEnabled() @trusted nothrow @nogc
    {
        BOOL enabled = TRUE;
        SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION_, 0, &enabled, 0);
        return enabled != FALSE;
    }

    private RECT queryVisualRect(HWND hwnd) @trusted nothrow @nogc
    {
        RECT rc;
        if (DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS_, &rc, RECT.sizeof) != 0)
            GetWindowRect(hwnd, &rc);
        return rc;
    }

    private void ensureHaloClass() @trusted nothrow
    {
        if (gHaloClassRegistered)
            return;
        auto hInst = GetModuleHandleW(null);
        WNDCLASSEXW wc;
        wc.cbSize = WNDCLASSEXW.sizeof;
        wc.lpfnWndProc = &DefWindowProcW;
        wc.hInstance = hInst;
        wc.lpszClassName = "DuiPulseGlowHaloWnd"w.ptr;
        RegisterClassExW(&wc);
        gHaloClassRegistered = true;
    }

    /// Paint a hollow luminous rounded-rect halo (outer when normal, inset when maximized)
    /// into a 32-bit premultiplied BGRA DIB and push via `UpdateLayeredWindow`.
    private void renderHaloFrame(HWND haloHwnd, HDC memDc, uint* bits, int w, int h,
        int pad, float cornerR, bool maximized, ColorRgba glowColor, float intensity, int dstX, int dstY) @trusted nothrow @nogc
    {
        if (bits is null || w <= 0 || h <= 0)
            return;
        const float cx = w * 0.5f;
        const float cy = h * 0.5f;
        const float innerHw = maximized ? w * 0.5f : max(1f, w * 0.5f - pad);
        const float innerHh = maximized ? h * 0.5f : max(1f, h * 0.5f - pad);
        const float rimHalf = max(1.25f, pad * 0.14f);
        const float falloff = max(4f, cast(float) pad);
        const float gr = glowColor.r / 255f;
        const float gg = glowColor.g / 255f;
        const float gb = glowColor.b / 255f;

        foreach (int y; 0 .. h)
        {
            uint* row = bits + cast(size_t) y * cast(size_t) w;
            const float py = y + 0.5f;
            foreach (int x; 0 .. w)
            {
                const float px = x + 0.5f;
                const float sd = roundedRectSdf(px, py, cx, cy, innerHw, innerHh, cornerR);
                float a = 0f;
                if (!maximized)
                {
                    if (sd >= -rimHalf && sd <= falloff)
                    {
                        if (sd < 0f)
                        {
                            // Thin crisp inner edge hugging the window border.
                            const float edge = 1f - (-sd / rimHalf);
                            a = 0.72f * edge * edge;
                        }
                        else if (sd <= rimHalf)
                        {
                            a = 0.88f;
                        }
                        else
                        {
                            const float u = clamp(1f - (sd - rimHalf) / (falloff - rimHalf), 0f, 1f);
                            a = 0.68f * u * u * u;
                        }
                    }
                }
                else
                {
                    // Maximized: inset glow strictly inside the screen bounds.
                    if (sd <= 0f && sd >= -falloff)
                    {
                        const float dist = -sd;
                        if (dist <= rimHalf * 1.4f)
                        {
                            a = 0.88f;
                        }
                        else
                        {
                            const float u = clamp(1f - (dist - rimHalf * 1.4f) / (falloff - rimHalf * 1.4f), 0f, 1f);
                            a = 0.62f * u * u * u;
                        }
                    }
                }

                const float alphaF = clamp(a * intensity, 0f, 1f);
                const ubyte aByte = cast(ubyte)(alphaF * 255f + 0.5f);
                if (aByte == 0)
                {
                    row[x] = 0;
                }
                else
                {
                    // Premultiplied BGRA32 required by UpdateLayeredWindow(ULW_ALPHA | AC_SRC_ALPHA).
                    const ubyte rByte = cast(ubyte)(gr * aByte + 0.5f);
                    const ubyte gByte = cast(ubyte)(gg * aByte + 0.5f);
                    const ubyte bByte = cast(ubyte)(gb * aByte + 0.5f);
                    row[x] = (cast(uint) aByte << 24) | (cast(uint) rByte << 16) | (cast(uint) gByte << 8) | cast(uint) bByte;
                }
            }
        }

        POINT dstPos = POINT(dstX, dstY);
        SIZE sz = SIZE(w, h);
        POINT srcPos = POINT(0, 0);
        BlendFunction_ bf = BlendFunction_(AC_SRC_OVER_, 0, 255, AC_SRC_ALPHA_);
        UpdateLayeredWindow(haloHwnd, null, &dstPos, &sz, memDc, &srcPos, 0, &bf, ULW_ALPHA_);
    }

    /// Run a brief (~750ms) synchronized DWM border pulse + click-through layered halo glow around `nativeHwnd`.
    void pulseWindowGlow(void* nativeHwnd, ColorRgba accent,
        ColorRgba restoreBorder = ColorRgba.init, bool hasRestoreBorder = false,
        uint durationMs = defaultPulseGlowDurationMs) @trusted nothrow
    {
        if (nativeHwnd is null)
            return;
        HWND target = cast(HWND) nativeHwnd;
        if (!IsWindow(target) || !IsWindowVisible(target))
            return;

        const ulong gen = atomicOp!"+="(gPulseGeneration, 1UL);
        const bool reduced = !clientAnimationsEnabled();
        const uint effDuration = reduced ? 380u : max(200u, durationMs);
        const ColorRgba brightAccent = lerpColorRgb(accent, ColorRgba(255, 255, 255, 255), 0.25f);
        const DWORD finalBorder = hasRestoreBorder ? colorRefBgr_(restoreBorder) : DWMWA_COLOR_DEFAULT_;

        try
        {
            auto t = new Thread(() @trusted nothrow {
                if (!IsWindow(target) || !IsWindowVisible(target))
                    return;

                const bool maximized = IsZoomed(target) != FALSE;
                RECT vis = queryVisualRect(target);
                UINT dpi = 96;
                try dpi = GetDpiForWindow(target); catch (Exception) {}
                if (dpi == 0) dpi = 96;
                const float dScale = cast(float) dpi / 96f;
                const int pad = max(8, cast(int)(14f * dScale + 0.5f));
                const float cornerR = maximized ? 0f : max(4f, 8f * dScale);

                const int winX = maximized ? vis.left : vis.left - pad;
                const int winY = maximized ? vis.top : vis.top - pad;
                const int winW = max(1, maximized ? (vis.right - vis.left) : (vis.right - vis.left + pad * 2));
                const int winH = max(1, maximized ? (vis.bottom - vis.top) : (vis.bottom - vis.top + pad * 2));

                ensureHaloClass();
                auto hInst = GetModuleHandleW(null);
                HWND halo = CreateWindowExW(
                    WS_EX_LAYERED_ | WS_EX_TRANSPARENT_ | WS_EX_TOOLWINDOW_ | WS_EX_NOACTIVATE_,
                    "DuiPulseGlowHaloWnd"w.ptr,
                    ""w.ptr,
                    WS_POPUP_,
                    winX, winY, winW, winH,
                    null, null, hInst, null
                );

                HDC memDc = null;
                HBITMAP dib = null;
                HGDIOBJ oldBmp = null;
                uint* bits = null;
                if (halo !is null)
                {
                    memDc = CreateCompatibleDC(null);
                    BITMAPINFO bi;
                    bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
                    bi.bmiHeader.biWidth = winW;
                    bi.bmiHeader.biHeight = -winH;
                    bi.bmiHeader.biPlanes = 1;
                    bi.bmiHeader.biBitCount = 32;
                    bi.bmiHeader.biCompression = BI_RGB;
                    void* p = null;
                    dib = CreateDIBSection(memDc, &bi, DIB_RGB_COLORS, &p, null, 0);
                    bits = cast(uint*) p;
                    if (dib !is null)
                        oldBmp = SelectObject(memDc, dib);
                    SetWindowPos(halo, cast(HWND) 0 /* HWND_TOP */, winX, winY, winW, winH, SWP_NOACTIVATE_ | SWP_SHOWWINDOW_);
                }
                scope (exit)
                {
                    if (hasRestoreBorder || atomicLoad(gPulseGeneration) == gen)
                    {
                        DWORD restore = finalBorder;
                        DwmSetWindowAttribute(target, DWMWA_BORDER_COLOR_, &restore, DWORD.sizeof);
                    }
                    if (halo !is null)
                        DestroyWindow(halo);
                    if (dib !is null)
                    {
                        SelectObject(memDc, oldBmp);
                        DeleteObject(dib);
                    }
                    if (memDc !is null)
                        DeleteDC(memDc);
                }

                const ulong startMs = GetTickCount64();
                while (atomicLoad(gPulseGeneration) == gen)
                {
                    if (!IsWindow(target) || !IsWindowVisible(target))
                        break;
                    const ulong elapsed = GetTickCount64() - startMs;
                    const float progress = cast(float) elapsed / cast(float) effDuration;
                    if (progress >= 1f)
                        break;

                    const float intensity = reduced ? 0.72f : pulseGlowEnvelope(progress);
                    const ColorRgba borderBase = hasRestoreBorder ? restoreBorder : accent;
                    const ColorRgba borderCol = lerpColorRgb(borderBase, brightAccent, intensity);
                    DWORD bVal = colorRefBgr_(borderCol);
                    DwmSetWindowAttribute(target, DWMWA_BORDER_COLOR_, &bVal, DWORD.sizeof);

                    if (halo !is null && bits !is null)
                    {
                        RECT cur = queryVisualRect(target);
                        const bool curMax = IsZoomed(target) != FALSE;
                        const int dx = curMax ? cur.left : cur.left - pad;
                        const int dy = curMax ? cur.top : cur.top - pad;
                        renderHaloFrame(halo, memDc, bits, winW, winH, pad, cornerR, curMax, brightAccent, intensity, dx, dy);
                        SetWindowPos(halo, cast(HWND) 0 /* HWND_TOP */, 0, 0, 0, 0,
                            SWP_NOMOVE_ | SWP_NOSIZE_ | SWP_NOACTIVATE_ | SWP_SHOWWINDOW_);
                    }
                    try Thread.sleep(16.msecs); catch (Exception) { break; }
                }
            });
            t.isDaemon = true;
            t.start();
        }
        catch (Exception)
        {
        }
    }

    /// Reliably restore (preserving maximized state), recover off-screen windows, raise to foreground
    /// across Windows Start Menu foreground-lock restrictions, and play a brief accent pulse glow.
    void bringWindowToForegroundAndPulse(void* nativeHwnd, ColorRgba accent,
        ColorRgba restoreBorder = ColorRgba.init, bool hasRestoreBorder = false,
        uint durationMs = defaultPulseGlowDurationMs) @trusted nothrow
    {
        if (nativeHwnd is null)
            return;
        HWND hwnd = cast(HWND) nativeHwnd;
        if (!IsWindow(hwnd))
            return;

        if (IsIconic(hwnd))
            ShowWindow(hwnd, SW_RESTORE);
        else if (!IsWindowVisible(hwnd))
            ShowWindow(hwnd, SW_SHOW);

        // Recover if window ended up completely off-screen (e.g. disconnected monitor).
        if (MonitorFromWindow(hwnd, MONITOR_DEFAULTTONULL_) is null)
        {
            RECT wa;
            if (SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0))
            {
                SetWindowPos(hwnd, null, wa.left + 40, wa.top + 40, 0, 0, SWP_NOSIZE_ | SWP_NOZORDER);
            }
        }

        BringWindowToTop(hwnd);
        SetForegroundWindow(hwnd);
        if (GetForegroundWindow() != hwnd)
        {
            HWND fg = GetForegroundWindow();
            DWORD fgTid = fg !is null ? GetWindowThreadProcessId(fg, null) : 0;
            DWORD myTid = GetCurrentThreadId();
            bool attached = false;
            if (fgTid != 0 && fgTid != myTid)
                attached = AttachThreadInput(myTid, fgTid, TRUE) != FALSE;
            scope (exit)
            {
                if (attached)
                    AttachThreadInput(myTid, fgTid, FALSE);
            }
            SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE_ | SWP_NOSIZE_ | SWP_SHOWWINDOW_);
            SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE_ | SWP_NOSIZE_ | SWP_SHOWWINDOW_);
            BringWindowToTop(hwnd);
            SetForegroundWindow(hwnd);
            SetActiveWindow(hwnd);
        }

        pulseWindowGlow(nativeHwnd, accent, restoreBorder, hasRestoreBorder, durationMs);
    }

    /// Acquire a named Win32 single-instance mutex, optionally scoped to `appVersion` so different
    /// exact versions can run side by side. If the same version is already running, grant foreground
    /// rights, restore if minimized, forward optional payload via `WM_COPYDATA`, and send synchronous `activateMsg`.
    SingleInstanceGuard acquireSingleInstance(string mutexName, string windowClass,
        uint activateMsg = WM_APP + 2, string launchPayload = null,
        size_t copyDataTag = 0x44434E54, string appVersion = null) @trusted
    {
        const effMutex = versionScopedSingletonName(mutexName, appVersion);
        const effClass = windowClass.length ? versionScopedWindowClass(windowClass, appVersion) : null;
        SingleInstanceGuard g;
        g.handle = cast(void*) CreateMutexW(null, FALSE, effMutex.toUTF16z);
        if (g.handle !is null && GetLastError() == ERROR_ALREADY_EXISTS_)
        {
            g.alreadyRunning = true;
            CloseHandle(cast(HANDLE) g.handle);
            g.handle = null;
            if (effClass.length)
            {
                auto existing = FindWindowW(effClass.toUTF16z, null);
                if (existing !is null)
                {
                    DWORD pid = 0;
                    GetWindowThreadProcessId(existing, &pid);
                    if (pid != 0)
                        AllowSetForegroundWindow(pid);
                    else
                        AllowSetForegroundWindow(ASFW_ANY_);
                    if (IsIconic(existing))
                        ShowWindow(existing, SW_RESTORE);
                    if (launchPayload.length)
                    {
                        CopyDataStruct_ cds;
                        cds.dwData = copyDataTag;
                        cds.cbData = cast(DWORD) launchPayload.length;
                        cds.lpData = cast(PVOID) launchPayload.ptr;
                        size_t res = 0;
                        SendMessageTimeoutW(existing, WM_COPYDATA_, 0, cast(LPARAM) &cds, SMTO_ABORTIFHUNG_, 2000, &res);
                    }
                    size_t actRes = 0;
                    SendMessageTimeoutW(existing, activateMsg, 0, 0, SMTO_ABORTIFHUNG_, 2000, &actRes);
                }
            }
        }
        return g;
    }
}
else
{
    void allowAnyForeground() @safe nothrow @nogc {}
    void pulseWindowGlow(void*, ColorRgba, ColorRgba = ColorRgba.init, bool = false, uint = defaultPulseGlowDurationMs) @safe nothrow {}
    void bringWindowToForegroundAndPulse(void*, ColorRgba, ColorRgba = ColorRgba.init, bool = false, uint = defaultPulseGlowDurationMs) @safe nothrow {}
    SingleInstanceGuard acquireSingleInstance(string, string, uint = 0, string = null, size_t = 0, string = null) @safe nothrow
    {
        return SingleInstanceGuard.init;
    }
}

unittest
{
    assert(pulseGlowEnvelope(0f) == 0f);
    assert(pulseGlowEnvelope(-0.5f) == 0f);
    assert(pulseGlowEnvelope(1f) == 0f);
    assert(pulseGlowEnvelope(1.5f) == 0f);
    float peak = 0f;
    foreach (i; 1 .. 100)
    {
        const float v = pulseGlowEnvelope(i / 100f);
        assert(v >= 0f && v <= 1f);
        if (v > peak) peak = v;
    }
    assert(peak > 0.85f);

    const c = lerpColorRgb(ColorRgba(0, 0, 0, 255), ColorRgba(200, 100, 50, 255), 0.5f);
    assert(c.r == 100 && c.g == 50 && c.b == 25);

    // Null HWND calls must safely no-op.
    pulseWindowGlow(null, ColorRgba(45, 212, 191, 255));
    bringWindowToForegroundAndPulse(null, ColorRgba(45, 212, 191, 255));

    // Version-scoping helpers preserve exact SemVer strings including build metadata.
    assert(sanitizeVersionToken(" 0.1.5+abc/def ") == "0.1.5+abc_def");
    assert(versionScopedSingletonName("Local\\DevCentr.Foo", "0.1.5") == "Local\\DevCentr.Foo.v0.1.5");
    assert(versionScopedWindowClass("DevCentrFooWnd", "0.1.5+abc") == "DevCentrFooWnd_v0.1.5+abc");
    assert(versionScopedSingletonName("Local\\DevCentr.Foo", "") == "Local\\DevCentr.Foo");

    version (Windows)
    {
        auto name = "Local\\DuiSingleInstanceTest_" ~ __TIMESTAMP__;
        auto g1 = acquireSingleInstance(name, null);
        assert(!g1.alreadyRunning && g1.handle !is null);
        auto g2 = acquireSingleInstance(name, null);
        assert(g2.alreadyRunning && g2.handle is null);
        g1.release();
        auto g3 = acquireSingleInstance(name, null);
        assert(!g3.alreadyRunning && g3.handle !is null);
        g3.release();

        // Version-scoped singletons: same exact version collides; different versions coexist.
        auto vBase = "Local\\DuiVersionedTest_" ~ __TIMESTAMP__;
        auto v1a = acquireSingleInstance(vBase, null, WM_APP + 2, null, 0x44434E54, "1.0.0+a");
        assert(!v1a.alreadyRunning && v1a.handle !is null);
        auto v1aDup = acquireSingleInstance(vBase, null, WM_APP + 2, null, 0x44434E54, "1.0.0+a");
        assert(v1aDup.alreadyRunning && v1aDup.handle is null);
        auto v1b = acquireSingleInstance(vBase, null, WM_APP + 2, null, 0x44434E54, "1.0.0+b");
        assert(!v1b.alreadyRunning && v1b.handle !is null);
        auto v2 = acquireSingleInstance(vBase, null, WM_APP + 2, null, 0x44434E54, "1.0.1");
        assert(!v2.alreadyRunning && v2.handle !is null);
        v1a.release();
        v1b.release();
        v2.release();
    }
}
