---
name: dui
description: >-
  Use when building, theming, testing, or configuring D desktop/GUI apps with
  `dlang-supplemental/dui` (`DuiApp`, `State!T`, `SearchField`, layered
  `Background`, `DuiEngineDefaults`, smooth/overscroll scrolling, and headless
  `DuiApp.tap` / `protorpc` UI probe CLI).
---

# DUI Agent Guide (CLI + Skill, No Local Wrapper MCP)

Drive **DUI** applications with typed D code, `dub test --compiler=ldc2`, headless `DuiApp.tap`/`auditLayout`, and one-shot `protorpc` UI probe CLI calls (`--json`) instead of spawning local MCP wrapper daemons.

## Core APIs

- **App lifecycle:** `DuiApp` (`dui.app`), `State!T` (`dui.state`), `app.useFrameArena(&arena)`
- **Hybrid UI:** `dui.hybrid` (`duiMarkup!`, `duiImport!`, `buildThemedAdapterView`)
- **Theme & Paint:** `ThemeController` (`dui.theme`), `SurfaceRole`, `hintSurface` (`dui.theme_paint`). Cards automatically render `dew.background.Background` stacks (with per-layer and group `opacity`, `brightness`, and EV `exposure`) and skip redundant fills when `hasOpaqueBase()` is true.
- **Engine Defaults (`dui.engine_defaults`):** `DuiEngineDefaults` loaded once at startup from `%LOCALAPPDATA%\DevCentr\dui\defaults-v0.1.kdl` (POSIX: `~/.config/devcentr/dui/defaults-v0.1.kdl`). Supports `inherit "<old-version.kdl>"` links so apps share user-tuned defaults (scroll speed, smooth scroll duration, Apple/Android overscroll bounceback, scrollbar style, font/vector smoothing) with zero per-frame filesystem cost. Editable via **UniConfig** (`duiEngineDefaultsSchemaJson`).
- **Widget Packages (v0.2.0+):** `dui.controls` (interactive buttons, text, toggles, sliders, selects, pickers), `dui.display` (read-only text, badges, status, meters, placeholders, charts, waveforms, collections), `dui.layout` (stacks, grids, splits, scrollbars, disclosure, chrome bars), `dui.navigation` (tabs, sidebar, breadcrumbs, routers, deep links), and `dui.overlays` (manager, dialog, menus, tooltips). `import dui;` re-exports everything.
- **Scrolling & Bounceback (`dui.layout.scroll`):**
  - Default `wheelStepPx = 108.0f` (~3 lines per wheel notch).
  - Non-diminishing boundary clamp + proportional duration near edges.
  - Opt-in elastic overscroll bounceback (`overscrollBounceEnabled = false` on desktop; `OverscrollModel.appleRubberBand` or `OverscrollModel.androidStretch`).
- **Inputs & Chrome:** `SearchField` (inline leading icon + clipped text inset), `TextEditState`, `RenderingSettingsCard`, `UpdatesDiagnosticsSection`.
- **What's new:** `WhatsNewCards` for Settings revisit, and `showWhatsNewWindow` for the edgeless close-only launch popup. Card clicks open that highlight's release-notes section; nested `Open this setting` buttons keep their own hit target.
- **Confirm / message:** `showConfirmWindow` and `showMessageWindow` in `dui.window.confirm_window`. Blocking themed windows. Use these instead of native `MessageBox`. File and folder pickers stay on the OS dialog.
- **Helper windows:** in-process popups use `HelperWindowChrome` and `syncHelperWindowFrame`. No OS caption. Rim color is `helperWindowFrameColor`, distinct from the window background. A separate executable may keep the standard OS frame.

## Agent Verification Workflow

1. **Unit & interaction tests:** Use `SoftwareBackend` + `DuiApp.tap(x, y)` (remember buttons click on pointer **Up**). Keep `smoothWheelEnabled = false` in deterministic headless tests.
2. **Layout auditing:** Run `auditLayout(app.dew.ui.store, app.dew.root, app.dew.list)`.
3. **Live inspection:** Use `dui.probe` over `protorpc` (`pipe://` / `unix://` / `mem://`) from a one-shot `--json` CLI command instead of installing a local MCP server.
4. **Visual verification:** Render Light/Dark screenshots via `--dump-shots=<dir>` and inspect PNGs.

## Constraints

- Keep `VERSION`, `DUI_VERSION`, `dub.sdl` `version`, and git tag `vX.Y.Z` in sync.
- Keep committed `dew` dependency registry-safe (`~>0.1.35`).
- Overlay surfaces (`popover`, dialog, tooltip, flyout) block hit-test descent. Custom zones use Dew `.onHitTest`.
- Never depend on removed package `rmgui`.
