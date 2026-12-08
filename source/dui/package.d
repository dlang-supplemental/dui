/**
 * dui — app-kit on top of dew.
 *
 * Tagline lives on the engine (`dewSlogan`); this package adds state helpers,
 * opinionated app scaffolding, light/dark themes, and desktop UI components.
 */
module dui;

public import dew;
public import dui.app;
public import dui.state;
public import dui.forms;
public import dui.focus;
public import dui.nav;
public import dui.deep_link;
public import dui.gesture;
public import dui.editor;
public import dui.undo;
public import dui.clipboard;
public import dui.theme;
public import dui.theme_paint;
public import dui.components;
public import dui.updates_diagnostics;

enum string duiVersion = {
    import std.string : strip;
    return import("DUI_VERSION").strip;
}();