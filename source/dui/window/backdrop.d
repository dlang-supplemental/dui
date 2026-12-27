/// Window backdrop materials, optical glass look parameters, capability detection,
/// and theme-token washes for Windows 10/11 (`Solid`, `Mica`, `Mica Alt`, `Acrylic`, `Glass`).
module dui.window.backdrop;

import dew.display_list : ColorRgba;
import dui.theme : ThemeMode, ThemeTokens;
import std.algorithm : clamp;

/// Supported window backdrop materials across desktop hosts.
enum BackdropMaterial : ubyte
{
    solid,
    mica,
    micaAlt,
    acrylic,
    glass,
}

/// Human-readable label for UI pickers.
string backdropMaterialLabel(BackdropMaterial m) @safe @nogc pure nothrow
{
    final switch (m)
    {
    case BackdropMaterial.solid: return "Solid";
    case BackdropMaterial.mica: return "Mica";
    case BackdropMaterial.micaAlt: return "Mica Alt";
    case BackdropMaterial.acrylic: return "Acrylic";
    case BackdropMaterial.glass: return "Glass";
    }
}

/// Short description for Settings cards.
string backdropMaterialDescription(BackdropMaterial m) @safe @nogc pure nothrow
{
    final switch (m)
    {
    case BackdropMaterial.solid:
        return "Opaque theme-colored frame and client surface (maximum compatibility and lowest GPU cost).";
    case BackdropMaterial.mica:
        return "Subtle Windows 11 wallpaper-tinted material matching File Explorer and Settings.";
    case BackdropMaterial.micaAlt:
        return "Tabbed Windows 11 Mica Alt variant with deeper contrast for toolbars and tab strips.";
    case BackdropMaterial.acrylic:
        return "Translucent frosted blur composited over the desktop behind the window.";
    case BackdropMaterial.glass:
        return "Refractive optical glass surface (ported from Rustyfiles rf-glass) with Snell rim bending.";
    }
}

/// Stable serialization token (kebab-case) for config files and RPC.
string backdropMaterialId(BackdropMaterial m) @safe @nogc pure nothrow
{
    final switch (m)
    {
    case BackdropMaterial.solid: return "solid";
    case BackdropMaterial.mica: return "mica";
    case BackdropMaterial.micaAlt: return "mica-alt";
    case BackdropMaterial.acrylic: return "acrylic";
    case BackdropMaterial.glass: return "glass";
    }
}

/// Parse a serialized backdrop ID (case-insensitive kebab/camel fallback).
BackdropMaterial parseBackdropMaterial(const(char)[] s, BackdropMaterial fallback = BackdropMaterial.solid) @safe @nogc pure nothrow
{
    import std.ascii : toLower;
    if (!s.length)
        return fallback;
    char[16] buf;
    size_t n = 0;
    foreach (ch; s)
    {
        char c = ch;
        if (c == '_' || c == ' ')
            c = '-';
        if (n < buf.length)
            buf[n++] = cast(char) toLower(c);
    }
    const norm = buf[0 .. n];
    if (norm == "solid") return BackdropMaterial.solid;
    if (norm == "mica") return BackdropMaterial.mica;
    if (norm == "mica-alt" || norm == "micaalt" || norm == "tabbed") return BackdropMaterial.micaAlt;
    if (norm == "acrylic" || norm == "blur") return BackdropMaterial.acrylic;
    if (norm == "glass" || norm == "hyperglass" || norm == "hyper-glass") return BackdropMaterial.glass;
    return fallback;
}

/// Optical parameters matching Rustyfiles `LookParams::DEFAULT`.
struct GlassLookParams
{
    float frost = 52.0f;       // 0..100
    float tint = 50.0f;        // 0..100
    float refraction = 67.0f;  // 0..100
    float saturation = 62.0f;  // 0..100

    static GlassLookParams defaults() @safe @nogc pure nothrow
    {
        return GlassLookParams.init;
    }

    /// Map frost slider (0..100) to blur sigma in CSS px.
    float blurSigmaCss() const @safe @nogc pure nothrow
    {
        const f = clamp(frost, 0f, 100f) / 100f;
        return f * f * 24.0f;
    }

    /// Map refraction slider (0..100) to optical thickness ratio.
    float thicknessRatio() const @safe @nogc pure nothrow
    {
        return 0.15f + (clamp(refraction, 0f, 100f) / 100f) * 0.65f;
    }

    /// Map saturation slider (0..100) to shader saturation multiplier.
    float satMultiplier() const @safe @nogc pure nothrow
    {
        return 0.6f + (clamp(saturation, 0f, 100f) / 100f) * 1.15f;
    }

    /// Map tint slider (0..100) to tint veil alpha.
    float tintAlpha(bool dark) const @safe @nogc pure nothrow
    {
        const t = clamp(tint, 0f, 100f) / 100f;
        return dark ? (0.14f + t * 0.42f) : (0.18f + t * 0.46f);
    }
}

/// App-level backdrop preference persisted by host apps.
struct BackdropSettings
{
    BackdropMaterial material = BackdropMaterial.solid;
    GlassLookParams glass;
    bool inAppGlass = true;
}

/// Runtime OS/DWM capability summary for graceful degradation.
struct HostBackdropCapabilities
{
    uint osBuild;
    bool supportsMica;
    bool supportsMicaAlt;
    bool supportsAcrylic;
    bool supportsGlassShader;
    bool prefersReducedTransparency;
}

private __gshared bool gCapsProbed;
private __gshared HostBackdropCapabilities gCachedCaps;

private bool readWindowsReducedTransparency() @trusted nothrow
{
    version (Windows)
    {
        import core.sys.windows.windows : BOOL, DWORD, HKEY, HKEY_CURRENT_USER,
            GetProcAddress, HMODULE, LoadLibraryW, SystemParametersInfoW;
        // Check High Contrast first.
        struct HIGHCONTRASTW_ { uint cbSize; uint dwFlags; wchar* lpszDefaultScheme; }
        enum uint SPI_GETHIGHCONTRAST_ = 0x0042;
        enum uint HCF_HIGHCONTRASTON_ = 0x00000001;
        HIGHCONTRASTW_ hc;
        hc.cbSize = HIGHCONTRASTW_.sizeof;
        if (SystemParametersInfoW(SPI_GETHIGHCONTRAST_, hc.cbSize, &hc, 0) && (hc.dwFlags & HCF_HIGHCONTRASTON_) != 0)
            return true;

        // Check HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\EnableTransparency (DWORD).
        alias RegGetValueWFn = extern (Windows) int function(
            HKEY, const(wchar)*, const(wchar)*, DWORD, DWORD*, void*, DWORD*) nothrow @nogc;
        enum DWORD RRF_RT_REG_DWORD_ = 0x00000010;
        HMODULE adv = LoadLibraryW("advapi32.dll"w.ptr);
        if (adv !is null)
        {
            scope (exit)
            {
                import core.sys.windows.windows : FreeLibrary;
                FreeLibrary(adv);
            }
            auto regGet = cast(RegGetValueWFn) GetProcAddress(adv, "RegGetValueW");
            if (regGet !is null)
            {
                DWORD val = 1;
                DWORD sz = DWORD.sizeof;
                const rc = regGet(HKEY_CURRENT_USER,
                    `Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`w.ptr,
                    "EnableTransparency"w.ptr, RRF_RT_REG_DWORD_, null, &val, &sz);
                if (rc == 0 && val == 0)
                    return true;
            }
        }
        return false;
    }
    else
    {
        return false;
    }
}

/// Probe current host capabilities (cached OS build + DLL availability; live transparency preference).
HostBackdropCapabilities detectHostBackdropCapabilities(bool forceRefreshTransparency = false) @trusted nothrow
{
    if (gCapsProbed)
    {
        if (forceRefreshTransparency)
            gCachedCaps.prefersReducedTransparency = readWindowsReducedTransparency();
        return gCachedCaps;
    }
    gCapsProbed = true;
    HostBackdropCapabilities caps;
    version (Windows)
    {
        import core.sys.windows.windows : DWORD, FreeLibrary, GetModuleHandleW, GetProcAddress, HMODULE, LoadLibraryW;
        struct RtlOsVersionInfoW
        {
            DWORD dwOSVersionInfoSize;
            DWORD dwMajorVersion;
            DWORD dwMinorVersion;
            DWORD dwBuildNumber;
            DWORD dwPlatformId;
            wchar[128] szCSDVersion;
        }
        alias RtlGetVersionFn = extern (Windows) int function(RtlOsVersionInfoW*) nothrow @nogc;
        HMODULE ntdll = GetModuleHandleW("ntdll.dll"w.ptr);
        if (ntdll !is null)
        {
            auto fn = cast(RtlGetVersionFn) GetProcAddress(ntdll, "RtlGetVersion");
            if (fn !is null)
            {
                RtlOsVersionInfoW info;
                info.dwOSVersionInfoSize = RtlOsVersionInfoW.sizeof;
                if (fn(&info) == 0)
                    caps.osBuild = info.dwBuildNumber;
            }
        }
        // Windows 11 22H2 (build 22621+) supports DWMWA_SYSTEMBACKDROP_TYPE natively.
        caps.supportsMica = caps.osBuild >= 22621;
        caps.supportsMicaAlt = caps.osBuild >= 22621;
        caps.supportsAcrylic = caps.osBuild >= 22621;

        HMODULE d3d = LoadLibraryW("d3d11.dll"w.ptr);
        HMODULE dcomp = LoadLibraryW("dcomp.dll"w.ptr);
        HMODULE comp = LoadLibraryW("d3dcompiler_47.dll"w.ptr);
        caps.supportsGlassShader = (d3d !is null && dcomp !is null && comp !is null);
        if (d3d !is null) FreeLibrary(d3d);
        if (dcomp !is null) FreeLibrary(dcomp);
        if (comp !is null) FreeLibrary(comp);
        caps.prefersReducedTransparency = readWindowsReducedTransparency();
    }
    gCachedCaps = caps;
    return caps;
}

/// Resolve the effective material after applying OS fallbacks (Glass -> Acrylic -> Mica -> Solid).
BackdropMaterial resolveEffectiveBackdrop(BackdropMaterial requested, const ref HostBackdropCapabilities caps) @safe @nogc pure nothrow
{
    if (caps.prefersReducedTransparency)
        return BackdropMaterial.solid;
    final switch (requested)
    {
    case BackdropMaterial.solid:
        return BackdropMaterial.solid;
    case BackdropMaterial.mica:
        return caps.supportsMica ? BackdropMaterial.mica : BackdropMaterial.solid;
    case BackdropMaterial.micaAlt:
        return caps.supportsMicaAlt ? BackdropMaterial.micaAlt
            : (caps.supportsMica ? BackdropMaterial.mica : BackdropMaterial.solid);
    case BackdropMaterial.acrylic:
        return caps.supportsAcrylic ? BackdropMaterial.acrylic
            : (caps.supportsMica ? BackdropMaterial.mica : BackdropMaterial.solid);
    case BackdropMaterial.glass:
        return caps.supportsGlassShader ? BackdropMaterial.glass
            : (caps.supportsAcrylic ? BackdropMaterial.acrylic
                : (caps.supportsMica ? BackdropMaterial.mica : BackdropMaterial.solid));
    }
}

/// Returns true when `material` requires a translucent/alpha-composited client surface.
bool isTranslucentBackdrop(BackdropMaterial material) @safe @nogc pure nothrow
{
    return material != BackdropMaterial.solid;
}

/// Return a theme copy with Fluent-aligned translucent surface washes matching the chosen backdrop.
/// Values align with Rustyfiles `rf-app/src/theme.rs` (light Mica 0xF3F3F3 @ 0.30, dark Mica 0x202020 @ 0.40,
/// light card 0xFFFFFF @ 0.70, dark card 0xFFFFFF @ 0.0512 lifted gently for legibility).
ThemeTokens resolveBackdropTokens(const ref ThemeTokens base, ThemeMode mode,
    BackdropMaterial material, GlassLookParams glass = GlassLookParams.init) @safe @nogc pure nothrow
{
    ThemeTokens t = base;
    if (material == BackdropMaterial.solid)
        return t;

    const bool dark = mode == ThemeMode.dark;
    const float tintScale = clamp(glass.tint / 50.0f, 0.4f, 1.8f);

    ubyte scaleA(float frac) @safe @nogc pure nothrow
    {
        return cast(ubyte) clamp(frac * 255.0f + 0.5f, 8.0f, 250.0f);
    }

    final switch (material)
    {
    case BackdropMaterial.solid:
        break;
    case BackdropMaterial.mica:
        t.colors.windowBackground = dark
            ? ColorRgba(0x20, 0x20, 0x20, scaleA(0.40f))
            : ColorRgba(0xF3, 0xF3, 0xF3, scaleA(0.30f));
        t.colors.toolbarBackground = dark
            ? ColorRgba(0x20, 0x20, 0x24, scaleA(0.44f))
            : ColorRgba(0xF3, 0xF4, 0xF6, scaleA(0.34f));
        t.colors.sidebarBackground = dark
            ? ColorRgba(0x1C, 0x1C, 0x20, scaleA(0.48f))
            : ColorRgba(0xEE, 0xF0, 0xF4, scaleA(0.40f));
        t.colors.cardBackground = dark
            ? ColorRgba(0x2A, 0x2A, 0x30, scaleA(0.68f))
            : ColorRgba(0xFF, 0xFF, 0xFF, scaleA(0.70f));
        t.colors.controlBackground = dark
            ? ColorRgba(0x32, 0x32, 0x3A, scaleA(0.76f))
            : ColorRgba(0xFF, 0xFF, 0xFF, scaleA(0.82f));
        break;
    case BackdropMaterial.micaAlt:
        t.colors.windowBackground = dark
            ? ColorRgba(0x18, 0x18, 0x1C, scaleA(0.46f))
            : ColorRgba(0xE8, 0xEA, 0xEF, scaleA(0.38f));
        t.colors.toolbarBackground = dark
            ? ColorRgba(0x16, 0x16, 0x1A, scaleA(0.52f))
            : ColorRgba(0xE2, 0xE5, 0xEB, scaleA(0.46f));
        t.colors.sidebarBackground = dark
            ? ColorRgba(0x1C, 0x1C, 0x21, scaleA(0.54f))
            : ColorRgba(0xE9, 0xEC, 0xF2, scaleA(0.46f));
        t.colors.cardBackground = dark
            ? ColorRgba(0x26, 0x26, 0x2E, scaleA(0.72f))
            : ColorRgba(0xFF, 0xFF, 0xFF, scaleA(0.76f));
        t.colors.controlBackground = dark
            ? ColorRgba(0x30, 0x30, 0x38, scaleA(0.80f))
            : ColorRgba(0xFF, 0xFF, 0xFF, scaleA(0.86f));
        break;
    case BackdropMaterial.acrylic:
        t.colors.windowBackground = dark
            ? ColorRgba(0x1E, 0x22, 0x2A, scaleA(0.32f * tintScale))
            : ColorRgba(0xF8, 0xFA, 0xFD, scaleA(0.42f * tintScale));
        t.colors.toolbarBackground = dark
            ? ColorRgba(0x1E, 0x22, 0x2A, scaleA(0.38f * tintScale))
            : ColorRgba(0xF4, 0xF6, 0xFA, scaleA(0.48f * tintScale));
        t.colors.sidebarBackground = dark
            ? ColorRgba(0x1A, 0x1E, 0x26, scaleA(0.44f * tintScale))
            : ColorRgba(0xEE, 0xF1, 0xF6, scaleA(0.52f * tintScale));
        t.colors.cardBackground = dark
            ? ColorRgba(0x28, 0x2C, 0x34, scaleA(0.66f))
            : ColorRgba(0xFF, 0xFF, 0xFF, scaleA(0.72f));
        t.colors.controlBackground = dark
            ? ColorRgba(0x32, 0x36, 0x40, scaleA(0.74f))
            : ColorRgba(0xFF, 0xFF, 0xFF, scaleA(0.82f));
        break;
    case BackdropMaterial.glass:
        t.colors.windowBackground = dark
            ? ColorRgba(0x18, 0x1A, 0x22, scaleA(0.26f * tintScale))
            : ColorRgba(0xF8, 0xFA, 0xFC, scaleA(0.30f * tintScale));
        t.colors.toolbarBackground = dark
            ? ColorRgba(0x18, 0x1A, 0x22, scaleA(0.32f * tintScale))
            : ColorRgba(0xF2, 0xF5, 0xFA, scaleA(0.36f * tintScale));
        t.colors.sidebarBackground = dark
            ? ColorRgba(0x16, 0x18, 0x20, scaleA(0.36f * tintScale))
            : ColorRgba(0xEC, 0xF0, 0xF6, scaleA(0.40f * tintScale));
        t.colors.cardBackground = dark
            ? ColorRgba(0x24, 0x26, 0x30, scaleA(0.62f))
            : ColorRgba(0xFF, 0xFF, 0xFF, scaleA(0.68f));
        t.colors.controlBackground = dark
            ? ColorRgba(0x2E, 0x30, 0x3C, scaleA(0.72f))
            : ColorRgba(0xFF, 0xFF, 0xFF, scaleA(0.80f));
        break;
    }
    return t;
}

unittest
{
    import dui.theme : Theme;
    assert(parseBackdropMaterial("mica-alt") == BackdropMaterial.micaAlt);
    assert(parseBackdropMaterial("HyperGlass") == BackdropMaterial.glass);
    assert(parseBackdropMaterial("unknown", BackdropMaterial.acrylic) == BackdropMaterial.acrylic);
    assert(backdropMaterialId(BackdropMaterial.micaAlt) == "mica-alt");

    HostBackdropCapabilities oldWin;
    oldWin.osBuild = 19045;
    assert(resolveEffectiveBackdrop(BackdropMaterial.glass, oldWin) == BackdropMaterial.solid);

    HostBackdropCapabilities win11;
    win11.osBuild = 22631;
    win11.supportsMica = true;
    win11.supportsMicaAlt = true;
    win11.supportsAcrylic = true;
    win11.supportsGlassShader = false;
    assert(resolveEffectiveBackdrop(BackdropMaterial.glass, win11) == BackdropMaterial.acrylic);
    win11.prefersReducedTransparency = true;
    assert(resolveEffectiveBackdrop(BackdropMaterial.mica, win11) == BackdropMaterial.solid);

    auto lt = Theme.light().tokens;
    auto micaTokens = resolveBackdropTokens(lt, ThemeMode.light, BackdropMaterial.mica);
    assert(micaTokens.colors.windowBackground.a < 255);
    assert(micaTokens.colors.cardBackground.a > micaTokens.colors.windowBackground.a);
}
