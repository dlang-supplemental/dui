/**
 * dui — app-kit on top of dew.
 *
 * Tagline lives on the engine (`dewSlogan`); this package adds state helpers,
 * opinionated app scaffolding, light/dark themes, and desktop UI components.
 */
module dui;

public import dew;
public import dui.anim;
public import dui.app;
public import dui.caret;
public import dui.state;
public import dui.text_edit;
public import dui.forms;
public import dui.focus;
public import dui.hybrid;
public import dui.nav;
public import dui.deep_link;
public import dui.gesture;
public import dui.editor;
public import dui.undo;
public import dui.clipboard;
public import dui.theme;
public import dui.theme_paint;
public import dui.icons_lucide;
public import dui.overlay;
public import dui.tooltip;
public import dui.context_menu;
public import dui.scrollbar;
public import dui.engine_defaults;
public import dui.split_pane;
public import dui.tree;
public import dui.three_pane;
public import dui.color_picker;
public import dui.split_button;
public import dui.segmented_group;
public import dui.mode_toggle;
public import dui.font_size_picker;
public import dui.placeholder;
public import dui.components;
public import dui.meter;
public import dui.status;
public import dui.listbox;
public import dui.tags;
public import dui.reveal;
public import dui.waveform;
public import dui.chart;
public import dui.chart_extra;
public import dui.grid;
public import dui.media;
public import dui.kit;
public import dui.controls;
public import dui.render_settings;
public import dui.updates_diagnostics;
public import dui.probe;

enum string duiVersion = {
    import std.string : strip;
    return import("DUI_VERSION").strip;
}();
