/// Cross-stack, cross-process staggered dark/light theme transition queue and cheap Win32 curtain.
///
/// Uses a vendor-neutral OS shared-memory ABI (`Local\ThemeTransitionQueue.v1`, schema v2)
/// so host UI shells, native apps (D/DUI, Rust/Tauri, Go, C++, Flutter), and bridged JS/web
/// tabs share a single strict-sequential queue with zero daemon required for native apps.
///
/// 8-tier spaced `ubyte` priority ladder (`0..255`, lower runs sooner):
/// - `systemCritical`  (10): lock screen, auth/UAC prompts, compositor-critical modals
/// - `hostShell`       (20): taskbar, dock, top bar, launcher, custom UI shell
/// - `systemOverlay`   (30): notifications/toasts, OSDs, command palettes, window switcher
/// - `foregroundApp`   (50): focused/active app window (#1 among apps)
/// - `floatingUtility` (70): always-on-top / pinned utility windows, PiP, floating HUDs
/// - `visibleApp`     (100): normal visible on-screen app windows (tie-broken by Z-order)
/// - `desktopSurface` (140): ambient desktop widgets and interactive wallpapers
/// - `backgroundApp`  (200): minimized, hidden, tray-only, or occluded windows
///
/// Strict sequentiality (`maxConcurrent = 1`): each window finishes its full ~225 ms color lerp
/// before releasing the active slot, followed by a short breathing delay
/// (`defaultThemeQueueInterWindowDelayMs = 50 ms`, near the psychophysical Temporal Order
/// Judgment threshold) validated by multi-window DWM frame-time benchmarks.
module dui.window.theme_queue;

import std.algorithm : clamp, min;

/// Vendor-neutral OS shared-memory / IPC namespace.
enum string defaultThemeQueueNamespace = "ThemeTransitionQueue.v1";

/// Default per-window color lerp duration (matches `ThemeController.setMode` default).
enum float defaultThemeTransitionLerpMs = 225.0f;

/// Breathing pause after one window finishes its lerp before the next window starts.
enum uint defaultThemeQueueInterWindowDelayMs = 50;

/// Intake grace period for non-foreground windows before claiming an idle queue slot.
enum uint defaultThemeQueueIntakeGraceMs = 25;

/// Intake grace for `foregroundApp` when at least one OS shell subscriber (`< foregroundApp`) is registered.
enum uint defaultThemeQueueShellIntakeGraceMs = 15;

/// Safety lease timeout so a hung or crashed process can never wedge the queue.
enum uint defaultThemeQueueLeaseTimeoutMs = 900;

/// Debounce window coalescing Windows' repeated `WM_SETTINGCHANGE("ImmersiveColorSet")` bursts.
enum uint defaultSettingChangeDebounceMs = 80;

/// Maximum concurrent tracked clients in the shared-memory queue table.
enum size_t maxThemeQueueSlots = 64;

/// Magic header (`"DTQ1"`) and schema version for the shared-memory queue.
enum uint themeQueueMagic = 0x44545131;
enum uint themeQueueSchemaVersion = 2;

enum ThemeQueueSlotState : ubyte
{
    empty  = 0,
    queued = 1,
    active = 2,
}

/// Spaced 8-tier OS-to-app priority ladder (`0..255`, lower runs sooner).
enum ThemeQueuePriority : ubyte
{
    systemCritical  = 10,
    hostShell       = 20,
    systemOverlay   = 30,
    foregroundApp   = 50,
    floatingUtility = 70,
    visibleApp      = 100,
    desktopSurface  = 140,
    backgroundApp   = 200,
}

/// Distinguishes direct native Win32 HWNDs from localhost-bridged JS/web clients.
enum ThemeQueueClientKind : ubyte
{
    nativeHwnd   = 0,
    bridgeClient = 1,
}

/// Fixed 64-byte C-ABI slot laid out identically across D, C, Go, and Rust.
align(8) struct ThemeQueueSlot
{
    uint pid;
    uint zOrderRank;
    ulong clientId;      /// Native `HWND` or unique bridge client ID
    ulong enqueuedTickMs;
    ulong targetRevision;
    ubyte state;         /// `ThemeQueueSlotState`
    ubyte priority;      /// `ThemeQueuePriority` (0..255)
    ubyte targetDark;    /// 0 = light, 1 = dark
    ubyte clientKind;    /// `ThemeQueueClientKind`
    uint reserved;
    ulong wakeHwnd;      /// `HWND` to receive wake `PostMessageW` and `IsWindow` liveness checks
    ulong[2] pad;
}
static assert(ThemeQueueSlot.sizeof == 64);
static assert(ThemeQueueSlot.pid.offsetof == 0);
static assert(ThemeQueueSlot.zOrderRank.offsetof == 4);
static assert(ThemeQueueSlot.clientId.offsetof == 8);
static assert(ThemeQueueSlot.enqueuedTickMs.offsetof == 16);
static assert(ThemeQueueSlot.targetRevision.offsetof == 24);
static assert(ThemeQueueSlot.state.offsetof == 32);
static assert(ThemeQueueSlot.priority.offsetof == 33);
static assert(ThemeQueueSlot.targetDark.offsetof == 34);
static assert(ThemeQueueSlot.clientKind.offsetof == 35);
static assert(ThemeQueueSlot.reserved.offsetof == 36);
static assert(ThemeQueueSlot.wakeHwnd.offsetof == 40);
static assert(ThemeQueueSlot.pad.offsetof == 48);

/// Shared-memory layout (64-byte header + 64 * 64-byte slots = 4160 bytes) guarded by a named Win32 mutex.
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
    uint registeredShellCount;
    uint shellIntakeGraceMs;
    ulong reservedHeader;
    ThemeQueueSlot[maxThemeQueueSlots] slots;
}
static assert(ThemeQueueSharedState.magic.offsetof == 0);
static assert(ThemeQueueSharedState.version_.offsetof == 4);
static assert(ThemeQueueSharedState.activeSlot.offsetof == 8);
static assert(ThemeQueueSharedState.interWindowDelayMs.offsetof == 12);
static assert(ThemeQueueSharedState.intakeGraceMs.offsetof == 16);
static assert(ThemeQueueSharedState.leaseTimeoutMs.offsetof == 20);
static assert(ThemeQueueSharedState.activeLeaseUntilMs.offsetof == 24);
static assert(ThemeQueueSharedState.nextAllowedStartMs.offsetof == 32);
static assert(ThemeQueueSharedState.globalRevision.offsetof == 40);
static assert(ThemeQueueSharedState.registeredShellCount.offsetof == 48);
static assert(ThemeQueueSharedState.shellIntakeGraceMs.offsetof == 52);
static assert(ThemeQueueSharedState.reservedHeader.offsetof == 56);
static assert(ThemeQueueSharedState.slots.offsetof == 64);

/// Callback invoked when this client acquires the active queue slot and should begin its lerp.
alias ThemeTurnStartFn = void delegate(bool targetDark, float lerpDurationMs) @trusted;

/// Optional predicate checking whether `(pid, wakeHwnd)` is still alive.
alias ThemeQueueAliveFn = bool delegate(uint pid, ulong wakeHwnd) @trusted nothrow;

/// Returns true for priority tiers that show a cheap curtain + disable input while queued.
bool priorityUsesCurtain(ubyte priority) @safe @nogc pure nothrow
{
    return priority >= ThemeQueuePriority.floatingUtility && priority <= ThemeQueuePriority.visibleApp;
}

/// Adaptive intake grace for a queued slot based on its priority tier and whether any OS shell is registered.
uint intakeGraceForSlot(const ref ThemeQueueSharedState st, ubyte priority) @safe @nogc pure nothrow
{
    if (priority <= ThemeQueuePriority.hostShell)
        return 0;
    if (priority <= ThemeQueuePriority.systemOverlay)
        return min(10u, st.shellIntakeGraceMs);
    if (priority <= ThemeQueuePriority.foregroundApp)
        return st.registeredShellCount > 0 ? st.shellIntakeGraceMs : 0;
    return st.intakeGraceMs;
}

/// Initialize shared queue state to clean defaults.
void initThemeQueueState(
    ref ThemeQueueSharedState st,
    uint interWindowDelayMs = defaultThemeQueueInterWindowDelayMs,
    uint intakeGraceMs = defaultThemeQueueIntakeGraceMs,
    uint leaseTimeoutMs = defaultThemeQueueLeaseTimeoutMs,
    uint shellIntakeGraceMs = defaultThemeQueueShellIntakeGraceMs) @safe @nogc nothrow
{
    st = ThemeQueueSharedState.init;
    st.magic = themeQueueMagic;
    st.version_ = themeQueueSchemaVersion;
    st.activeSlot = uint.max;
    st.interWindowDelayMs = interWindowDelayMs;
    st.intakeGraceMs = intakeGraceMs;
    st.leaseTimeoutMs = leaseTimeoutMs;
    st.shellIntakeGraceMs = shellIntakeGraceMs;
}

private int findSlot(const ref ThemeQueueSharedState st, uint pid, ulong clientId) @safe @nogc pure nothrow
{
    foreach (i; 0 .. maxThemeQueueSlots)
    {
        if (st.slots[i].state != ThemeQueueSlotState.empty
            && st.slots[i].pid == pid && st.slots[i].clientId == clientId)
            return cast(int) i;
    }
    return -1;
}

/// Remove dead slots (validated via `wakeHwnd`) and expire timed-out active leases so the queue never stalls.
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
        if (!dead && isAlive !is null && !isAlive(s.pid, s.wakeHwnd))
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
        const slot = st.slots[i];
        if (slot.state == ThemeQueueSlotState.empty)
            continue;
        if (isAlive !is null && !isAlive(slot.pid, slot.wakeHwnd))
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

/// Enqueue or coalesce a theme transition request for `(pid, clientId)`.
/// Returns the slot index, or `-1` if the table is completely full.
int enqueueThemeTransition(
    ref ThemeQueueSharedState st,
    uint pid,
    ulong clientId,
    ubyte priority,
    uint zOrderRank,
    bool targetDark,
    ulong nowMs,
    ThemeQueueAliveFn isAlive = null,
    ThemeQueueClientKind clientKind = ThemeQueueClientKind.nativeHwnd,
    ulong wakeHwnd = 0) @trusted nothrow
{
    pruneThemeQueue(st, nowMs, isAlive);
    const ulong effWake = wakeHwnd != 0 ? wakeHwnd : clientId;

    const existing = findSlot(st, pid, clientId);
    if (existing >= 0)
    {
        auto slot = &st.slots[existing];
        slot.targetDark = targetDark ? 1 : 0;
        slot.targetRevision = ++st.globalRevision;
        slot.clientKind = cast(ubyte) clientKind;
        slot.wakeHwnd = effWake;
        if (slot.state == ThemeQueueSlotState.queued)
        {
            slot.priority = priority;
            slot.zOrderRank = zOrderRank;
            if (priority <= ThemeQueuePriority.hostShell)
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
            slot.zOrderRank = zOrderRank;
            slot.clientId = clientId;
            slot.enqueuedTickMs = nowMs;
            slot.targetRevision = ++st.globalRevision;
            slot.state = ThemeQueueSlotState.queued;
            slot.priority = priority;
            slot.targetDark = targetDark ? 1 : 0;
            slot.clientKind = cast(ubyte) clientKind;
            slot.wakeHwnd = effWake;
            st.slots[i] = slot;
            return cast(int) i;
        }
    }
    return -1;
}

/// Overload accepting `ThemeQueuePriority` directly.
int enqueueThemeTransition(
    ref ThemeQueueSharedState st,
    uint pid,
    ulong clientId,
    ThemeQueuePriority prio,
    uint zOrderRank,
    bool targetDark,
    ulong nowMs,
    ThemeQueueAliveFn isAlive = null,
    ThemeQueueClientKind clientKind = ThemeQueueClientKind.nativeHwnd,
    ulong wakeHwnd = 0) @trusted nothrow
{
    return enqueueThemeTransition(st, pid, clientId, cast(ubyte) prio, zOrderRank, targetDark, nowMs, isAlive, clientKind, wakeHwnd);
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

/// Choose the highest-priority eligible queued slot using adaptive intake grace.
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
        if (enforceIntakeGrace && !waveUnderway)
        {
            const uint grace = intakeGraceForSlot(st, slot.priority);
            if (grace > 0 && nowMs < slot.enqueuedTickMs + grace)
                continue;
        }
        if (best < 0 || isBetterSlot(slot, st.slots[best]))
            best = cast(int) i;
    }
    return best;
}

/// Attempt to acquire the active transition turn for `(pid, clientId)`.
bool tryAcquireThemeTurn(
    ref ThemeQueueSharedState st,
    uint pid,
    ulong clientId,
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
        if (active.pid == pid && active.clientId == clientId)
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

    const myIdx = findSlot(st, pid, clientId);
    if (myIdx < 0)
        return false;

    const best = pickBestQueuedSlot(st, nowMs, true);
    if (best < 0)
    {
        const mine = st.slots[myIdx];
        const ulong readyAt = mine.enqueuedTickMs + intakeGraceForSlot(st, mine.priority);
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

/// Release the active turn for `(pid, clientId)`, set the inter-window cooldown timestamp,
/// and return the `wakeHwnd` of the next best queued client (or `0` if empty).
ulong completeThemeTurn(
    ref ThemeQueueSharedState st,
    uint pid,
    ulong clientId,
    ulong nowMs,
    out uint nextDelayMs,
    ThemeQueueAliveFn isAlive = null) @trusted nothrow
{
    nextDelayMs = st.interWindowDelayMs;
    pruneThemeQueue(st, nowMs, isAlive);

    const idx = findSlot(st, pid, clientId);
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
        return st.slots[nextIdx].wakeHwnd;
    st.nextAllowedStartMs = nowMs + st.interWindowDelayMs;
    return 0;
}

/// Remove `(pid, clientId)` from the queue on close/destroy.
/// Returns the next queued `wakeHwnd` to wake if this client released the active slot.
ulong cancelThemeWindow(
    ref ThemeQueueSharedState st,
    uint pid,
    ulong clientId,
    ulong nowMs,
    ThemeQueueAliveFn isAlive = null) @trusted nothrow
{
    pruneThemeQueue(st, nowMs, isAlive);
    const idx = findSlot(st, pid, clientId);
    if (idx < 0)
        return 0;

    const wasActive = (st.activeSlot == cast(uint) idx);
    st.slots[idx] = ThemeQueueSlot.init;
    if (wasActive)
    {
        st.activeSlot = uint.max;
        st.activeLeaseUntilMs = 0;
        const nextIdx = pickBestQueuedSlot(st, nowMs, false);
        return nextIdx >= 0 ? st.slots[nextIdx].wakeHwnd : 0;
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
    private enum DWORD WS_EX_TOPMOST_ = 0x00000008;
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
    private enum int GWL_EXSTYLE_ = -20;
    private enum int GWLP_USERDATA_ = -21;
    private enum DWORD PAGE_READWRITE_ = 0x04;
    private enum DWORD FILE_MAP_ALL_ACCESS_ = 0xF001F;
    private enum DWORD WAIT_OBJECT_0_ = 0x00000000;
    private enum DWORD WAIT_ABANDONED_ = 0x00000080;
    private enum DWORD DWMWA_EXTENDED_FRAME_BOUNDS_ = 9;
    private enum uint ERROR_ALREADY_EXISTS_ = 183;
    private enum ubyte curtainAlphaByte = 196;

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
        LONG GetWindowLongW(HWND, int);
        version (Win64)
        {
            LONG_PTR SetWindowLongPtrW(HWND, int, LONG_PTR);
            LONG_PTR GetWindowLongPtrW(HWND, int);
        }
        else
        {
            LONG SetWindowLongW(HWND, int, LONG);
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

            HWND prev = GetWindow(ownerHwnd, GW_HWNDPREV_);
            UINT flags = SWP_NOACTIVATE_ | SWP_NOOWNERZORDER_ | SWP_SHOWWINDOW_;
            HWND insertAfter = cast(HWND) 0;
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

    private bool win32IsWindowAlive(uint, ulong wakeHwndVal) @trusted nothrow
    {
        if (wakeHwndVal == 0)
            return false;
        return IsWindow(cast(HWND) wakeHwndVal) != 0;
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

    /// Per-window client participating in the cross-stack staggered theme transition queue.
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

        private bool _hasRolePriority;
        private ubyte _rolePriority = ThemeQueuePriority.visibleApp;
        private bool _countedAsShell;

        void delegate(bool targetDark, bool wasQueued, ulong waitDurationMs) @trusted onTurnTelemetry;
        private ulong _localEnqueuedMs;
        private bool _wasQueuedForTurn;

        this(
            void* nativeHwnd,
            ThemeTurnStartFn onStartTurn,
            string queueNamespace = defaultThemeQueueNamespace,
            uint interWindowDelayMs = defaultThemeQueueInterWindowDelayMs,
            float lerpDurationMs = defaultThemeTransitionLerpMs) @trusted
        {
            _hwnd = cast(HWND) nativeHwnd;
            _onStartTurn = onStartTurn;
            _queueNamespace = queueNamespace.length ? queueNamespace : defaultThemeQueueNamespace;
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

        /// Register a fixed OS/shell/widget role priority (e.g. `hostShell`, `systemOverlay`, `desktopSurface`).
        /// Roles `< foregroundApp` increment `registeredShellCount` so foreground apps wait briefly for the shell.
        void setRolePriority(ThemeQueuePriority role) @trusted nothrow
        {
            _hasRolePriority = true;
            _rolePriority = cast(ubyte) role;
            updateShellRegistration(cast(ubyte) role < ThemeQueuePriority.foregroundApp);
        }

        /// Revert to automatic Win32 window-state priority detection (`foregroundApp` / `floatingUtility` / `visibleApp` / `backgroundApp`).
        void clearRolePriority() @trusted nothrow
        {
            _hasRolePriority = false;
            updateShellRegistration(false);
        }

        void setCurrentDark(bool isDark) @safe @nogc nothrow
        {
            _lastAppliedDark = isDark;
            _hasLastAppliedDark = true;
        }

        void setInterWindowDelayMs(uint ms) @trusted nothrow
        {
            _interWindowDelayMs = ms;
            if (!lockQueue())
                return;
            scope (exit) unlockQueue();
            if (_shared !is null)
                _shared.interWindowDelayMs = ms;
        }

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

            if (_activeTurn)
            {
                if (targetDark != _pendingDark || forceEvenIfSame)
                {
                    _hasPendingRequeue = true;
                    _pendingRequeueDark = targetDark;
                }
                return;
            }

            const ubyte prio = computePriority();
            const uint zRank = prio <= ThemeQueuePriority.foregroundApp ? 0
                : (prio < ThemeQueuePriority.backgroundApp ? computeZOrderRank() : 64);
            const ulong nowMs = GetTickCount64();

            bool acquired = false;
            ulong waitMs = 0;
            bool acquiredDark = targetDark;

            if (lockQueue())
            {
                scope (exit) unlockQueue();
                if (_shared !is null)
                {
                    if (_shared.magic != themeQueueMagic || _shared.version_ != themeQueueSchemaVersion)
                        initThemeQueueState(*_shared, _interWindowDelayMs);

                    const int slotIdx = enqueueThemeTransition(
                        *_shared, _pid, cast(ulong) _hwnd, prio, zRank, targetDark, nowMs,
                        win32AliveDelegate(), ThemeQueueClientKind.nativeHwnd, cast(ulong) _hwnd);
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

            if (priorityUsesCurtain(prio))
                engageCurtainAndDisable(targetDark);

            const UINT pollMs = cast(UINT) clamp(waitMs > 0 ? waitMs : 25UL, 15UL, 60UL);
            SetTimer(_hwnd, TIMER_THEME_QUEUE_POLL, pollMs, null);
        }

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

        bool handleWin32Message(uint msg, size_t wp, ptrdiff_t) @trusted
        {
            if (msg == WM_DESTROY_)
            {
                detach();
                return false;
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

        void updateAnimationState(bool stillAnimating) @trusted
        {
            if (_activeTurn && !stillAnimating)
                notifyTransitionFinished();
        }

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

            ulong nextWakeHwnd = 0;
            const ulong nowMs = GetTickCount64();
            uint nextDelayMs = _interWindowDelayMs;
            if (lockQueue())
            {
                scope (exit) unlockQueue();
                if (_shared !is null)
                    nextWakeHwnd = completeThemeTurn(*_shared, _pid, cast(ulong) _hwnd, nowMs, nextDelayMs, win32AliveDelegate());
            }

            if (nextWakeHwnd != 0 && _wakeMsg != 0)
                PostMessageW(cast(HWND) nextWakeHwnd, _wakeMsg, 0, 0);

            if (_hasPendingRequeue)
            {
                const bool nextTarget = _pendingRequeueDark;
                _hasPendingRequeue = false;
                enqueueTransition(nextTarget, true);
            }
        }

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
            updateShellRegistration(false);

            if (_attached && _shared !is null && _hMutex !is null)
            {
                ulong nextWakeHwnd = 0;
                if (lockQueue())
                {
                    nextWakeHwnd = cancelThemeWindow(*_shared, _pid, cast(ulong) _hwnd, GetTickCount64(), win32AliveDelegate());
                    unlockQueue();
                }
                if (nextWakeHwnd != 0 && _wakeMsg != 0)
                    PostMessageW(cast(HWND) nextWakeHwnd, _wakeMsg, 0, 0);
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

        private void updateShellRegistration(bool wantShell) @trusted nothrow
        {
            if (wantShell == _countedAsShell || !_attached || _shared is null || _hMutex is null)
                return;
            if (!lockQueue())
                return;
            scope (exit) unlockQueue();
            if (wantShell && !_countedAsShell)
            {
                _shared.registeredShellCount++;
                _countedAsShell = true;
            }
            else if (!wantShell && _countedAsShell)
            {
                if (_shared.registeredShellCount > 0)
                    _shared.registeredShellCount--;
                _countedAsShell = false;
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

        private ubyte computePriority() @trusted nothrow
        {
            if (_hasRolePriority)
                return _rolePriority;
            if (_hwnd is null || !IsWindow(_hwnd))
                return ThemeQueuePriority.backgroundApp;
            if (GetForegroundWindow() == _hwnd)
                return ThemeQueuePriority.foregroundApp;
            if (IsWindowVisible(_hwnd) && !IsIconic(_hwnd))
            {
                const auto exStyle = cast(DWORD) GetWindowLongW(_hwnd, GWL_EXSTYLE_);
                if ((exStyle & WS_EX_TOPMOST_) != 0)
                    return ThemeQueuePriority.floatingUtility;
                return ThemeQueuePriority.visibleApp;
            }
            return ThemeQueuePriority.backgroundApp;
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
            string = defaultThemeQueueNamespace,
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
        void setRolePriority(ThemeQueuePriority) @safe @nogc nothrow {}
        void clearRolePriority() @safe @nogc nothrow {}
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
    // 1. Full 8-tier OS-to-app priority ladder ordering
    ThemeQueueSharedState st;
    initThemeQueueState(st, 50, 25, 900, 15);
    st.registeredShellCount = 1;

    enqueueThemeTransition(st, 1, 101, ThemeQueuePriority.backgroundApp, 64, true, 0);
    enqueueThemeTransition(st, 2, 102, ThemeQueuePriority.desktopSurface, 20, true, 0);
    enqueueThemeTransition(st, 3, 103, ThemeQueuePriority.visibleApp, 2, true, 0);
    enqueueThemeTransition(st, 4, 104, ThemeQueuePriority.visibleApp, 1, true, 0);
    enqueueThemeTransition(st, 5, 105, ThemeQueuePriority.floatingUtility, 1, true, 0);
    enqueueThemeTransition(st, 6, 106, ThemeQueuePriority.foregroundApp, 0, true, 0);
    enqueueThemeTransition(st, 7, 107, ThemeQueuePriority.systemOverlay, 0, true, 0);
    enqueueThemeTransition(st, 8, 108, ThemeQueuePriority.hostShell, 0, true, 0);
    enqueueThemeTransition(st, 9, 109, ThemeQueuePriority.systemCritical, 0, true, 0);

    ulong waitMs;
    bool dark;
    uint delay;

    ulong[9] expectedOrder = [109, 108, 107, 106, 105, 104, 103, 102, 101];
    uint[9] expectedPids   = [9,   8,   7,   6,   5,   4,   3,   2,   1];
    ulong t = 0;

    foreach (k; 0 .. expectedOrder.length)
    {
        assert(tryAcquireThemeTurn(st, expectedPids[k], expectedOrder[k], t, waitMs, dark));
        assert(dark);
        const ulong nextWake = completeThemeTurn(st, expectedPids[k], expectedOrder[k], t + 225, delay);
        assert(delay == 50);
        if (k + 1 < expectedOrder.length)
            assert(nextWake == expectedOrder[k + 1]);
        else
            assert(nextWake == 0);
        t += 225 + 50;
    }
}

unittest
{
    // 2. Adaptive shell intake grace: foregroundApp starts at t=0 without shells, waits 15ms when a shell is registered
    ThemeQueueSharedState st;
    initThemeQueueState(st, 50, 25, 900, 15);
    enqueueThemeTransition(st, 10, 100, ThemeQueuePriority.foregroundApp, 0, true, 0);
    ulong waitMs;
    bool dark;
    assert(tryAcquireThemeTurn(st, 10, 100, 0, waitMs, dark)); // 0ms grace when registeredShellCount == 0

    ThemeQueueSharedState st2;
    initThemeQueueState(st2, 50, 25, 900, 15);
    st2.registeredShellCount = 1;
    enqueueThemeTransition(st2, 10, 100, ThemeQueuePriority.foregroundApp, 0, true, 0);
    assert(!tryAcquireThemeTurn(st2, 10, 100, 5, waitMs, dark));
    assert(waitMs == 10);
    // hostShell arriving at t=6 beats foregroundApp immediately!
    enqueueThemeTransition(st2, 20, 200, ThemeQueuePriority.hostShell, 0, true, 6);
    assert(tryAcquireThemeTurn(st2, 20, 200, 6, waitMs, dark));
}

unittest
{
    // 3. Mixed nativeHwnd + bridgeClient wake handoffs via wakeHwnd and dead-bridge pruning
    ThemeQueueSharedState st;
    initThemeQueueState(st, 50, 25, 900, 15);

    const ulong bridgeMsgHwnd = 99999;
    enqueueThemeTransition(st, 1, 1000, ThemeQueuePriority.foregroundApp, 0, true, 0);
    enqueueThemeTransition(st, 2, 1, ThemeQueuePriority.visibleApp, 1, true, 0, null, ThemeQueueClientKind.bridgeClient, bridgeMsgHwnd);
    enqueueThemeTransition(st, 3, 3000, ThemeQueuePriority.visibleApp, 2, true, 0);

    ulong waitMs;
    bool dark;
    uint delay;
    assert(tryAcquireThemeTurn(st, 1, 1000, 0, waitMs, dark));
    // Waking the bridge client returns bridgeMsgHwnd, NOT clientId (1)
    assert(completeThemeTurn(st, 1, 1000, 225, delay) == bridgeMsgHwnd);

    // If the bridge HWND dies, pruning drops the bridge slot and native window 3000 runs cleanly
    ThemeQueueAliveFn alive = (uint, ulong wakeHwnd) @trusted nothrow { return wakeHwnd != bridgeMsgHwnd; };
    assert(tryAcquireThemeTurn(st, 3, 3000, 275, waitMs, dark, alive));
}

unittest
{
    // 4. Coalescing, lease recovery, and cancelThemeWindow
    ThemeQueueSharedState st;
    initThemeQueueState(st, 50, 25, 500, 15);

    const s1 = enqueueThemeTransition(st, 1, 50, ThemeQueuePriority.visibleApp, 1, true, 0);
    const s2 = enqueueThemeTransition(st, 1, 50, ThemeQueuePriority.visibleApp, 1, false, 5);
    assert(s1 == s2);
    assert(st.slots[s1].targetDark == 0);

    ThemeQueueSharedState st2;
    initThemeQueueState(st2, 50, 25, 500, 15);
    enqueueThemeTransition(st2, 1, 10, ThemeQueuePriority.foregroundApp, 0, true, 0);
    enqueueThemeTransition(st2, 2, 20, ThemeQueuePriority.visibleApp, 1, true, 0);
    enqueueThemeTransition(st2, 3, 30, ThemeQueuePriority.visibleApp, 2, true, 0);
    ulong waitMs;
    bool dark;
    assert(tryAcquireThemeTurn(st2, 1, 10, 0, waitMs, dark));
    assert(cancelThemeWindow(st2, 1, 10, 50) == 20);
    assert(tryAcquireThemeTurn(st2, 2, 20, 50, waitMs, dark));
    assert(tryAcquireThemeTurn(st2, 3, 30, 550, waitMs, dark)); // lease on 20 expired
}
