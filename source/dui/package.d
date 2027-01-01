/**
 * dui — app-kit on top of dew.
 *
 * Tagline lives on the engine (`dewSlogan`); this package adds state helpers,
 * opinionated app scaffolding, light/dark themes, and five role-based widget
 * packages: `dui.controls`, `dui.display`, `dui.layout`, `dui.navigation`, and
 * `dui.overlays`.
 */
module dui;

public import dew;

// Flat non-widget runtime core
public import dui.anim;
public import dui.app;
public import dui.caret;
public import dui.cli_launch;
public import dui.clipboard;
public import dui.color;
public import dui.conformance;
public import dui.engine_defaults;
public import dui.focus;
public import dui.gesture;
public import dui.hybrid;
public import dui.icons;
public import dui.icons_lucide;
public import dui.ink;
public import dui.load_catalog;
public import dui.load_flight_recorder;
public import dui.load_introspect;
public import dui.load_metrics;
public import dui.lottie;
public import dui.probe;
public import dui.state;
public import dui.text_edit;
public import dui.theme;
public import dui.theme_paint;
public import dui.undo;

// Pre-built app-kit settings sections
public import dui.backdrop_settings;
public import dui.color_settings;
public import dui.render_settings;
public import dui.settings_shell;
public import dui.updates_diagnostics;

// Five role-based widget packages
public import dui.controls;
public import dui.display;
public import dui.layout;
public import dui.navigation;
public import dui.overlays;
public import dui.window;

enum string duiVersion = {
    import std.string : strip;
    return import("DUI_VERSION").strip;
}();
