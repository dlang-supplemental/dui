# Agent notes — dui

- DUB `dui`; repo `dlang-supplemental/dui`
- Depends on `dew` (engine). Touch/hit-test/focus live in dew; dui adds State + DuiApp + theming + 5 role-based widget packages
- Keep the committed DUB dependency registry-safe (`dew` `~>0.1.35` or newer); use a local `dub.selections.json` path override only during co-development (never commit local paths)
- Overlay hit testing: popover, dialog, tooltip, and flyout surfaces block hits to layers underneath. Apps that need a custom zone set `.onHitTest` on the overlay node.
- Keep `VERSION`, `DUI_VERSION`, and `dub.sdl` `version` in sync (string import uses `DUI_VERSION`)
- Legacy DUB `rmgui` was removed — never depend on it
- Use `DuiApp.tap` in tests (buttons click on pointer Up)
- Categories: `library.gui`
- Agent usage guide (modern MCP alternatives): `skills/dui/SKILL.md` and `docs/agent-guide.adoc`
- Shared engine defaults: `dui.engine_defaults` (`defaults-v0.1.kdl` with `inherit` links + `duiEngineDefaultsSchemaJson`)
- What's new: `dui.whats_new` cards + `dui.window.whats_new_window` edgeless close-only popup (`showWhatsNewWindow`). Helper windows follow the parent app theme through `dui.window.parent_theme`. Independent apps own their theme. The file-manager CLI notice is an independent process and follows the system theme. Opening What's new dims the parent. Clicking the parent clears the dim. Do not paint a shadow band or extra frame around the parent contents.
- In-process helper windows (history demo, backdrop preview, detached Settings, What's new, confirm/message) use popup chrome with no OS caption. Paint a dark-grey rim with `helperWindowFrameColor`, distinct from `windowBackground`, and keep the frame in sync with the parent theme. A separate exe on disk may keep the standard OS frame.
- Confirmation and message dialogs: `dui.window.confirm_window` (`showConfirmWindow`, `showMessageWindow`). These are blocking themed DUI windows. Native `MessageBox` cannot match DUI components. File and folder pickers stay on the OS common item dialog.
- Window chrome: do not put the current app version in the top bar. Version belongs in Settings, About, or `--version`.
- File-manager CLI launch: `dui.cli_launch` + `dui.window.cli_launch_window`. Wrap a CLI `main` with `runCliWithLaunchWindow`, or a service with `runServiceWithLaunchWindow`. A Cursor or other ConPTY terminal launch is not a file-manager launch. The notice runs in its own process and stays after the command exits. It follows the system theme and has no theme button. Name a designated GUI by window title only; do not add a button that launches it. Non-D CLIs can call `tools/cli-notice` and should not wait for that helper to exit.
- Scrolling: `wheelStepPx = 108`, non-diminishing boundary clamp, opt-in Apple/Android overscroll bounceback (`dui.layout.scroll`)

## Module Organization & Taxonomy Rules (enforced by `source/dui/taxonomy_test.d`)

Do **not** dump new widgets flat into `source/dui/*.d` or recreate catch-all files like `components.d` / `kit.d` / `media.d`. Every UI widget belongs in one of five shallow role-based packages (all publicly re-exported by `import dui;`):

- `dui.controls` (`controls/{button,text,toggle,slider,select,pickers}.d`): direct user manipulation (buttons, links, click rows, text inputs, checkboxes, switches, radios, sliders, steppers, dropdowns, segmented toggles, chips, tag clouds, color/font-size pickers). **No Display readouts or layout wrappers here.**
- `dui.display` (`display/{text,badge,status,meter,placeholder,chart,chart_extra,waveform,collection}.d`): indirect / read-only projections, status visuals, alerts, KPI cards, meters, progress bars, capacity bars, loading placeholders, charts, waveforms, and collection views (`ListView`, `ListBox`, `DataTable`, `TreeView`).
- `dui.layout` (`layout/{stack,grid,split,scroll,disclosure,chrome}.d`): spatial framing containers (`Col`, `Row`, `Card`, `GroupBox`, `SettingRow`, `formRow`, `Separator`), grids, split/three-pane shells, scrolling & scrollbars, collapsible disclosure (`Expander`, `Accordion`, `RevealBody`), and chrome bars (`WindowTitleBar`, `Toolbar`, `StatusBar`).
- `dui.navigation` (`navigation/{tabs,sidebar,breadcrumb,router,deep_link}.d`): view/route switching and anchor jumps (`TabBar`, `TabView`, `PageStack`, `Sidebar`, `Breadcrumb`, `BreadcrumbBar`, `NavStack`, `PageNavigator`, `DeepLinkController`).
- `dui.overlays` (`overlays/{manager,dialog,menu,tooltip,spotlight}.d`): detached Z-layer surfaces (`OverlayManager`, `Dialog`, `PopupMenu`, `ContextMenuItem`, `TooltipController`, `Tooltip`, `SpotlightTourController`).
- Sidebar collapse belongs in the top-bar control region (`SidebarCollapseButton` + `AppTopBar`). `AppTopBar` spans the window above the sidebar and the content panes. Pass `showCollapseToggle = false` to `CollapsibleSidebar` when the host owns that button. History back/forward is a separate visit-tape metaphor; demo it in its own window rather than the main tree chrome.
- Spotlight tours: `DuiApp.spotlight.start` dims the window, outlines the anchored control, and shows a Prev/Next callout. `SpotlightScope.desktop` also paints a click-through dim on the monitor that holds the focused control through `dui.window.spotlight_overlay`. Other displays stay undimmed. The owning app stays frozen while other apps still receive clicks.

Non-widget runtime core modules remain flat at `source/dui/*.d` (`anim`, `app`, `caret`, `cli_launch`, `clipboard`, `color`, `engine_defaults`, `focus`, `gesture`, `hybrid`, `icons_lucide`, `probe`, `state`, `text_edit`, `theme`, `theme_paint`, `undo`), plus the pre-built app-kit settings sections (`render_settings`, `updates_diagnostics`, `whats_new`).

`dub test` automatically enforces:
1. No unapproved flat `.d` files under `source/dui/`.
2. Zero import cycles across all production modules (strict DAG).
3. Leaf core modules never import any of the five widget packages.
4. `dui.controls` exports zero Display readouts or layout containers.
