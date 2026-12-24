/// VBlank-paced Win32 frame scheduler (`Win32FramePacer`).
///
/// Uses a dedicated idle-sleeping thread waiting on `dwmapi.dll!DwmFlush()` (fallback `Sleep(8)`)
/// and posting a coalesced custom message (`WM_APP_FRAME_TICK = WM_APP + 42`) so streaming
/// `WM_MOUSEMOVE` events never starve smooth middle-click autoscroll or wheel animations.
module dui.window.frame_pacer;

version (Windows)
{
    import core.atomic : atomicLoad, atomicStore, MemoryOrder;
    import core.sys.windows.windows;
    import core.thread : Thread;

    pragma(lib, "user32");

    enum UINT WM_APP_FRAME_TICK = WM_APP + 42;

    private extern (Windows) nothrow @nogc
    {
        alias DwmFlushFn = HRESULT function();
        HANDLE CreateEventW(LPSECURITY_ATTRIBUTES, BOOL, BOOL, LPCWSTR);
        BOOL SetEvent(HANDLE);
        BOOL ResetEvent(HANDLE);
        DWORD WaitForSingleObject(HANDLE, DWORD);
    }

    private enum DWORD INFINITE_ = 0xFFFFFFFF;

    final class Win32FramePacer
    {
        private HWND _hwnd;
        private HANDLE _wakeEvent;
        private shared bool _active;
        private shared bool _stop;
        private shared bool _tickPending;
        private Thread _thread;
        private DwmFlushFn _dwmFlush;

        this() @trusted nothrow
        {
            try
            {
                _wakeEvent = CreateEventW(null, TRUE, FALSE, null);
                if (auto h = LoadLibraryW("dwmapi.dll"w.ptr))
                    _dwmFlush = cast(DwmFlushFn) GetProcAddress(h, "DwmFlush");
            }
            catch (Exception)
            {
            }
        }

        void attach(void* hwndPtr) @trusted
        {
            _hwnd = cast(HWND) hwndPtr;
            if (_hwnd is null || _thread !is null || _wakeEvent is null)
                return;
            atomicStore!(MemoryOrder.rel)(_stop, false);
            _thread = new Thread(&runLoop);
            _thread.isDaemon = true;
            _thread.start();
        }

        void setActive(bool on) @trusted nothrow
        {
            atomicStore!(MemoryOrder.rel)(_active, on);
            if (_wakeEvent !is null)
            {
                if (on)
                    SetEvent(_wakeEvent);
                else
                    ResetEvent(_wakeEvent);
            }
        }

        /// Call at the start of `WM_APP_FRAME_TICK` handling to allow the next VBlank tick to post.
        void acknowledgeTick() @safe @nogc nothrow
        {
            atomicStore!(MemoryOrder.rel)(_tickPending, false);
        }

        void stop() @trusted nothrow
        {
            atomicStore!(MemoryOrder.rel)(_stop, true);
            atomicStore!(MemoryOrder.rel)(_active, false);
            if (_wakeEvent !is null)
                SetEvent(_wakeEvent);
            if (_thread !is null)
            {
                try { _thread.join(false); } catch (Exception) {}
                _thread = null;
            }
            if (_wakeEvent !is null)
            {
                CloseHandle(_wakeEvent);
                _wakeEvent = null;
            }
        }

        private void runLoop() @trusted
        {
            while (!atomicLoad!(MemoryOrder.acq)(_stop))
            {
                if (!atomicLoad!(MemoryOrder.acq)(_active))
                {
                    WaitForSingleObject(_wakeEvent, INFINITE_);
                    continue;
                }
                if (_dwmFlush !is null)
                    _dwmFlush();
                else
                    Sleep(8);
                if (!atomicLoad!(MemoryOrder.acq)(_active) || atomicLoad!(MemoryOrder.acq)(_stop))
                    continue;
                if (_hwnd !is null && !atomicLoad!(MemoryOrder.acq)(_tickPending))
                {
                    atomicStore!(MemoryOrder.rel)(_tickPending, true);
                    PostMessageW(_hwnd, WM_APP_FRAME_TICK, 0, 0);
                }
            }
        }
    }
}
else
{
    enum uint WM_APP_FRAME_TICK = 0;
    final class Win32FramePacer
    {
        void attach(void*) @safe @nogc nothrow {}
        void setActive(bool) @safe @nogc nothrow {}
        void acknowledgeTick() @safe @nogc nothrow {}
        void stop() @safe @nogc nothrow {}
    }
}
