/// Cross-process staggered dark/light theme transition queue and cheap Win32 curtain.
///
/// Prevents massive DWM/CPU frame drops when many DUI windows simultaneously receive
/// `WM_SETTINGCHANGE ("ImmersiveColorSet")` or ecosystem theme broadcasts.
///
/// Behavior:
/// - **Foreground window** (priority 0) transitions immediately with no curtain or input disable.
/// - **Other visible windows** (priority 1, ordered by Z-order) immediately show a cheap
///   translucent owned popup curtain, disable their window (`EnableWindow(FALSE)`), and wait
///   their turn in a zero-daemon named shared-memory queue (`Local\Dui.ThemeTransitionQueue.v1`).
/// - **Hidden/minimized windows** (priority 2) skip the curtain and transition last.
/// - **Strict sequentiality (`maxConcurrent = 1`)**: each window completes its full ~225 ms
///   color lerp before releasing the active slot, followed by a short breathing delay
///   (`defaultThemeQueueInterWindowDelayMs = 50 ms`, near the psychophysical Temporal Order
///   Judgment threshold) so transitions read as a calm wave while keeping DWM smooth.
module dui.window.theme_queue;

import std.algorithm : clamp;

/// Default per-window color lerp duration (matches `ThemeController.setMode` default).
enum float defaultThemeTransitionLerpMs = 225.0f;

/// Breathing pause after one window finishes its lerp before the next window starts.
/// Grounded in psychophysical TOJ / discrete-event separation thresholds (~40-60 ms) and
/// gives DWM ~3 VBlanks at 60 Hz to settle before the next window starts rasterizing.
enum uint defaultThemeQueueInterWindowDelayMs = 50;

/// Short grace period before a non-foreground window grabs an idle queue slot, giving
/// the foreground window time to claim priority 0 during a broadcast wave.
enum uint defaultThemeQueueIntakeGraceMs = 25;

/// Safety lease timeout so a hung or crashed process can never wedge the queue.
enum uint defaultThemeQueueLeaseTimeoutMs = 900;

/// Debounce window coalescing Windows' repeated `WM_SETTINGCHANGE("ImmersiveColorSet")` bursts.
enum uint defaultSettingChangeDebounceMs = 80;

/// Maximum concurrent tracked windows in the shared-memory queue table.
enum size_t maxThemeQueueSlots = 64;

/// Magic header (`"DTQ1"`) and schema version for the shared-memory queue.
enum uint themeQueueMagic = 0x44545131;
enum uint themeQueueSchemaVersion = 1;

enum ThemeQueueSlotState : ubyte
{
    empty  = 0,
    queued = 1,
    active = 2,
}

enum ThemeQueuePriority : ubyte
{
    foreground = 0,
    visible    = 1,
    background = 2,
}

/// Fixed 64-byte slot laid out identically across every DUI process.
align(8) struct ThemeQueueSlot
{
    uint pid;
    uint zOrderRank;
    ulong hwnd;
    ulong enqueuedTickMs;
    ulong targetRevision;
    ubyte state;       /// `ThemeQueueSlotState`
    ubyte priority;    /// `ThemeQueuePriority`
    ubyte targetDark;  /// 0 = light, 1 = dark
    ubyte[5] reserved;
    ulong[3] pad;
}
static assert(ThemeQueueSlot.sizeof == 64);

/// Shared-memory state guarded by a named Win32 mutex.
align(8) struct ThemeQueueSharedState
{
    uint magic;
    uint version_;
    uint activeSlot;
    uint interWindowDelayMs;
    uint intakeGraceMs;
    uint leaseTimeoutMs;
    ulong activeLeaseUntilMs;
    ulong nextAllowedStartMs;
    ulong globalRevision;
    ThemeQueueSlot[maxThemeQueueSlots] slots;
}

/// Callback invoked when this window acquires the active queue slot and should begin its lerp.
alias ThemeTurnStartFn = void delegate(bool targetDark, float lerpDurationMs) @trusted;

/// Optional predicate checking whether `(pid, hwnd)` is still alive.
alias ThemeQueueAliveFn = bool delegate(uint pid, ulong hwnd) @trusted nothrow;

/// Initialize shared queue state to clean defaults.
void initThemeQueueState(
    ref ThemeQueueSharedState st,
    uint interWindowDelayMs = defaultThemeQueueInterWindowDelayMs,
    uint intakeGraceMs = defaultThemeQueueIntakeGraceMs,
    uint leaseTimeoutMs = defaultThemeQueueLeaseTimeoutMs) @safe @nogc nothrow
{
    st = ThemeQueueSharedState.init;
    st.magic = themeQueueMagic;
    st.version_ = themeQueueSchemaVersion;
    st.activeSlot = uint.max;
    st.interWindowDelayMs = interWindowDelayMs;
    st.intakeGraceMs = intakeGraceMs;
    st.leaseTimeoutMs = leaseTimeoutMs;
}

private int findSlot(const ref ThemeQueueSharedState st, uint pid, ulong hwnd) @safe @nogc pure nothrow
{
    foreach (i; 0 .. maxThemeQueueSlots)
    {
        if (st.slots[i].state != ThemeQueueSlotState.empty
            && st.slots[i].pid == pid && st.slots[i].hwnd == hwnd)
            return cast(int) i;
    }
    return -1;
}

/// Remove dead slots and expire timed-out active leases so the queue can never stall.
void pruneThemeQueue(
    ref ThemeQueueSharedState st,
    ulong nowMs,
    ThemeQueueAliveFn isAlive = null) @trusted nothrow
{
    if (st.activeSlot < maxThemeQueueSlots)
    {
        const s = st.slots[st.activeSlot];
        bool dead = s.state != ThemeQueueSlotState.active;
        if (!dead && nowMs >= st.activeLeaseUntilMs)
            dead = true;
        if (!dead && isAlive !is null && !isAlive(s.pid, s.hwnd))
            dead = true;
        if (dead)
        {
            st.slots[st.activeSlot] = ThemeQueueSlot.init;
            st.activeSlot = uint.max;
            st.activeLeaseUntilMs = 0;
        }
    }
    else if (st.activeSlot != uint.max)
    {
        st.activeSlot = uint.max;
        st.activeLeaseUntilMs = 0;
    }

    foreach (i; 0 .. maxThemeQueueSlots)
    {
        auto slot = st.slots[i];
        if (slot.state == ThemeQueueSlotState.empty)
            continue;
        if (isAlive !is null && !isAlive(slot.pid, slot.hwnd))
        {
            st.slots[i] = ThemeQueueSlot.init;
            if (st.activeSlot == cast(uint) i)
            {
                st.activeSlot = uint.max;
                st.activeLeaseUntilMs = 0;
            }
        }
    }
}

/// Enqueue or coalesce a theme transition request for `(pid, hwnd)`.
/// Returns the slot index, or `-1` if the table is completely full.
int enqueueThemeTransition(
    ref ThemeQueueSharedState st,
    uint pid,
    ulong hwnd,
    ThemeQueuePriority prio,
    uint zOrderRank,
    bool targetDark,
    ulong nowMs,
    ThemeQueueAliveFn isAlive = null) @trusted nothrow
{
    pruneThemeQueue(st, nowMs, isAlive);

    const existing = findSlot(st, pid, hwnd);
    if (existing >= 0)
    {
        auto slot = &st.slots[existing];
        slot.targetDark = targetDark ? 1 : 0;
        slot.targetRevision = ++st.globalRevision;
        if (slot.state == ThemeQueueSlotState.queued)
        {
            slot.priority = cast(ubyte) prio;
            slot.zOrderRank = zOrderRank;
            if (prio == ThemeQueuePriority.foreground)
                slot.enqueuedTickMs = nowMs;
        }
        return existing;
    }

    foreach (i; 0 .. maxThemeQueueSlots)
    {
        if (st.slots[i].state == ThemeQueueSlotState.empty)
        {
            ThemeQueueSlot slot;
            slot.pid = pid;
            slot.hwnd = hwnd;
            slot.priority = cast(ubyte) prio;
            slot.zOrderRank = zOrderRank;
            slot.enqueuedTickMs = nowMs;
            slot.targetRevision = ++st.globalRevision;
            slot.state = ThemeQueueSlotState.queued;
            slot.targetDark = targetDark ? 1 : 0;
            st.slots[i] = slot;
            return cast(int) i;
        }
    }
    return -1;
}

private bool isBetterSlot(const ref ThemeQueueSlot a, const ref ThemeQueueSlot b) @safe @nogc pure nothrow
{
    if (a.priority != b.priority)
        return a.priority < b.priority;
    if (a.zOrderRank != b.zOrderRank)
        return a.zOrderRank < b.zOrderRank;
    if (a.enqueuedTickMs != b.enqueuedTickMs)
        return a.enqueuedTickMs < b.enqueuedTickMs;
    return a.targetRevision < b.targetRevision;
}

/// Choose the highest-priority eligible queued slot.
/// When `enforceIntakeGrace` is true, non-foreground windows wait `intakeGraceMs` if the wave
/// has not yet begun (so the foreground window can claim priority 0 even if notified slightly late).
int pickBestQueuedSlot(
    const ref ThemeQueueSharedState st,
    ulong nowMs,
    bool enforceIntakeGrace = true) @safe @nogc pure nothrow
{
    const bool waveUnderway = (st.nextAllowedStartMs > 0 && nowMs >= st.nextAllowedStartMs);
    int best = -1;
    foreach (i; 0 .. maxThemeQueueSlots)
    {
        const slot = st.slots[i];
        if (slot.state != ThemeQueueSlotState.queued)
            continue;
        if (enforceIntakeGrace && !waveUnderway && slot.priority > ThemeQueuePriority.foreground)
        {
            if (nowMs < slot.enqueuedTickMs + st.intakeGraceMs)
                continue;
        }
        if (best < 0 || isBetterSlot(slot, st.slots[best]))
            best = cast(int) i;
    }
    return best;
}

/// Attempt to acquire the active transition turn for `(pid, hwnd)`.
/// Returns `true` when this window may start (or already owns) its lerp.
bool tryAcquireThemeTurn(
    ref ThemeQueueSharedState st,
    uint pid,
    ulong hwnd,
    ulong nowMs,
    out ulong waitMsOut,
    out bool targetDarkOut,
    ThemeQueueAliveFn isAlive = null) @trusted nothrow
{
    waitMsOut = 0;
    targetDarkOut = false;
    pruneThemeQueue(st, nowMs, isAlive);

    if (st.activeSlot != uint.max)
    {
        const active = st.slots[st.activeSlot];
        if (active.pid == pid && active.hwnd == hwnd)
        {
            targetDarkOut = active.targetDark != 0;
            return true;
        }
        waitMsOut = 20;
        return false;
    }

    if (nowMs < st.nextAllowedStartMs)
    {
        waitMsOut = st.nextAllowedStartMs - nowMs;
        return false;
    }

    const myIdx = findSlot(st, pid, hwnd);
    if (myIdx < 0)
        return false;

    const best = pickBestQueuedSlot(st, nowMs, true);
    if (best < 0)
    {
        const mine = st.slots[myIdx];
        const ulong readyAt = mine.enqueuedTickMs + st.intakeGraceMs;
        waitMsOut = readyAt > nowMs ? (readyAt - nowMs) : 1;
        return false;
    }

    if (best == myIdx)
    {
        st.slots[myIdx].state = ThemeQueueSlotState.active;
        st.activeSlot = cast(uint) myIdx;
        st.activeLeaseUntilMs = nowMs + st.leaseTimeoutMs;
        targetDarkOut = st.slots[myIdx].targetDark != 0;
        return true;
    }

    waitMsOut = 25;
    return false;
}

/// Release the active turn for `(pid, hwnd)`, set the inter-window cooldown timestamp,
/// and return the `hwnd` of the next best queued window (or `0` if empty).
ulong completeThemeTurn(
    ref ThemeQueueSharedState st,
    uint pid,
    ulong hwnd,
    ulong nowMs,
    out uint nextDelayMs,
    ThemeQueueAliveFn isAlive = null) @trusted nothrow
{
    nextDelayMs = st.interWindowDelayMs;
    pruneThemeQueue(st, nowMs, isAlive);

    const idx = findSlot(st, pid, hwnd);
    if (idx >= 0)
    {
        const wasActive = (st.activeSlot == cast(uint) idx);
        st.slots[idx] = ThemeQueueSlot.init;
        if (wasActive)
        {
            st.activeSlot = uint.max;
            st.activeLeaseUntilMs = 0;
            st.nextAllowedStartMs = nowMs + st.interWindowDelayMs;
        }
    }

    if (st.activeSlot != uint.max)
        return 0;

    const nextIdx = pickBestQueuedSlot(st, nowMs, false);
    if (nextIdx >= 0)
        return st.slots[nextIdx].hwnd;
    // Queue drained: reset wave marker so the next wave starts with a fresh intake grace window.
    st.nextAllowedStartMs = nowMs + st.interWindowDelayMs;
    return 0;
}

/// Remove `(pid, hwnd)` from the queue on window close/destroy.
/// Returns the next queued `hwnd` to wake if this window released the active slot.
ulong cancelThemeWindow(
    ref ThemeQueueSharedState st,
    uint pid,
    ulong hwnd,
    ulong nowMs,
    ThemeQueueAliveFn isAlive = null) @trusted nothrow
{
    pruneThemeQueue(st, nowMs, isAlive);
    const idx = findSlot(st, pid, hwnd);
    if (idx < 0)
        return 0;

    const wasActive = (st.activeSlot == cast(uint) idx);
    st.slots[idx] = ThemeQueueSlot.init;
    if (wasActive)
    {
        st.activeSlot = uint.max;
        st.activeLeaseUntilMs = 0;
        const nextIdx = pickBestQueuedSlot(st, nowMs, false);
        return nextIdx >= 0 ? st.slots[nextIdx].hwnd : 0;
    }
    return 0;
}

version (Windows)
{
    import core.sys.windows.windows;
    import std.utf : toUTF16z;

    pragma(lib, "user32");
    pragma(lib, "gdi32");
    pragma(lib, "kernel32");

    private enum DWORD WS_EX_LAYERED_ = 0x00080000;
    private enum DWORD WS_EX_TOOLWINDOW_ = 0x00000080;
    private enum DWORD WS_EX_NOACTIVATE_ = 0x08000000;
    private enum DWORD WS_POPUP_ = 0x80000000;
    private enum DWORD LWA_ALPHA_ = 0x00000002;
    private enum UINT SWP_NOSIZE_ = 0x0001;
    private enum UINT SWP_NOMOVE_ = 0x0002;
    private enum UINT SWP_NOZORDER_ = 0x0004;
    private enum UINT SWP_NOACTIVATE_ = 0x0010;
    private enum UINT SWP_SHOWWINDOW_ = 0x0040;
    private enum UINT SWP_NOOWNERZORDER_ = 0x0200;
    private enum uint GW_HWNDPREV_ = 3;
    private enum int WM_MOUSEACTIVATE_ = 0x0021;
    private enum int MA_NOACTIVATE_ = 3;
    private enum int WM_ERASEBKGND_ = 0x0014;
    private enum int WM_DESTROY_ = 0x0002;
    private enum int WM_TIMER_ = 0x0113;
    private enum int GWLP_USERDATA_ = -21;
    private enum DWORD PAGE_READWRITE_ = 0x04;
    private enum DWORD FILE_MAP_ALL_ACCESS_ = 0xF001F;
    private enum DWORD WAIT_OBJECT_0_ = 0x00000000;
    private enum DWORD WAIT_ABANDONED_ = 0x00000080;
    private enum DWORD DWMWA_EXTENDED_FRAME_BOUNDS_ = 9;
    private enum uint ERROR_ALREADY_EXISTS_ = 183;
    private enum ubyte curtainAlphaByte = 196; // ~77% opaque flat veil

    private extern (Windows) nothrow @nogc
    {
        alias DwmGetWindowAttributeFn = HRESULT function(HWND, DWORD, PVOID, DWORD);
        ulong GetTickCount64();
        BOOL SetLayeredWindowAttributes(HWND, COLORREF, BYTE, DWORD);
        HWND GetWindow(HWND, UINT);
        HWND GetForegroundWindow();
        BOOL IsWindow(HWND);
        BOOL IsWindowVisible(HWND);
        BOOL IsIconic(HWND);
        BOOL IsWindowEnabled(HWND);
        BOOL EnableWindow(HWND, BOOL);
        UINT RegisterWindowMessageW(LPCWSTR);
        BOOL PostMessageW(HWND, UINT, WPARAM, LPARAM);
        HANDLE CreateFileMappingW(HANDLE, LPSECURITY_ATTRIBUTES, DWORD, DWORD, DWORD, LPCWSTR);
        LPVOID MapViewOfFile(HANDLE, DWORD, DWORD, DWORD, SIZE_T);
        BOOL UnmapViewOfFile(LPCVOID);
        HANDLE CreateMutexW(LPSECURITY_ATTRIBUTES, BOOL, LPCWSTR);
        DWORD WaitForSingleObject(HANDLE, DWORD);
        BOOL ReleaseMutex(HANDLE);
        DWORD GetCurrentProcessId();
        UINT_PTR SetTimer(HWND, UINT_PTR, UINT, TIMERPROC);
        BOOL KillTimer(HWND, UINT_PTR);
        HBRUSH CreateSolidBrush(COLORREF);
        int FillRect(HDC, const(RECT)*, HBRUSH);
        HMODULE LoadLibraryW(LPCWSTR);
        FARPROC GetProcAddress(HMODULE, LPCSTR);
        version (Win64)
        {
            LONG_PTR SetWindowLongPtrW(HWND, int, LONG_PTR);
            LONG_PTR GetWindowLongPtrW(HWND, int);
        }
        else
        {
            LONG SetWindowLongW(HWND, int, LONG);
            LONG GetWindowLongW(HWND, int);
        }
    }

    private __gshared bool gCurtainClassRegistered;
    private __gshared bool gDwmAttrProbed;
    private __gshared DwmGetWindowAttributeFn gDwmGetWindowAttribute;
    private __gshared HBRUSH gDarkCurtainBrush;
    private __gshared HBRUSH gLightCurtainBrush;

    private LONG_PTR getCurtainDarkFlag(HWND hwnd) @trusted @nogc nothrow
    {
        version (Win64)
            return GetWindowLongPtrW(hwnd, GWLP_USERDATA_);
        else
            return GetWindowLongW(hwnd, GWLP_USERDATA_);
    }

    private void setCurtainDarkFlag(HWND hwnd, bool isDark) @trusted @nogc nothrow
    {
        const LONG_PTR v = isDark ? 1 : 0;
        version (Win64)
            SetWindowLongPtrW(hwnd, GWLP_USERDATA_, v);
        else
            SetWindowLongW(hwnd, GWLP_USERDATA_, cast(LONG) v);
    }

    private void ensureCurtainResources() @trusted nothrow
    {
        if (!gDwmAttrProbed)
        {
            gDwmAttrProbed = true;
            if (auto h = LoadLibraryW("dwmapi.dll"w.ptr))
                gDwmGetWindowAttribute = cast(DwmGetWindowAttributeFn) GetProcAddress(h, "DwmGetWindowAttribute");
        }
        if (gDarkCurtainBrush is null)
            gDarkCurtainBrush = CreateSolidBrush(RGB(20, 20, 25));
        if (gLightCurtainBrush is null)
            gLightCurtainBrush = CreateSolidBrush(RGB(244, 245, 248));
    }

    private extern (Windows) LRESULT curtainWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        switch (msg)
        {
        case WM_ERASEBKGND_:
            return 1;
        case WM_MOUSEACTIVATE_:
            return MA_NOACTIVATE_;
        case WM_PAINT:
            {
                ensureCurtainResources();
                PAINTSTRUCT ps;
                HDC dc = BeginPaint(hwnd, &ps);
                RECT rc;
                GetClientRect(hwnd, &rc);
                const bool dark = getCurtainDarkFlag(hwnd) != 0;
                HBRUSH br = dark ? gDarkCurtainBrush : gLightCurtainBrush;
                if (br !is null)
                    FillRect(dc, &rc, br);
                EndPaint(hwnd, &ps);
            }
            return 0;
        default:
            break;
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    private void registerCurtainClass() @trusted nothrow
    {
        if (gCurtainClassRegistered)
            return;
        auto hInst = GetModuleHandleW(null);
        WNDCLASSEXW wc;
        wc.cbSize = WNDCLASSEXW.sizeof;
        wc.lpfnWndProc = &curtainWndProc;
        wc.hInstance = hInst;
        wc.hCursor = LoadCursorW(null, IDC_WAIT);
        wc.lpszClassName = "DuiThemeTransitionCurtainWnd"w.ptr;
        RegisterClassExW(&wc);
        gCurtainClassRegistered = true;
    }

    private bool queryOwnerBounds(HWND ownerHwnd, out RECT rc) @trusted nothrow
    {
        ensureCurtainResources();
        if (gDwmGetWindowAttribute !is null)
        {
            if (gDwmGetWindowAttribute(ownerHwnd, DWMWA_EXTENDED_FRAME_BOUNDS_, &rc, RECT.sizeof) == 0)
            {
                if (rc.right > rc.left && rc.bottom > rc.top)
                    return true;
            }
        }
        return GetWindowRect(ownerHwnd, &rc) != 0 && rc.right > rc.left && rc.bottom > rc.top;
    }

    /// Ultra-cheap translucent owned popup veil drawn with a single GDI `FillRect`.
    struct ThemeTransitionCurtain
    {
        private HWND _hwnd;
        private bool _visible;
        private bool _isDark;

        bool visible() const @safe @nogc pure nothrow { return _visible; }

        void show(HWND ownerHwnd, bool currentlyDark) @trusted nothrow
        {
            if (ownerHwnd is null || !IsWindow(ownerHwnd))
                return;
            ensureCurtainResources();
            registerCurtainClass();

            RECT rc;
            if (!queryOwnerBounds(ownerHwnd, rc))
                return;
            const int w = rc.right - rc.left;
            const int h = rc.bottom - rc.top;

            if (_hwnd is null || !IsWindow(_hwnd))
            {
                auto hInst = GetModuleHandleW(null);
                _hwnd = CreateWindowExW(
                    WS_EX_LAYERED_ | WS_EX_TOOLWINDOW_ | WS_EX_NOACTIVATE_,
                    "DuiThemeTransitionCurtainWnd"w.ptr,
                    ""w.ptr,
                    WS_POPUP_,
                    rc.left, rc.top, w, h,
                    ownerHwnd, null, hInst, null);
                if (_hwnd is null)
                    return;
                SetLayeredWindowAttributes(_hwnd, 0, curtainAlphaByte, LWA_ALPHA_);
            }

            _isDark = currentlyDark;
            setCurtainDarkFlag(_hwnd, currentlyDark);

            // Place strictly above `ownerHwnd` without jumping above unrelated foreground windows.
            HWND prev = GetWindow(ownerHwnd, GW_HWNDPREV_);
            UINT flags = SWP_NOACTIVATE_ | SWP_NOOWNERZORDER_ | SWP_SHOWWINDOW_;
            HWND insertAfter = cast(HWND) 0; // HWND_TOP
            if (prev == _hwnd)
                flags |= SWP_NOZORDER_;
            else if (prev !is null)
                insertAfter = prev;

            SetWindowPos(_hwnd, insertAfter, rc.left, rc.top, w, h, flags);
            InvalidateRect(_hwnd, null, FALSE);
            UpdateWindow(_hwnd);
            _visible = true;
        }

        void hide() @trusted nothrow
        {
            if (_hwnd !is null && IsWindow(_hwnd))
                ShowWindow(_hwnd, SW_HIDE);
            _visible = false;
        }

        void destroy() @trusted nothrow
        {
            if (_hwnd !is null)
            {
                if (IsWindow(_hwnd))
                    DestroyWindow(_hwnd);
                _hwnd = null;
            }
            _visible = false;
        }
    }

    private bool win32IsWindowAlive(uint, ulong hwndVal) @trusted nothrow
    {
        if (hwndVal == 0)
            return false;
        return IsWindow(cast(HWND) hwndVal) != 0;
    }

    private ThemeQueueAliveFn win32AliveDelegate() @trusted nothrow
    {
        import std.functional : toDelegate;
        return toDelegate(&win32IsWindowAlive);
    }

    private bool lParamIsThemeChange(ptrdiff_t lp) @trusted nothrow
    {
        if (lp == 0)
            return true;
        auto wstr = cast(const(wchar)*) lp;
        const target = "ImmersiveColorSet"w;
        foreach (i; 0 .. target.length)
        {
            if (wstr[i] != target[i])
                return false;
        }
        return wstr[target.length] == 0;
    }

    /// Per-window client participating in the cross-process staggered theme transition queue.
    final class ThemeTransitionCoordinator
    {
        private enum UINT_PTR TIMER_THEME_QUEUE_POLL = 0x5451_0001;
        private enum UINT_PTR TIMER_THEME_TURN_GUARD = 0x5451_0002;

        private HWND _hwnd;
        private ThemeTurnStartFn _onStartTurn;
        private string _queueNamespace;
        private uint _interWindowDelayMs;
        private float _lerpDurationMs;
        private UINT _wakeMsg;
        private uint _pid;

        private HANDLE _hMutex;
        private HANDLE _hMap;
        private ThemeQueueSharedState* _shared;

        private ThemeTransitionCurtain _curtain;
        private bool _attached;
        private bool _inQueue;
        private bool _activeTurn;
        private bool _disabledOwner;
        private bool _wasOwnerEnabled;
        private bool _hasLastAppliedDark;
        private bool _lastAppliedDark;
        private bool _pendingDark;
        private bool _hasPendingRequeue;
        private bool _pendingRequeueDark;
        private ulong _turnStartedTickMs;
        private ulong _lastSettingChangeTickMs;
        private bool _lastSettingChangeDark;

        /// Optional telemetry hook fired when this window actually starts its lerp turn.
        void delegate(bool targetDark, bool wasQueued, ulong waitDurationMs) @trusted onTurnTelemetry;
        /// Local enqueue timestamp for telemetry.
        private ulong _localEnqueuedMs;
        private bool _wasQueuedForTurn;

        this(
            void* nativeHwnd,
            ThemeTurnStartFn onStartTurn,
            string queueNamespace = "Dui.ThemeTransitionQueue.v1",
            uint interWindowDelayMs = defaultThemeQueueInterWindowDelayMs,
            float lerpDurationMs = defaultThemeTransitionLerpMs) @trusted
        {
            _hwnd = cast(HWND) nativeHwnd;
            _onStartTurn = onStartTurn;
            _queueNamespace = queueNamespace.length ? queueNamespace : "Dui.ThemeTransitionQueue.v1";
            _interWindowDelayMs = interWindowDelayMs;
            _lerpDurationMs = lerpDurationMs > 0f ? lerpDurationMs : defaultThemeTransitionLerpMs;
            _pid = GetCurrentProcessId();

            if (_hwnd !is null && IsWindow(_hwnd))
            {
                _wakeMsg = RegisterWindowMessageW((_queueNamespace ~ ".Wake").toUTF16z);
                openSharedQueue();
                _attached = (_shared !is null && _hMutex !is null);
            }
        }

        ~this() @trusted nothrow
        {
            detach();
        }

        bool isActiveTurn() const @safe @nogc pure nothrow { return _activeTurn; }
        bool isQueued() const @safe @nogc pure nothrow { return _inQueue; }
        bool isCurtainVisible() const @safe @nogc pure nothrow { return _curtain.visible(); }
        float lerpDurationMs() const @safe @nogc pure nothrow { return _lerpDurationMs; }

        void setLerpDurationMs(float ms) @safe @nogc nothrow
        {
            _lerpDurationMs = ms > 0f ? ms : defaultThemeTransitionLerpMs;
        }

        /// Seed the window's initial dark/light state so redundant first OS broadcasts are skipped.
        void setCurrentDark(bool isDark) @safe @nogc nothrow
        {
            _lastAppliedDark = isDark;
            _hasLastAppliedDark = true;
        }

        /// Update the shared inter-window cooldown delay across all processes in this namespace.
        void setInterWindowDelayMs(uint ms) @trusted nothrow
        {
            _interWindowDelayMs = ms;
            if (!lockQueue())
                return;
            scope (exit) unlockQueue();
            if (_shared !is null)
                _shared.interWindowDelayMs = ms;
        }

        /// Enqueue a theme transition request.
        /// Foreground windows normally start immediately with no curtain or input disable.
        /// Other visible windows immediately throw up the cheap curtain and disable input until their turn.
        void enqueueTransition(bool targetDark, bool forceEvenIfSame = false) @trusted
        {
            if (!_attached || _hwnd is null || !IsWindow(_hwnd))
            {
                if (_onStartTurn !is null)
                    _onStartTurn(targetDark, _lerpDurationMs);
                return;
            }

            if (!forceEvenIfSame && _hasLastAppliedDark && targetDark == _lastAppliedDark && !_inQueue && !_activeTurn)
                return;

            // If this window is currently mid-lerp and gets a newer opposite target, remember it for right after.
            if (_activeTurn)
            {
                if (targetDark != _pendingDark || forceEvenIfSame)
                {
                    _hasPendingRequeue = true;
                    _pendingRequeueDark = targetDark;
                }
                return;
            }

            const prio = computePriority();
            const uint zRank = prio == ThemeQueuePriority.foreground ? 0
                : (prio == ThemeQueuePriority.visible ? computeZOrderRank() : 64);
            const ulong nowMs = GetTickCount64();

            bool acquired = false;
            ulong waitMs = 0;
            bool acquiredDark = targetDark;

            if (lockQueue())
            {
                scope (exit) unlockQueue();
                if (_shared !is null)
                {
                    // Ensure shared state stays valid if newly mapped
                    if (_shared.magic != themeQueueMagic || _shared.version_ != themeQueueSchemaVersion)
                        initThemeQueueState(*_shared, _interWindowDelayMs);

                    const int slotIdx = enqueueThemeTransition(
                        *_shared, _pid, cast(ulong) _hwnd, prio, zRank, targetDark, nowMs, win32AliveDelegate());
                    if (slotIdx >= 0)
                    {
                        _inQueue = true;
                        _pendingDark = targetDark;
                        acquired = tryAcquireThemeTurn(
                            *_shared, _pid, cast(ulong) _hwnd, nowMs, waitMs, acquiredDark, win32AliveDelegate());
                    }
                }
            }
            else
            {
                // Fallback if mutex couldn't be acquired promptly: apply directly rather than hanging.
                beginMyTurn(targetDark, false, 0);
                return;
            }

            if (acquired)
            {
                beginMyTurn(acquiredDark, false, 0);
                return;
            }

            _localEnqueuedMs = nowMs;
            _wasQueuedForTurn = true;

            if (prio == ThemeQueuePriority.visible)
                engageCurtainAndDisable(targetDark);

            const UINT pollMs = cast(UINT) clamp(waitMs > 0 ? waitMs : 25UL, 15UL, 60UL);
            SetTimer(_hwnd, TIMER_THEME_QUEUE_POLL, pollMs, null);
        }

        /// Filter and debounce Win32 `WM_SETTINGCHANGE` messages for `ImmersiveColorSet`.
        bool handleSystemSettingChange(ptrdiff_t lParam, bool currentSystemDark) @trusted
        {
            if (!lParamIsThemeChange(lParam))
                return false;

            const ulong nowMs = GetTickCount64();
            if (_lastSettingChangeTickMs > 0
                && currentSystemDark == _lastSettingChangeDark
                && (nowMs - _lastSettingChangeTickMs) < defaultSettingChangeDebounceMs)
            {
                return true;
            }
            _lastSettingChangeTickMs = nowMs;
            _lastSettingChangeDark = currentSystemDark;
            enqueueTransition(currentSystemDark);
            return true;
        }

        /// Handle queue wake messages, timers, and cleanup on `WM_DESTROY`.
        /// Returns `true` only when the message was exclusively consumed by the coordinator.
        bool handleWin32Message(uint msg, size_t wp, ptrdiff_t) @trusted
        {
            if (msg == WM_DESTROY_)
            {
                detach();
                return false; // Let host run its own WM_DESTROY handler.
            }

            if (_wakeMsg != 0 && msg == _wakeMsg)
            {
                attemptAcquireTurn();
                return true;
            }

            if (msg == WM_TIMER_)
            {
                if (wp == TIMER_THEME_QUEUE_POLL)
                {
                    attemptAcquireTurn();
                    return true;
                }
                if (wp == TIMER_THEME_TURN_GUARD)
                {
                    if (_activeTurn)
                    {
                        const ulong elapsed = GetTickCount64() - _turnStartedTickMs;
                        const ulong maxTurnMs = cast(ulong) _lerpDurationMs + 120UL;
                        if (elapsed >= maxTurnMs)
                            notifyTransitionFinished();
                    }
                    else
                    {
                        KillTimer(_hwnd, TIMER_THEME_TURN_GUARD);
                    }
                    return true;
                }
            }

            return false;
        }

        /// Report whether the app's theme lerp animation is still running.
        /// Call from `WM_APP_FRAME_TICK` / `WM_PAINT` after ticking animations.
        void updateAnimationState(bool stillAnimating) @trusted
        {
            if (_activeTurn && !stillAnimating)
                notifyTransitionFinished();
        }

        /// Explicitly mark the current window's lerp turn as finished and wake the next window.
        void notifyTransitionFinished() @trusted
        {
            if (!_activeTurn)
                return;

            if (_hwnd !is null && IsWindow(_hwnd))
                KillTimer(_hwnd, TIMER_THEME_TURN_GUARD);

            _activeTurn = false;
            _inQueue = false;
            _lastAppliedDark = _pendingDark;
            _hasLastAppliedDark = true;

            ulong nextHwnd = 0;
            const ulong nowMs = GetTickCount64();
            uint nextDelayMs = _interWindowDelayMs;
            if (lockQueue())
            {
                scope (exit) unlockQueue();
                if (_shared !is null)
                    nextHwnd = completeThemeTurn(*_shared, _pid, cast(ulong) _hwnd, nowMs, nextDelayMs, win32AliveDelegate());
            }

            if (nextHwnd != 0 && _wakeMsg != 0)
                PostMessageW(cast(HWND) nextHwnd, _wakeMsg, 0, 0);

            if (_hasPendingRequeue)
            {
                const bool nextTarget = _pendingRequeueDark;
                _hasPendingRequeue = false;
                enqueueTransition(nextTarget, true);
            }
        }

        /// Always restore owner window enabled state, destroy curtain, kill timers, and release queue slot.
        void detach() @trusted nothrow
        {
            try
            {
                if (_hwnd !is null && IsWindow(_hwnd))
                {
                    KillTimer(_hwnd, TIMER_THEME_QUEUE_POLL);
                    KillTimer(_hwnd, TIMER_THEME_TURN_GUARD);
                }
            }
            catch (Exception) {}

            restoreCurtainAndEnable();

            if (_attached && _shared !is null && _hMutex !is null)
            {
                ulong nextHwnd = 0;
                if (lockQueue())
                {
                    nextHwnd = cancelThemeWindow(*_shared, _pid, cast(ulong) _hwnd, GetTickCount64(), win32AliveDelegate());
                    unlockQueue();
                }
                if (nextHwnd != 0 && _wakeMsg != 0)
                    PostMessageW(cast(HWND) nextHwnd, _wakeMsg, 0, 0);
            }

            _attached = false;
            _inQueue = false;
            _activeTurn = false;
            _hasPendingRequeue = false;

            if (_shared !is null)
            {
                UnmapViewOfFile(_shared);
                _shared = null;
            }
            if (_hMap !is null)
            {
                CloseHandle(_hMap);
                _hMap = null;
            }
            if (_hMutex !is null)
            {
                CloseHandle(_hMutex);
                _hMutex = null;
            }
        }

        private void openSharedQueue() @trusted nothrow
        {
            try
            {
                const mutexName = "Local\\" ~ _queueNamespace ~ ".Mutex";
                const mapName = "Local\\" ~ _queueNamespace;
                _hMutex = CreateMutexW(null, FALSE, mutexName.toUTF16z);
                if (_hMutex is null)
                    return;

                _hMap = CreateFileMappingW(
                    INVALID_HANDLE_VALUE, null, PAGE_READWRITE_,
                    0, cast(DWORD) ThemeQueueSharedState.sizeof, mapName.toUTF16z);
                const bool created = (_hMap !is null && GetLastError() != ERROR_ALREADY_EXISTS_);
                if (_hMap is null)
                {
                    CloseHandle(_hMutex);
                    _hMutex = null;
                    return;
                }

                _shared = cast(ThemeQueueSharedState*) MapViewOfFile(
                    _hMap, FILE_MAP_ALL_ACCESS_, 0, 0, ThemeQueueSharedState.sizeof);
                if (_shared is null)
                {
                    CloseHandle(_hMap);
                    CloseHandle(_hMutex);
                    _hMap = null;
                    _hMutex = null;
                    return;
                }

                if (lockQueue())
                {
                    if (created || _shared.magic != themeQueueMagic || _shared.version_ != themeQueueSchemaVersion)
                        initThemeQueueState(*_shared, _interWindowDelayMs);
                    unlockQueue();
                }
            }
            catch (Exception)
            {
            }
        }

        private bool lockQueue() @trusted nothrow
        {
            if (_hMutex is null)
                return false;
            const DWORD rc = WaitForSingleObject(_hMutex, 50);
            return rc == WAIT_OBJECT_0_ || rc == WAIT_ABANDONED_;
        }

        private void unlockQueue() @trusted nothrow
        {
            if (_hMutex !is null)
                ReleaseMutex(_hMutex);
        }

        private ThemeQueuePriority computePriority() @trusted nothrow
        {
            if (_hwnd is null || !IsWindow(_hwnd))
                return ThemeQueuePriority.background;
            if (GetForegroundWindow() == _hwnd)
                return ThemeQueuePriority.foreground;
            if (IsWindowVisible(_hwnd) && !IsIconic(_hwnd))
                return ThemeQueuePriority.visible;
            return ThemeQueuePriority.background;
        }

        private uint computeZOrderRank() @trusted nothrow
        {
            uint rank = 1;
            HWND cur = _hwnd;
            foreach (_; 0 .. 63)
            {
                cur = GetWindow(cur, GW_HWNDPREV_);
                if (cur is null)
                    break;
                if (IsWindowVisible(cur) && !IsIconic(cur))
                    rank++;
            }
            return rank;
        }

        private void engageCurtainAndDisable(bool targetDark) @trusted nothrow
        {
            if (_hwnd is null || !IsWindow(_hwnd))
                return;
            if (!_disabledOwner)
            {
                _wasOwnerEnabled = IsWindowEnabled(_hwnd) != 0;
                EnableWindow(_hwnd, FALSE);
                _disabledOwner = true;
            }
            const bool currentlyDark = _hasLastAppliedDark ? _lastAppliedDark : !targetDark;
            if (!_curtain.visible())
                _curtain.show(_hwnd, currentlyDark);
        }

        private void restoreCurtainAndEnable() @trusted nothrow
        {
            _curtain.destroy();
            if (_disabledOwner)
            {
                if (_wasOwnerEnabled && _hwnd !is null && IsWindow(_hwnd))
                    EnableWindow(_hwnd, TRUE);
                _disabledOwner = false;
                _wasOwnerEnabled = false;
            }
        }

        private void attemptAcquireTurn() @trusted
        {
            if (!_attached || !_inQueue || _activeTurn || _hwnd is null || !IsWindow(_hwnd))
                return;

            const ulong nowMs = GetTickCount64();
            bool acquired = false;
            ulong waitMs = 25;
            bool targetDark = _pendingDark;

            if (lockQueue())
            {
                scope (exit) unlockQueue();
                if (_shared !is null)
                {
                    acquired = tryAcquireThemeTurn(
                        *_shared, _pid, cast(ulong) _hwnd, nowMs, waitMs, targetDark, win32AliveDelegate());
                }
            }

            if (acquired)
            {
                KillTimer(_hwnd, TIMER_THEME_QUEUE_POLL);
                const ulong waited = _wasQueuedForTurn && nowMs >= _localEnqueuedMs ? (nowMs - _localEnqueuedMs) : 0;
                beginMyTurn(targetDark, _wasQueuedForTurn, waited);
            }
            else
            {
                const UINT pollMs = cast(UINT) clamp(waitMs > 0 ? waitMs : 25UL, 15UL, 60UL);
                SetTimer(_hwnd, TIMER_THEME_QUEUE_POLL, pollMs, null);
            }
        }

        private void beginMyTurn(bool targetDark, bool wasQueued, ulong waitDurationMs) @trusted
        {
            _activeTurn = true;
            _inQueue = false;
            _pendingDark = targetDark;
            _wasQueuedForTurn = false;
            _turnStartedTickMs = GetTickCount64();

            // Remove curtain and re-enable window as its turn begins so the lerp is clearly visible.
            restoreCurtainAndEnable();

            if (_hwnd !is null && IsWindow(_hwnd))
            {
                const UINT guardMs = cast(UINT) clamp(cast(ulong) _lerpDurationMs + 140UL, 120UL, 1500UL);
                SetTimer(_hwnd, TIMER_THEME_TURN_GUARD, guardMs, null);
            }

            if (onTurnTelemetry !is null)
                onTurnTelemetry(targetDark, wasQueued, waitDurationMs);

            if (_onStartTurn !is null)
                _onStartTurn(targetDark, _lerpDurationMs);
        }
    }
}
else
{
    final class ThemeTransitionCoordinator
    {
        private ThemeTurnStartFn _onStartTurn;
        private float _lerpDurationMs;

        void delegate(bool targetDark, bool wasQueued, ulong waitDurationMs) @trusted onTurnTelemetry;

        this(
            void*,
            ThemeTurnStartFn onStartTurn,
            string = "Dui.ThemeTransitionQueue.v1",
            uint = defaultThemeQueueInterWindowDelayMs,
            float lerpDurationMs = defaultThemeTransitionLerpMs) @safe nothrow
        {
            _onStartTurn = onStartTurn;
            _lerpDurationMs = lerpDurationMs > 0f ? lerpDurationMs : defaultThemeTransitionLerpMs;
        }

        bool isActiveTurn() const @safe @nogc pure nothrow { return false; }
        bool isQueued() const @safe @nogc pure nothrow { return false; }
        bool isCurtainVisible() const @safe @nogc pure nothrow { return false; }
        float lerpDurationMs() const @safe @nogc pure nothrow { return _lerpDurationMs; }
        void setLerpDurationMs(float ms) @safe @nogc nothrow { _lerpDurationMs = ms > 0f ? ms : defaultThemeTransitionLerpMs; }
        void setCurrentDark(bool) @safe @nogc nothrow {}
        void setInterWindowDelayMs(uint) @safe @nogc nothrow {}

        void enqueueTransition(bool targetDark, bool = false) @trusted
        {
            if (_onStartTurn !is null)
                _onStartTurn(targetDark, _lerpDurationMs);
        }

        bool handleSystemSettingChange(ptrdiff_t, bool currentSystemDark) @trusted
        {
            enqueueTransition(currentSystemDark);
            return true;
        }

        bool handleWin32Message(uint, size_t, ptrdiff_t) @safe @nogc nothrow { return false; }
        void updateAnimationState(bool) @safe @nogc nothrow {}
        void notifyTransitionFinished() @safe @nogc nothrow {}
        void detach() @safe @nogc nothrow {}
    }
}

unittest
{
    // 1. Priority ordering: foreground (0) -> visible z-rank 1 -> visible z-rank 3 -> background (2)
    ThemeQueueSharedState st;
    initThemeQueueState(st, 50, 25, 900);

    enqueueThemeTransition(st, 100, 1001, ThemeQueuePriority.background, 64, true, 0);
    enqueueThemeTransition(st, 101, 1002, ThemeQueuePriority.visible, 3, true, 0);
    enqueueThemeTransition(st, 102, 1003, ThemeQueuePriority.visible, 1, true, 0);
    enqueueThemeTransition(st, 103, 1004, ThemeQueuePriority.foreground, 0, true, 0);

    ulong waitMs;
    bool dark;
    assert(!tryAcquireThemeTurn(st, 102, 1003, 5, waitMs, dark)); // waiting on intake grace & fg
    assert(tryAcquireThemeTurn(st, 103, 1004, 5, waitMs, dark));  // foreground wins immediately at t=5
    assert(dark);

    // 2. Strict sequential completion + inter-window cooldown
    assert(!tryAcquireThemeTurn(st, 102, 1003, 100, waitMs, dark)); // fg still active
    uint delay;
    ulong nextHwnd = completeThemeTurn(st, 103, 1004, 230, delay);
    assert(delay == 50);
    assert(nextHwnd == 1003); // visible z-rank 1 is next

    assert(!tryAcquireThemeTurn(st, 102, 1003, 250, waitMs, dark)); // inside 50ms cooldown
    assert(waitMs == 30);
    assert(tryAcquireThemeTurn(st, 102, 1003, 280, waitMs, dark));  // acquires right at 230+50

    nextHwnd = completeThemeTurn(st, 102, 1003, 505, delay);
    assert(nextHwnd == 1002); // visible z-rank 3 next
    assert(tryAcquireThemeTurn(st, 101, 1002, 555, waitMs, dark));
    nextHwnd = completeThemeTurn(st, 101, 1002, 780, delay);
    assert(nextHwnd == 1001); // background last
    assert(tryAcquireThemeTurn(st, 100, 1001, 830, waitMs, dark));
    assert(completeThemeTurn(st, 100, 1001, 1055, delay) == 0);
}

unittest
{
    // 3. Intake grace lets late foreground beat early visible window
    ThemeQueueSharedState st;
    initThemeQueueState(st, 50, 25, 900);

    enqueueThemeTransition(st, 10, 100, ThemeQueuePriority.visible, 1, true, 0);
    ulong waitMs;
    bool dark;
    assert(!tryAcquireThemeTurn(st, 10, 100, 10, waitMs, dark));
    assert(waitMs == 15);

    enqueueThemeTransition(st, 20, 200, ThemeQueuePriority.foreground, 0, true, 12);
    assert(tryAcquireThemeTurn(st, 20, 200, 12, waitMs, dark));
    assert(st.activeSlot != uint.max);
    assert(st.slots[st.activeSlot].hwnd == 200);
}

unittest
{
    // 4. Rapid-toggle coalescing reuses single slot with latest targetDark
    ThemeQueueSharedState st;
    initThemeQueueState(st, 50, 25, 900);

    const s1 = enqueueThemeTransition(st, 1, 50, ThemeQueuePriority.visible, 1, true, 0);
    const s2 = enqueueThemeTransition(st, 1, 50, ThemeQueuePriority.visible, 1, false, 5);
    assert(s1 == s2);
    assert(st.slots[s1].targetDark == 0);

    size_t used = 0;
    foreach (slot; st.slots)
        if (slot.state != ThemeQueueSlotState.empty)
            used++;
    assert(used == 1);
}

unittest
{
    // 5. Crash/hang recovery: dead HWND pruned and expired lease frees activeSlot
    ThemeQueueSharedState st;
    initThemeQueueState(st, 50, 25, 500);

    enqueueThemeTransition(st, 1, 10, ThemeQueuePriority.foreground, 0, true, 0);
    enqueueThemeTransition(st, 2, 20, ThemeQueuePriority.visible, 1, true, 0);
    enqueueThemeTransition(st, 3, 30, ThemeQueuePriority.visible, 2, true, 0);

    ulong waitMs;
    bool dark;
    assert(tryAcquireThemeTurn(st, 1, 10, 0, waitMs, dark));

    // Expire lease on window 10 and report window 20 dead
    ThemeQueueAliveFn alive = (uint, ulong hwnd) @trusted nothrow { return hwnd != 20; };
    assert(tryAcquireThemeTurn(st, 3, 30, 500, waitMs, dark, alive));
    assert(st.slots[st.activeSlot].hwnd == 30);
}

unittest
{
    // 6. cancelThemeWindow while active releases slot and returns next queued hwnd
    ThemeQueueSharedState st;
    initThemeQueueState(st, 50, 25, 900);

    enqueueThemeTransition(st, 1, 10, ThemeQueuePriority.foreground, 0, true, 0);
    enqueueThemeTransition(st, 2, 20, ThemeQueuePriority.visible, 1, true, 0);
    ulong waitMs;
    bool dark;
    assert(tryAcquireThemeTurn(st, 1, 10, 0, waitMs, dark));

    const nextHwnd = cancelThemeWindow(st, 1, 10, 50);
    assert(nextHwnd == 20);
    assert(st.activeSlot == uint.max);
    assert(tryAcquireThemeTurn(st, 2, 20, 50, waitMs, dark));
}
