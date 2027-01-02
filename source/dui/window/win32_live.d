/// Shared Win32 live-resize and animation pacing helpers for DUI hosts.
/// Keeps caption drag and edge resize from rebuilding the widget tree or
/// running a VBlank paint loop for blink-only carets.
module dui.window.win32_live;

import dui.app : DuiApp;
import dui.window.frame_pacer : Win32FramePacer;

version (Windows)
{
    import core.sys.windows.windows;

    enum UINT WM_ENTERSIZEMOVE_LIVE = 0x0231;
    enum UINT WM_EXITSIZEMOVE_LIVE = 0x0232;
    enum UINT_PTR TIMER_DUI_BLINK = 0xD01B;
    enum UINT TIMER_DUI_BLINK_MS = 250;
    private enum wchar* TIMER_DUI_BLINK_PROP = cast(wchar*) "DuiBlinkTimerArmed"w.ptr;

    /// Grow a DIB or GPU target in 256 px steps, matching vello-d buckets.
    uint bucketDim256(uint v) @safe @nogc pure nothrow
    {
        if (v < 1)
            v = 1;
        const uint rounded = (v + 255u) & ~255u;
        return rounded < v ? v : rounded;
    }

    /// Drive the VBlank pacer only for high-frequency animation. Blink-only
    /// carets and tooltip timers use `TIMER_DUI_BLINK` instead.
    void syncDuiWin32Pacer(HWND hwnd, Win32FramePacer pacer, ref DuiApp app) @trusted
    {
        const bool vblank = app.needsVBlankPacer();
        if (pacer !is null)
            pacer.setActive(vblank);
        if (hwnd is null)
            return;
        const bool needBlink = !vblank && app.hasActiveAnimations();
        const bool armed = GetPropW(hwnd, TIMER_DUI_BLINK_PROP) !is null;
        if (needBlink)
        {
            if (!armed && SetTimer(hwnd, TIMER_DUI_BLINK, TIMER_DUI_BLINK_MS, null))
                SetPropW(hwnd, TIMER_DUI_BLINK_PROP, cast(HANDLE) 1);
        }
        else if (armed)
        {
            KillTimer(hwnd, TIMER_DUI_BLINK);
            RemovePropW(hwnd, TIMER_DUI_BLINK_PROP);
        }
    }

    /// Handle `WM_APP_FRAME_TICK`. Returns true when the host should invalidate.
    bool handleDuiWin32FrameTick(Win32FramePacer pacer, ref DuiApp app) @trusted
    {
        if (pacer !is null)
            pacer.acknowledgeTick();
        return app.tickAnimations();
    }

    /// Handle the blink/tooltip timer. Returns true when the host should invalidate.
    bool handleDuiWin32BlinkTimer(WPARAM timerId, ref DuiApp app) @trusted
    {
        if (timerId != TIMER_DUI_BLINK)
            return false;
        return app.tickAnimations();
    }

    /// Apply a client-size change without rebuilding unless the app asked for it.
    void applyDuiWin32ClientResize(ref DuiApp app, uint physW, uint physH, float scale) @safe
    {
        import dew.scale : ScaleFactor;
        app.dew.syncFromFramebuffer(physW, physH, ScaleFactor.uniform(scale > 0f ? scale : 1f));
        app.noteLiveResize();
    }
}
else
{
    uint bucketDim256(uint v) @safe @nogc pure nothrow
    {
        if (v < 1)
            v = 1;
        const uint rounded = (v + 255u) & ~255u;
        return rounded < v ? v : rounded;
    }
}
