/**
 * Hybrid layout engine helpers for `dui` — bridges Pure D `dui` components,
 * Slint/QML-style CTFE markup (with bidirectional `@{ ... }` nesting and
 * named `Slot` placeholders), `@nogc` frame arenas, and all 13 `dew.adapters`
 * foreign format translators.
 */
module dui.hybrid;

import dew;
import dui.app;
import dui.controls.button : StyledButton;
import dui.display.text : Label;
import dui.layout.stack : Card, CardHeader;
import dui.state;
import dui.theme;

/// Compile-time markup entry tailored for `dui` apps and components.
/// Supports `@{ ... }` inline Pure D splices and `Slot { name: "..."; }` bindings.
template duiMarkup(string src, string[string] slots = null)
{
    enum duiMarkup = uiMarkup!(src, slots);
}

/// Compile-time entry lowering any supported foreign format into `dui`-ready Pure D DSL code.
template duiImport(AdapterFormat fmt, string src, string styleSrc = null, string[string] slots = null)
{
    private enum _markup = translateToMarkup(fmt, src, styleSrc);
    enum duiImport = uiMarkup!(_markup, slots);
}

/// Runtime entry point ingesting any supported foreign layout/data format into a `dui` `Widget` tree.
Widget buildThemedAdapterView(AdapterFormat fmt, string src, string styleSrc = null,
    const(ClickHandler[string]) handlers = null) @safe
{
    return buildFromAdapter(fmt, src, styleSrc, handlers);
}

unittest
{
    import std.format : format;

    Arena arena;
    State!int count = State!int(0);
    DuiApp app;
    app.useFrameArena(&arena);
    app.bind(count);

    app.init((ref UiBuilder ui) {
        auto dynamicLabel = format("count=%s", count.value);
        auto innerMarkup = mixin(duiMarkup!(`
            VStack {
                spacing: 8;
                Text { text: @{ dynamicLabel }; bold: true; }
                Slot { name: "actions"; Button { text: "Fallback"; } }
                @{ Label("Nested DUI Label", LabelStyle.secondary) }
            }
        `, [
            "actions": `StyledButton("Increment", ButtonVariant.accent, () @safe { count = count.value + 1; })`,
        ]));
        return Card(
            CardHeader("Hybrid Engine", "Pure D + CTFE Markup + Arena"),
            innerMarkup
        );
    }, new SoftwareBackend(480, 320));

    app.dew.resize(480, 320);
    app.frame();
    assert(arena.bytesUsed() > 0);

    float bx = 0, by = 0, bw = 0, bh = 0;
    bool sawCount, sawNested, sawBtn;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.text == "count=0") sawCount = true;
        if (n.text == "Nested DUI Label") sawNested = true;
        if (n.kind == NodeKind.Button && n.text == "Increment")
        {
            sawBtn = true;
            bx = n.x;
            by = n.y;
            bw = n.w;
            bh = n.h;
        }
    }
    assert(sawCount && sawNested && sawBtn);
    assert(app.tap(bx + bw * 0.5f, by + bh * 0.5f));
    assert(count.value == 1);

    // Verify all foreign formats lower cleanly inside a DuiApp
    DuiApp fapp;
    fapp.init((ref UiBuilder ui) {
        auto q = mixin(duiImport!(AdapterFormat.qml, `Column { Text { text: "QML"; } }`));
        auto m = mixin(duiImport!(AdapterFormat.makepad, `<View> { flow: Down, <Label> { text: "MP" } }`));
        auto e = mixin(duiImport!(AdapterFormat.enaml, "VBox:\n    Label:\n        text = \"EN\"\n"));
        auto r = mixin(duiImport!(AdapterFormat.rsx, `rsx! { div { p { "RSX" } } }`));
        auto j = mixin(duiImport!(AdapterFormat.jsx, `<VStack><Text>JSX</Text></VStack>`));
        auto rm = mixin(duiImport!(AdapterFormat.rmlui, `<rml><body><p>RML</p></body></rml>`));
        auto ux = mixin(duiImport!(AdapterFormat.uxml, `<ui:UXML><ui:Label text="UXML" /></ui:UXML>`));
        auto gd = mixin(duiImport!(AdapterFormat.godot, "[node name=\"R\" type=\"Label\"]\ntext = \"GD\"\n"));
        auto no = mixin(duiImport!(AdapterFormat.noesis, `<StackPanel><TextBlock Text="NO"/></StackPanel>`));
        auto kd = mixin(duiImport!(AdapterFormat.kdl, `VStack { Text "KDL" }`));
        auto rn = mixin(duiImport!(AdapterFormat.ron, `VStack(children: [Text("RON")])`));
        auto js = mixin(duiImport!(AdapterFormat.json, `{"type":"VStack","children":[{"type":"Text","text":"JSON"}]}`));
        auto rt = buildThemedAdapterView(AdapterFormat.json, `{"type":"Text","text":"RT"}`);
        return VStack(q, m, e, r, j, rm, ux, gd, no, kd, rn, js, rt);
    }, new SoftwareBackend(480, 480));
    fapp.frame();
    assert(fapp.dew.ui.store.length >= 20);
}
