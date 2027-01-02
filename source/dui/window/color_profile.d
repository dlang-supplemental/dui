/// Per-monitor Windows 11 ACM / HDR / SDR-white-level & ICC color profile probing.
/// Queries `DISPLAYCONFIG_DEVICE_INFO_GET_ADVANCED_COLOR_INFO_2` (Win11 24H2+) with fallback
/// to v1, plus per-monitor `GetICMProfileW` parsed via `dew.icc`.
module dui.window.color_profile;

import dew.color : ColorSpace, RgbColorProfile;
import dew.icc : ParsedIccProfile, parseIccProfile;
import std.format : format;

/// Resolved display color capabilities and active ICC profile for one monitor.
struct DisplayColorProfile
{
    string deviceName = "Primary Display";
    string iccPath;
    string profileName = "sRGB IEC61966-2.1";
    string gamutSummary = "sRGB";
    RgbColorProfile profile = RgbColorProfile.srgb();
    bool advancedColorSupported;
    bool advancedColorEnabled;
    bool hdrActive;
    bool acmActive;
    bool wideColorEnforced;
    /// True when the OS compositor (Windows 11 ACM / HDR) already transforms SDR sRGB -> panel.
    bool osManagesSdrToPanel;
    bool isLutOnlyProfile;
    uint bitsPerChannel = 8;
    float sdrWhiteNits = 80.0f;

    string statusBadge() const @safe
    {
        if (hdrActive)
            return format("HDR · %s-bit", bitsPerChannel);
        if (acmActive)
            return format("ACM · %s-bit", bitsPerChannel);
        if (advancedColorEnabled)
            return format("Advanced Color · %s-bit", bitsPerChannel);
        if (profile.isCustomIcc)
            return "ICC · " ~ gamutSummary;
        return format("SDR · %s-bit", bitsPerChannel);
    }

    string detailSummary() const @safe
    {
        string osNote = osManagesSdrToPanel
            ? "OS manages SDR-to-panel (auto mode targets sRGB to avoid double transform)."
            : (profile.isCustomIcc
                ? "Legacy unmanaged display path (auto mode maps through monitor ICC)."
                : "No custom ICC detected (auto mode targets sRGB).");
        if (isLutOnlyProfile)
            osNote ~= " Profile is CLUT-only; falling back to sRGB matrix.";
        return format("%s · %s · SDR white %.0f nits · %s", deviceName, profileName, sdrWhiteNits, osNote);
    }
}

version (Windows)
{
    import core.sys.windows.windows;
    import std.file : exists, read;
    import std.utf : toUTF8;

    private struct LUID_ { uint LowPart; int HighPart; }
    private struct DCDIH_ { uint type; uint size; LUID_ adapterId; uint id; }
    private struct DCRAT_ { uint Numerator; uint Denominator; }
    private struct DCPSI_ { LUID_ adapterId; uint id; uint modeInfoIdx; uint statusFlags; }
    private struct DCPTI_
    {
        LUID_ adapterId;
        uint id;
        uint modeInfoIdx;
        uint outputTechnology;
        uint rotation;
        uint scaling;
        DCRAT_ refreshRate;
        uint scanLineOrdering;
        int targetAvailable;
        uint statusFlags;
    }
    private struct DCPI_ { DCPSI_ sourceInfo; DCPTI_ targetInfo; uint flags; }
    private struct DCMI_ { uint infoType; uint id; LUID_ adapterId; ubyte[48] data; }
    private struct DCSDN_ { DCDIH_ header; wchar[32] viewGdiDeviceName; }
    private struct DCACI1_ { DCDIH_ header; uint value; uint colorEncoding; uint bitsPerColorChannel; }
    private struct DCACI2_ { DCDIH_ header; uint value; uint colorEncoding; uint bitsPerColorChannel; uint activeColorMode; }
    private struct DCSWL_ { DCDIH_ header; uint sdrWhiteLevel; }
    private struct MONITORINFOEXW_
    {
        DWORD cbSize;
        RECT rcMonitor;
        RECT rcWork;
        DWORD dwFlags;
        wchar[32] szDevice;
    }

    static assert(DCDIH_.sizeof == 20);
    static assert(DCPI_.sizeof == 72);
    static assert(DCMI_.sizeof == 64);
    static assert(DCSDN_.sizeof == 84);
    static assert(DCACI1_.sizeof == 32);
    static assert(DCACI2_.sizeof == 36);
    static assert(DCSWL_.sizeof == 24);
    static assert(MONITORINFOEXW_.sizeof == 104);

    private enum uint QDC_ONLY_ACTIVE_PATHS_ = 0x00000002;
    private enum uint DC_GET_SOURCE_NAME_ = 1;
    private enum uint DC_GET_ADVANCED_COLOR_INFO_ = 9;
    private enum uint DC_GET_SDR_WHITE_LEVEL_ = 11;
    private enum uint DC_GET_ADVANCED_COLOR_INFO_2_ = 15;
    private enum DWORD MONITOR_DEFAULTTOPRIMARY_ = 1;
    private enum DWORD MONITOR_DEFAULTTONEAREST_ = 2;

    private alias FnGetDisplayConfigBufferSizes = extern (Windows) LONG function(uint, uint*, uint*) nothrow @nogc;
    private alias FnQueryDisplayConfig = extern (Windows) LONG function(uint, uint*, DCPI_*, uint*, DCMI_*, void*) nothrow @nogc;
    private alias FnDisplayConfigGetDeviceInfo = extern (Windows) LONG function(DCDIH_*) nothrow @nogc;
    private alias FnMonitorFromWindow = extern (Windows) HMONITOR function(HWND, DWORD) nothrow @nogc;
    private alias FnMonitorFromPoint = extern (Windows) HMONITOR function(POINT, DWORD) nothrow @nogc;
    private alias FnGetMonitorInfoW = extern (Windows) BOOL function(HMONITOR, MONITORINFOEXW_*) nothrow @nogc;
    private alias FnGetICMProfileW = extern (Windows) BOOL function(HDC, LPDWORD, LPWSTR) nothrow @nogc;

    private __gshared DisplayColorProfile[string] gMonitorProfileCache;

    private string wcharZToUtf8(const(wchar)[] buf) @trusted nothrow
    {
        size_t len = 0;
        while (len < buf.length && buf[len] != 0)
            len++;
        try
            return toUTF8(buf[0 .. len]);
        catch (Exception)
            return "Display";
    }

    private bool sameWideZ(const(wchar)[] a, const(wchar)[] b) @safe @nogc pure nothrow
    {
        size_t i = 0;
        while (i < a.length && i < b.length)
        {
            if (a[i] != b[i]) return false;
            if (a[i] == 0) return true;
            i++;
        }
        return true;
    }

    private __gshared FnMonitorFromWindow gMonitorFromWindow;
    private __gshared FnMonitorFromPoint gMonitorFromPoint;
    private __gshared bool gMonitorFnsReady;

    private void ensureMonitorFns() @trusted nothrow
    {
        if (gMonitorFnsReady)
            return;
        HMODULE u32 = GetModuleHandleW("user32.dll"w.ptr);
        if (u32 !is null)
        {
            gMonitorFromWindow = cast(FnMonitorFromWindow) GetProcAddress(u32, "MonitorFromWindow");
            gMonitorFromPoint = cast(FnMonitorFromPoint) GetProcAddress(u32, "MonitorFromPoint");
        }
        gMonitorFnsReady = true;
    }

    /// Cheap `HMONITOR` handle query for detecting monitor moves in `WM_WINDOWPOSCHANGED`.
    void* monitorHandleForWindow(void* hwnd) @trusted nothrow
    {
        ensureMonitorFns();
        if (hwnd !is null && gMonitorFromWindow !is null)
            return cast(void*) gMonitorFromWindow(cast(HWND) hwnd, MONITOR_DEFAULTTONEAREST_);
        return gMonitorFromPoint !is null
            ? cast(void*) gMonitorFromPoint(POINT(0, 0), MONITOR_DEFAULTTOPRIMARY_)
            : null;
    }

    /// Probe the monitor hosting `hwnd` (or primary monitor when `hwnd is null`) for
    /// Windows 11 ACM/HDR state, SDR white level, and per-monitor ICC profile.
    DisplayColorProfile probeWindowDisplayColorProfile(void* hwnd = null, bool forceRefresh = false) @trusted nothrow
    {
        DisplayColorProfile outProf;
        HMODULE u32 = GetModuleHandleW("user32.dll"w.ptr);
        HMODULE g32 = GetModuleHandleW("gdi32.dll"w.ptr);
        if (u32 is null)
            return outProf;

        HMONITOR hmon = cast(HMONITOR) monitorHandleForWindow(hwnd);
        wchar[32] szDev = 0;
        auto getMonInfo = cast(FnGetMonitorInfoW) GetProcAddress(u32, "GetMonitorInfoW");
        if (hmon !is null && getMonInfo !is null)
        {
            MONITORINFOEXW_ mi;
            mi.cbSize = MONITORINFOEXW_.sizeof;
            if (getMonInfo(hmon, &mi))
                szDev[] = mi.szDevice[];
        }
        const devName = szDev[0] != 0 ? wcharZToUtf8(szDev[]) : "Primary Display";
        if (!forceRefresh)
        {
            if (auto cached = devName in gMonitorProfileCache)
                return *cached;
        }
        outProf.deviceName = devName;

        // 1. Query CCD Advanced Color / ACM / HDR state.
        auto getBufSizes = cast(FnGetDisplayConfigBufferSizes) GetProcAddress(u32, "GetDisplayConfigBufferSizes");
        auto queryCfg = cast(FnQueryDisplayConfig) GetProcAddress(u32, "QueryDisplayConfig");
        auto getDevInfo = cast(FnDisplayConfigGetDeviceInfo) GetProcAddress(u32, "DisplayConfigGetDeviceInfo");

        if (getBufSizes !is null && queryCfg !is null && getDevInfo !is null)
        {
            try
            {
                uint pathCount = 0, modeCount = 0;
                if (getBufSizes(QDC_ONLY_ACTIVE_PATHS_, &pathCount, &modeCount) == 0 && pathCount > 0 && modeCount > 0)
                {
                    auto paths = new DCPI_[pathCount];
                    auto modes = new DCMI_[modeCount];
                    if (queryCfg(QDC_ONLY_ACTIVE_PATHS_, &pathCount, paths.ptr, &modeCount, modes.ptr, null) == 0)
                    {
                        bool matched = false;
                        DCPI_ chosen;
                        foreach (i; 0 .. pathCount)
                        {
                            DCSDN_ sn;
                            sn.header.type = DC_GET_SOURCE_NAME_;
                            sn.header.size = DCSDN_.sizeof;
                            sn.header.adapterId = paths[i].sourceInfo.adapterId;
                            sn.header.id = paths[i].sourceInfo.id;
                            if (getDevInfo(&sn.header) == 0 && szDev[0] != 0 && sameWideZ(sn.viewGdiDeviceName[], szDev[]))
                            {
                                chosen = paths[i];
                                matched = true;
                                break;
                            }
                        }
                        if (!matched && pathCount > 0)
                            chosen = paths[0];

                        // Prefer v2 (Win11 24H2+) distinguishing HDR vs WCG/ACM vs SDR.
                        DCACI2_ ac2;
                        ac2.header.type = DC_GET_ADVANCED_COLOR_INFO_2_;
                        ac2.header.size = DCACI2_.sizeof;
                        ac2.header.adapterId = chosen.targetInfo.adapterId;
                        ac2.header.id = chosen.targetInfo.id;
                        if (getDevInfo(&ac2.header) == 0)
                        {
                            outProf.advancedColorSupported = (ac2.value & 0x1u) != 0;
                            outProf.advancedColorEnabled = (ac2.value & 0x2u) != 0;
                            outProf.hdrActive = ac2.activeColorMode == 2 || ((ac2.value & 0x20u) != 0 && outProf.advancedColorEnabled);
                            outProf.acmActive = ac2.activeColorMode == 1;
                            outProf.wideColorEnforced = (ac2.value & 0x40u) != 0;
                            if (ac2.bitsPerColorChannel >= 6 && ac2.bitsPerColorChannel <= 16)
                                outProf.bitsPerChannel = ac2.bitsPerColorChannel;
                        }
                        else
                        {
                            DCACI1_ ac1;
                            ac1.header.type = DC_GET_ADVANCED_COLOR_INFO_;
                            ac1.header.size = DCACI1_.sizeof;
                            ac1.header.adapterId = chosen.targetInfo.adapterId;
                            ac1.header.id = chosen.targetInfo.id;
                            if (getDevInfo(&ac1.header) == 0)
                            {
                                outProf.advancedColorSupported = (ac1.value & 0x1u) != 0;
                                outProf.advancedColorEnabled = (ac1.value & 0x2u) != 0;
                                outProf.wideColorEnforced = (ac1.value & 0x4u) != 0;
                                // Without v2, treat active advanced color with >8bpc conservatively as OS-managed.
                                outProf.acmActive = outProf.advancedColorEnabled && outProf.wideColorEnforced;
                                outProf.hdrActive = outProf.advancedColorEnabled && !outProf.wideColorEnforced;
                                if (ac1.bitsPerColorChannel >= 6 && ac1.bitsPerColorChannel <= 16)
                                    outProf.bitsPerChannel = ac1.bitsPerColorChannel;
                            }
                        }
                        outProf.osManagesSdrToPanel = outProf.advancedColorEnabled;

                        DCSWL_ swl;
                        swl.header.type = DC_GET_SDR_WHITE_LEVEL_;
                        swl.header.size = DCSWL_.sizeof;
                        swl.header.adapterId = chosen.targetInfo.adapterId;
                        swl.header.id = chosen.targetInfo.id;
                        if (getDevInfo(&swl.header) == 0 && swl.sdrWhiteLevel > 0)
                            outProf.sdrWhiteNits = cast(float) swl.sdrWhiteLevel * 80.0f / 1000.0f;
                    }
                }
            }
            catch (Throwable)
            {
            }
        }

        // 2. Query per-monitor ICC profile path and parse via `dew.icc`.
        if (g32 !is null && szDev[0] != 0)
        {
            auto getIcm = cast(FnGetICMProfileW) GetProcAddress(g32, "GetICMProfileW");
            if (getIcm !is null)
            {
                HDC monDc = CreateDCW("DISPLAY"w.ptr, szDev.ptr, null, null);
                if (monDc !is null)
                {
                    scope (exit) DeleteDC(monDc);
                    wchar[1024] pathBuf = 0;
                    DWORD len = cast(DWORD) pathBuf.length;
                    if (getIcm(monDc, &len, pathBuf.ptr))
                    {
                        const p = wcharZToUtf8(pathBuf[]);
                        outProf.iccPath = p;
                        try
                        {
                            if (p.length && exists(p))
                            {
                                auto raw = cast(const(ubyte)[]) read(p);
                                ParsedIccProfile parsed;
                                if (parseIccProfile(raw, parsed))
                                {
                                    outProf.profileName = parsed.description;
                                    outProf.isLutOnlyProfile = parsed.isLutOnly;
                                    if (parsed.usableMatrixTrc)
                                    {
                                        outProf.profile = parsed.profile;
                                        outProf.gamutSummary = parsed.estimatedGamutLabel;
                                    }
                                }
                            }
                        }
                        catch (Throwable)
                        {
                        }
                    }
                }
            }
        }

        try
            gMonitorProfileCache[devName] = outProf;
        catch (Throwable)
        {
        }
        return outProf;
    }
}
else
{
    void* monitorHandleForWindow(void*) @safe @nogc pure nothrow
    {
        return null;
    }

    DisplayColorProfile probeWindowDisplayColorProfile(void* = null, bool = false) @safe pure nothrow
    {
        return DisplayColorProfile.init;
    }
}

unittest
{
    const p = probeWindowDisplayColorProfile(null, true);
    assert(p.deviceName.length > 0);
    assert(p.profileName.length > 0);
    assert(p.statusBadge().length > 0);
    assert(p.detailSummary().length > 0);
}
