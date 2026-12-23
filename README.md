<a id="readme-top"></a>
<div align="center">
<a href="https://code.dlang.org/packages/dui"><img src="https://img.shields.io/dub/v/dui.svg?style=for-the-badge" alt="Dub version"></a>
<a href="https://github.com/dlang-supplemental/dui/blob/main/LICENSE"><img src="https://img.shields.io/github/license/dlang-supplemental/dui.svg?style=for-the-badge" alt="License"></a>
<br />
<h3 align="center">dui</h3>
<p align="center">
App-kit on top of <a href="https://github.com/dlang-supplemental/dew">dew</a> — state helpers, theming, and five role-based widget packages for D.<br />
Engine slogan: <strong>Dew it!</strong>
</p>
</div>


## Role split

| Package | Owns |
| --- | --- |
| `dew` | Layout, `@nogc` `ArenaUi` DSL, bidirectional CTFE markup, 13 format adapters, paint, Vello/wgpu, **DPI/content scale** (`dew.scale`), **touch/pointer/focus primitives**, TextField/CheckBox nodes |
| `dui` | `DuiApp`, `State!T`, `dui.hybrid` (`duiMarkup!`, `duiImport!`, `buildThemedAdapterView`), theming, engine defaults, probe host, and five role-based widget packages |

## Widget packages (v0.2.0+)

`import dui;` re-exports everything. For selective imports, widgets are organized into five shallow role-based packages with a cycle-free DAG enforced by unit tests:

| Package | Contents |
| --- | --- |
| `dui.controls` | Direct user manipulation: buttons, links, text fields, text areas, checkboxes, switches, radios, sliders, steppers, dropdowns, segmented toggles, chips, tag clouds, color/font-size pickers (`button`, `text`, `toggle`, `slider`, `select`, `pickers`) |
| `dui.display` | Read-only projections & visualizations: labels, vector icons, badges, status visuals, alerts, KPI cards, meters, progress/capacity bars, placeholders, charts, waveforms, collections (`ListView`, `ListBox`, `DataTable`, `TreeView`) |
| `dui.layout` | Spatial framing & containers: `Col`, `Row`, `Card`, `GroupBox`, `SettingRow`, `Separator`, `CardGrid`, `SplitPane`, `ThreePane`, `ScrollPanel`/scrollbars, `Expander`/`Accordion`/`RevealBody`, `WindowTitleBar`/`Toolbar`/`StatusBar` |
| `dui.navigation` | Route/view switching & anchors: `TabBar`, `TabView`, `PageStack`, `Sidebar`, `Breadcrumb`, `BreadcrumbBar`, `NavStack`, `PageNavigator`, `DeepLinkController` |
| `dui.overlays` | Detached Z-layer surfaces: `OverlayManager`, `Dialog`, `PopupMenu`, context menus, `TooltipController`, `Tooltip` |

Non-widget runtime core modules remain flat at `dui.*` (`anim`, `app`, `caret`, `clipboard`, `color`, `engine_defaults`, `focus`, `gesture`, `hybrid`, `icons_lucide`, `probe`, `state`, `text_edit`, `theme`, `theme_paint`, `undo`), alongside the pre-built Settings panels `dui.render_settings` and `dui.updates_diagnostics`.

## Quick start

```d
import dui;

void main()
{
    State!int n = State!int(0);
    DuiApp app;
    app.bind(n);
    app.init((ref UiBuilder ui) {
        return Button("Go").touchFriendly().onClick(() { n.update(v => v + 1); });
    }, new SoftwareBackend(640, 400));
    app.frame();
}
```

Use `app.tap(x, y)` in tests (Down+Up). Buttons click on pointer Up.

Engine package is **`dew`** only (legacy DUB `rmgui` was removed).
DPI / whole-UI scale lives in **dew** (`import dew` re-exports `dew.scale`). Dui hosts inherit `App.contentScale` via `DuiApp.dew` — no separate dui scale API.

## Roadmap

Engine gaps and shared priorities: [dew ROADMAP.adoc](https://github.com/dlang-supplemental/dew/blob/main/ROADMAP.adoc).

dui-specific gaps (forms, focus, navigation, gesture layer): [ROADMAP.adoc](ROADMAP.adoc).

## Changelog

See [CHANGELOG.adoc](CHANGELOG.adoc).

## License

BSL-1.0
