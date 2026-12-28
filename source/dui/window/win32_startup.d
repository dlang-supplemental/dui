/// Shared Win32 host startup and raster policy for DUI applications.
/// Apps supply their own window and assets. Font loading, engine defaults,
/// and the GDI/vector smoothing policy live here.
module dui.window.win32_startup;

import dew.render_policy;
import dew.raster : setRasterVectorSmoothing;
import dui.app : DuiApp;
import dui.engine_defaults : loadAndApplyDuiEngineDefaults;
import dui.theme : Theme, applyChromaAccent;
import dui.window.font_defaults : loadDuiDefaultFonts, resolveDuiDefaultFontFamily;

enum int DuiNonAntialiasedQuality = 3;
enum int DuiAntialiasedQuality = 4;
enum int DuiClearTypeQuality = 5;
enum int DuiClearTypeNaturalQuality = 6;

/// Load Google Sans, apply `%LOCALAPPDATA%\...\defaults` render settings, and
/// point both theme pairs at the face that is actually installed.
void prepareDuiWin32Host(ref DuiApp app, string defaultsPath = null) @trusted
{
    loadDuiDefaultFonts();
    loadAndApplyDuiEngineDefaults(app, defaultsPath);
    applyResolvedDuiUiFont(app);
}

/// Paint and measure with a face GDI can actually resolve.
void applyResolvedDuiUiFont(ref DuiApp app) @trusted
{
    auto face = resolveDuiDefaultFontFamily();
    if (!face.length)
        face = "Segoe UI";
    auto light = Theme.light().tokens;
    auto dark = Theme.dark().tokens;
    if (app.theme.initialized())
    {
        const prev = app.theme.targetTokens();
        light.meter = prev.meter;
        dark.meter = prev.meter;
        light.caret = prev.caret;
        dark.caret = prev.caret;
        if (prev.chroma.enabled)
        {
            light = applyChromaAccent(light, prev.chroma);
            dark = applyChromaAccent(dark, prev.chroma);
        }
    }
    light.metrics.fontFamily = face;
    dark.metrics.fontFamily = face;
    app.theme.setThemePair(light, dark, true);
}

/// Resolve `osDefault` and push the vector mode into `dew.raster`.
void applyDuiRasterPolicy(RenderPolicy policy) @trusted nothrow @nogc
{
    auto mode = policy.vectorSmoothing;
    if (mode == VectorSmoothingMode.osDefault)
        mode = detectHostRenderPolicy().resolvedVector;
    setRasterVectorSmoothing(mode);
}

/// GDI quality flag for the active font smoothing policy.
int duiGdiFontQuality(FontSmoothingMode mode) @trusted nothrow @nogc
{
    auto resolved = mode;
    if (resolved == FontSmoothingMode.osDefault)
        resolved = detectHostRenderPolicy().resolvedFont;
    final switch (resolved)
    {
    case FontSmoothingMode.osDefault:
    case FontSmoothingMode.subpixel:
        return DuiClearTypeNaturalQuality;
    case FontSmoothingMode.subpixelGridFit:
        return DuiClearTypeQuality;
    case FontSmoothingMode.grayscale:
        return DuiAntialiasedQuality;
    case FontSmoothingMode.aliased:
        return DuiNonAntialiasedQuality;
    }
}
