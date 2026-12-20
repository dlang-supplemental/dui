# Agent notes — dui

- DUB `dui`; repo `dlang-supplemental/dui`
- Depends on `dew` (engine). Touch/hit-test/focus live in dew; dui adds State + DuiApp + forms/nav/gestures
- Keep the committed DUB dependency registry-safe (`dew` `~>0.1.21` or newer); use a local `dub.selections.json` path override for co-development
- Keep `VERSION` and `DUI_VERSION` in sync (string import uses `DUI_VERSION`)
- Legacy DUB `rmgui` was removed — never depend on it
- Use `DuiApp.tap` in tests (buttons click on pointer Up)
- Categories: `library.gui`
- Agent usage guide (modern MCP alternatives): `skills/dui/SKILL.md` and `docs/agent-guide.adoc`
- Shared engine defaults: `dui.engine_defaults` (`defaults-v0.1.kdl` with `inherit` links + `duiEngineDefaultsSchemaJson`)
- Scrolling: `wheelStepPx = 108`, non-diminishing boundary clamp, opt-in Apple/Android overscroll bounceback (`dui.scrollbar`)
