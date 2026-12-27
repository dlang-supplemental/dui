/**
 * Versioned shared engine defaults for DUI applications (`DuiEngineDefaults`).
 *
 * Loaded once at startup into memory (zero per-frame filesystem cost) with optional
 * `inherit "<prior-version-file>"` links so unchanged keys flow forward across DUI versions.
 * Compatible with UniConfig via `duiEngineDefaultsSchemaJson` and KDL storage at:
 * - Windows: `%LOCALAPPDATA%\DevCentr\dui\defaults-v0.1.kdl`
 * - POSIX:   `$XDG_CONFIG_HOME/devcentr/dui/defaults-v0.1.kdl` (or `~/.config/devcentr/dui/...`)
 */
module dui.engine_defaults;

import dew.color : parseColorManagementMode, parseColorSpace, parseGamutMapping;
import dew.render_policy : FontSmoothingMode, VectorSmoothingMode;
import dui.app : DuiApp;
public import dui.layout.scroll : OverscrollModel, overscrollModelName, parseOverscrollModel;
import dui.layout.scroll : ScrollbarStyle;
import std.algorithm : clamp;
import std.conv : to;
import std.datetime : SysTime;
import std.file : exists, mkdirRecurse, readText, timeLastModified, write;
import std.path : buildPath, dirName, isAbsolute;
import std.string : indexOf, splitLines, strip, toLower;

/// Resolved in-memory engine defaults shared across DUI apps that retain defaults.
struct DuiEngineDefaults
{
    string schemaVersion = "0.1";
    /// Pixels scrolled per wheel notch (desktop default ~3 lines at comfortable reading speed).
    float wheelStepPx = 108.0f;
    bool smoothWheelEnabled = true;
    float smoothWheelDurationMs = 100.0f;
    /// Opt-in overscroll bounceback (off by default on desktop; enable for tablets/phones/preference).
    bool overscrollBounceEnabled = false;
    OverscrollModel overscrollModel = OverscrollModel.appleRubberBand;
    string scrollbarStyle = "proximity";
    string fontSmoothing = "os-default";
    string vectorSmoothing = "os-default";
    string colorManagement = "auto";
    string appColorSpace = "srgb";
    string gamutMapping = "oklch-css4";
}

/// JSON Schema describing `defaults-v0.1.kdl` for UniConfig & the built-in DUI Engine Configurator.
enum string duiEngineDefaultsSchemaJson = `{
  "$schema": "https://json-schema.org/draft-07/schema#",
  "title": "DUI Engine Defaults (v0.1)",
  "description": "Shared defaults for all DUI applications that do not override them. Uses inherit links across versions.",
  "type": "object",
  "properties": {
    "wheel-step-px": {
      "type": "number",
      "title": "Wheel scroll distance (px)",
      "description": "Logical pixels scrolled per mouse-wheel notch.",
      "default": 108,
      "minimum": 24,
      "maximum": 360,
      "x-uniconfig-group": "Scrolling",
      "x-uniconfig-widget": "stepper",
      "x-uniconfig-instant": true
    },
    "smooth-wheel-enabled": {
      "type": "boolean",
      "title": "Smooth wheel scrolling",
      "description": "Animate discrete mouse-wheel ticks linearly over the configured duration.",
      "default": true,
      "x-uniconfig-group": "Scrolling",
      "x-uniconfig-instant": true
    },
    "smooth-wheel-duration-ms": {
      "type": "number",
      "title": "Smooth scroll duration (ms)",
      "description": "Linear animation time for a full scroll tick.",
      "default": 100,
      "minimum": 20,
      "maximum": 300,
      "x-uniconfig-group": "Scrolling",
      "x-uniconfig-widget": "stepper",
      "x-uniconfig-instant": true
    },
    "overscroll-bounce-enabled": {
      "type": "boolean",
      "title": "Overscroll bounceback",
      "description": "Enable elastic bounceback at scroll boundaries (recommended for tablets & phones; off by default on desktop).",
      "default": false,
      "x-uniconfig-group": "Scrolling",
      "x-uniconfig-instant": true
    },
    "overscroll-model": {
      "type": "string",
      "title": "Overscroll physics model",
      "description": "Choose Apple UIKit rubber-band or Android EdgeEffect stretch curve.",
      "enum": ["apple-rubber-band", "android-stretch", "none"],
      "default": "apple-rubber-band",
      "x-uniconfig-group": "Scrolling",
      "x-uniconfig-instant": true
    },
    "scrollbar-style": {
      "type": "string",
      "title": "Scrollbar style",
      "description": "Proximity-expand inset bar or macOS auto-hide overlay pill.",
      "enum": ["proximity", "macos"],
      "default": "proximity",
      "x-uniconfig-group": "Appearance",
      "x-uniconfig-instant": true
    },
    "font-smoothing": {
      "type": "string",
      "title": "Font smoothing policy",
      "description": "Default glyph anti-aliasing mode for DUI apps.",
      "enum": ["os-default", "subpixel", "subpixel-grid", "grayscale", "aliased"],
      "default": "os-default",
      "x-uniconfig-group": "Rendering",
      "x-uniconfig-instant": true
    },
    "vector-smoothing": {
      "type": "string",
      "title": "2D vector anti-aliasing",
      "description": "Default curve and icon edge blending policy.",
      "enum": ["os-default", "linear-aa", "srgb-aa", "crisp"],
      "default": "os-default",
      "x-uniconfig-group": "Rendering",
      "x-uniconfig-instant": true
    },
    "color-management": {
      "type": "string",
      "title": "Color management mode",
      "description": "OS-aware wide-gamut color management policy.",
      "enum": ["auto", "monitor-icc", "target-space", "unmanaged"],
      "default": "auto",
      "x-uniconfig-group": "Color",
      "x-uniconfig-instant": true
    },
    "app-color-space": {
      "type": "string",
      "title": "App authoring color space",
      "description": "Default interpretation of untagged RGB colors across DUI apps.",
      "enum": ["srgb", "display-p3", "adobe-rgb", "rec2020"],
      "default": "srgb",
      "x-uniconfig-group": "Color",
      "x-uniconfig-instant": true
    },
    "gamut-mapping": {
      "type": "string",
      "title": "Gamut mapping algorithm",
      "description": "How out-of-gamut colors map into narrower displays.",
      "enum": ["oklch-css4", "perceptual-soft", "relative-colorimetric", "saturation", "clip"],
      "default": "oklch-css4",
      "x-uniconfig-group": "Color",
      "x-uniconfig-instant": true
    }
  }
}`;

string defaultDuiEngineConfigDir() @trusted
{
    import std.process : environment;

    version (Windows)
    {
        auto base = environment.get("LOCALAPPDATA", "");
        if (!base.length)
            base = environment.get("USERPROFILE", ".");
        return buildPath(base, "DevCentr", "dui");
    }
    else
    {
        auto xdg = environment.get("XDG_CONFIG_HOME", "");
        if (!xdg.length)
            xdg = buildPath(environment.get("HOME", "."), ".config");
        return buildPath(xdg, "devcentr", "dui");
    }
}

string defaultDuiEngineDefaultsPath(string schemaVersion = "0.1") @trusted
{
    return buildPath(defaultDuiEngineConfigDir(), "defaults-v" ~ schemaVersion ~ ".kdl");
}

private string unquoteValue(string v) @safe pure nothrow
{
    auto s = v.strip;
    if (s.length >= 2 && s[0] == '"' && s[$ - 1] == '"')
        return s[1 .. $ - 1];
    return s;
}

private string asciiLowerStr(string s) @safe pure nothrow
{
    char[] buf;
    buf.length = s.length;
    foreach (i, char c; s)
        buf[i] = (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
    return buf.idup;
}

private bool applyKv(ref DuiEngineDefaults d, string key, string rawVal) @safe pure nothrow
{
    const val = unquoteValue(rawVal);
    switch (asciiLowerStr(key.strip))
    {
    case "wheel-step-px":
    case "wheelsteppx":
        try
        {
            const f = to!float(val);
            if (f >= 16.0f && f <= 600.0f)
                d.wheelStepPx = f;
        }
        catch (Exception)
        {
        }
        return true;
    case "smooth-wheel-enabled":
    case "smoothwheelenabled":
        d.smoothWheelEnabled = (asciiLowerStr(val) == "true" || val == "1");
        return true;
    case "smooth-wheel-duration-ms":
    case "smoothwheeldurationms":
        try
        {
            const f = to!float(val);
            if (f >= 10.0f && f <= 1000.0f)
                d.smoothWheelDurationMs = f;
        }
        catch (Exception)
        {
        }
        return true;
    case "overscroll-bounce-enabled":
    case "overscrollbounceenabled":
        d.overscrollBounceEnabled = (asciiLowerStr(val) == "true" || val == "1");
        return true;
    case "overscroll-model":
    case "overscrollmodel":
        d.overscrollModel = parseOverscrollModel(val);
        return true;
    case "scrollbar-style":
    case "scrollbarstyle":
        const ss = asciiLowerStr(val);
        d.scrollbarStyle = (ss == "macos" || ss == "overlay") ? "macos" : "proximity";
        return true;
    case "font-smoothing":
    case "fontsmoothing":
        if (val.length)
            d.fontSmoothing = asciiLowerStr(val);
        return true;
    case "vector-smoothing":
    case "vectorsmoothing":
        if (val.length)
            d.vectorSmoothing = asciiLowerStr(val);
        return true;
    case "color-management":
    case "colormanagement":
        if (val.length)
            d.colorManagement = asciiLowerStr(val);
        return true;
    case "app-color-space":
    case "appcolorspace":
        if (val.length)
            d.appColorSpace = asciiLowerStr(val);
        return true;
    case "gamut-mapping":
    case "gamutmapping":
        if (val.length)
            d.gamutMapping = asciiLowerStr(val);
        return true;
    case "schema-version":
    case "schemaversion":
        if (val.length)
            d.schemaVersion = val;
        return true;
    default:
        return false;
    }
}

/// Parse KDL defaults text into `d`, returning any `inherit` file paths declared in order.
string[] parseEngineDefaultsKdl(string text, ref DuiEngineDefaults d) @safe pure nothrow
{
    string[] inherits;
    foreach (rawLine; text.splitLines)
    {
        auto line = rawLine.strip;
        if (!line.length || line.length >= 2 && line[0 .. 2] == "//")
            continue;
        if (line[0] == '#' || line == "}" || line == "{")
            continue;
        // Strip trailing inline comment if outside quotes.
        bool inQuotes;
        for (size_t i = 0; i + 1 < line.length; i++)
        {
            if (line[i] == '"')
                inQuotes = !inQuotes;
            else if (!inQuotes && line[i] == '/' && line[i + 1] == '/')
            {
                line = line[0 .. i].strip;
                break;
            }
        }
        auto sp = line.indexOf(' ');
        if (sp <= 0)
            continue;
        const key = line[0 .. sp].strip;
        const val = line[sp + 1 .. $].strip;
        if (key == "inherit")
        {
            const p = unquoteValue(val);
            if (p.length)
                inherits ~= p;
        }
        else if (key == "dui-defaults" || key == "section")
        {
            continue;
        }
        else
        {
            applyKv(d, key, val);
        }
    }
    return inherits;
}

string formatEngineDefaultsKdl(const ref DuiEngineDefaults d, string inheritPath = null) @safe
{
    string outStr = "// DUI Engine Defaults (version " ~ d.schemaVersion ~ ")\n";
    outStr ~= "// Editable via UniConfig or any text editor. Apps retaining defaults inherit these values.\n";
    if (inheritPath.length)
        outStr ~= "inherit \"" ~ inheritPath ~ "\"\n";
    outStr ~= "wheel-step-px " ~ to!string(cast(int)(d.wheelStepPx + 0.5f)) ~ "\n";
    outStr ~= "smooth-wheel-enabled " ~ (d.smoothWheelEnabled ? "true" : "false") ~ "\n";
    outStr ~= "smooth-wheel-duration-ms " ~ to!string(cast(int)(d.smoothWheelDurationMs + 0.5f)) ~ "\n";
    outStr ~= "overscroll-bounce-enabled " ~ (d.overscrollBounceEnabled ? "true" : "false") ~ "\n";
    outStr ~= "overscroll-model \"" ~ overscrollModelName(d.overscrollModel) ~ "\"\n";
    outStr ~= "scrollbar-style \"" ~ d.scrollbarStyle ~ "\"\n";
    outStr ~= "font-smoothing \"" ~ d.fontSmoothing ~ "\"\n";
    outStr ~= "vector-smoothing \"" ~ d.vectorSmoothing ~ "\"\n";
    outStr ~= "color-management \"" ~ d.colorManagement ~ "\"\n";
    outStr ~= "app-color-space \"" ~ d.appColorSpace ~ "\"\n";
    outStr ~= "gamut-mapping \"" ~ d.gamutMapping ~ "\"\n";
    return outStr;
}

private void loadWithInherits(string path, ref DuiEngineDefaults d, ref string[] visited, int depth) @trusted
{
    if (depth > 8 || !path.length || !exists(path))
        return;
    foreach (v; visited)
        if (v == path)
            return;
    visited ~= path;

    string text;
    try
        text = readText(path);
    catch (Exception)
        return;

    // First collect inherit references, apply inherited files first, then override with this file's keys.
    DuiEngineDefaults scratch;
    const inherits = parseEngineDefaultsKdl(text, scratch);
    const baseDir = dirName(path);
    foreach (inh; inherits)
    {
        const resolved = isAbsolute(inh) ? inh : buildPath(baseDir, inh);
        loadWithInherits(resolved, d, visited, depth + 1);
    }
    parseEngineDefaultsKdl(text, d);
}

/// Load `DuiEngineDefaults` from `path` (defaulting to the shared per-user DUI defaults file).
/// Missing files cleanly return compiled defaults with zero errors.
DuiEngineDefaults loadDuiEngineDefaults(string path = null) @trusted
{
    DuiEngineDefaults d;
    const p = path.length ? path : defaultDuiEngineDefaultsPath(d.schemaVersion);
    if (!exists(p))
        return d;
    string[] visited;
    loadWithInherits(p, d, visited, 0);
    return d;
}

/// Persist `DuiEngineDefaults` to `path` (creating parent directory if needed).
void saveDuiEngineDefaults(const ref DuiEngineDefaults d, string path = null, string inheritPath = null) @trusted
{
    const p = path.length ? path : defaultDuiEngineDefaultsPath(d.schemaVersion);
    const dir = dirName(p);
    if (dir.length && !exists(dir))
        mkdirRecurse(dir);
    write(p, formatEngineDefaultsKdl(d, inheritPath));
}

private FontSmoothingMode parseFontMode(string s) @safe pure nothrow
{
    switch (asciiLowerStr(s.strip))
    {
    case "subpixel":
    case "cleartype":
        return FontSmoothingMode.subpixel;
    case "subpixel-grid":
    case "cleartype-grid":
        return FontSmoothingMode.subpixelGridFit;
    case "grayscale":
        return FontSmoothingMode.grayscale;
    case "aliased":
        return FontSmoothingMode.aliased;
    default:
        return FontSmoothingMode.osDefault;
    }
}

private VectorSmoothingMode parseVectorMode(string s) @safe pure nothrow
{
    switch (asciiLowerStr(s.strip))
    {
    case "linear-aa":
        return VectorSmoothingMode.linearAA;
    case "srgb-aa":
        return VectorSmoothingMode.srgbAA;
    case "crisp":
        return VectorSmoothingMode.crisp;
    default:
        return VectorSmoothingMode.osDefault;
    }
}

/// Apply resolved `DuiEngineDefaults` onto a live `DuiApp` (in-memory only; zero I/O).
void applyDuiEngineDefaults(ref DuiApp app, const ref DuiEngineDefaults d) @safe nothrow
{
    app.scrollbars.wheelStepPx = clamp(d.wheelStepPx, 16.0f, 600.0f);
    app.scrollbars.smoothWheelEnabled = d.smoothWheelEnabled;
    app.scrollbars.smoothWheelDurationMs = clamp(d.smoothWheelDurationMs, 10.0f, 1000.0f);
    app.scrollbars.overscrollBounceEnabled = d.overscrollBounceEnabled;
    app.scrollbars.overscrollModel = d.overscrollModel;
    app.scrollbars.style = d.scrollbarStyle == "macos"
        ? ScrollbarStyle.macOsOverlay
        : ScrollbarStyle.proximityExpand;
    app.dew.renderPolicy.fontSmoothing = parseFontMode(d.fontSmoothing);
    app.dew.renderPolicy.vectorSmoothing = parseVectorMode(d.vectorSmoothing);
    app.dew.renderPolicy.color.mode = parseColorManagementMode(d.colorManagement);
    app.dew.renderPolicy.color.appSourceSpace = parseColorSpace(d.appColorSpace);
    app.dew.renderPolicy.color.gamutMapping = parseGamutMapping(d.gamutMapping);
}

/// Convenience helper: load shared engine defaults once at startup and apply to `app`.
DuiEngineDefaults loadAndApplyDuiEngineDefaults(ref DuiApp app, string path = null) @trusted
{
    auto d = loadDuiEngineDefaults(path);
    applyDuiEngineDefaults(app, d);
    return d;
}

/// Lightweight mtime-based reloader (call from OS file-watcher callback or on focus).
struct DuiEngineDefaultsWatcher
{
    string path;
    SysTime lastMtime;
    bool initialized;
    DuiEngineDefaults current;

    void init(string configPath = null) @trusted
    {
        path = configPath.length ? configPath : defaultDuiEngineDefaultsPath();
        current = loadDuiEngineDefaults(path);
        if (exists(path))
        {
            try
                lastMtime = timeLastModified(path);
            catch (Exception)
            {
            }
        }
        initialized = true;
    }

    /// Reload only if the file timestamp changed; returns true when applied.
    bool reloadIfChanged(ref DuiApp app) @trusted
    {
        if (!initialized)
            init();
        if (!exists(path))
            return false;
        SysTime mt;
        try
            mt = timeLastModified(path);
        catch (Exception)
            return false;
        if (mt == lastMtime)
            return false;
        lastMtime = mt;
        current = loadDuiEngineDefaults(path);
        applyDuiEngineDefaults(app, current);
        return true;
    }
}

unittest
{
    import std.file : remove, tempDir;

    auto base = buildPath(tempDir, "dui_defaults_base_test.kdl");
    auto child = buildPath(tempDir, "dui_defaults_child_test.kdl");
    scope (exit)
    {
        if (exists(base)) remove(base);
        if (exists(child)) remove(child);
    }

    DuiEngineDefaults dBase;
    dBase.wheelStepPx = 140.0f;
    dBase.overscrollBounceEnabled = true;
    dBase.overscrollModel = OverscrollModel.androidStretch;
    saveDuiEngineDefaults(dBase, base);

    // Child inherits base and overrides only wheel-step-px; bounce & model stay inherited.
    write(child, "inherit \"dui_defaults_base_test.kdl\"\nwheel-step-px 120\n");
    auto loaded = loadDuiEngineDefaults(child);
    assert(loaded.wheelStepPx == 120.0f);
    assert(loaded.overscrollBounceEnabled == true);
    assert(loaded.overscrollModel == OverscrollModel.androidStretch);
    assert(loaded.smoothWheelDurationMs == 100.0f);

    DuiApp app;
    applyDuiEngineDefaults(app, loaded);
    assert(app.scrollbars.wheelStepPx == 120.0f);
    assert(app.scrollbars.overscrollBounceEnabled == true);
    assert(app.scrollbars.overscrollModel == OverscrollModel.androidStretch);
}
