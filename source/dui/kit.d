/**
 * Shared composition helpers unified from Vibrato and Notorious onto `dui`.
 */
module dui.kit;

import dew;
import dew.layout : measureText;
import dui.components : Label;
import dui.forms : boundTextField;
import dui.state : State;
import dui.text_edit : TextEditState;
import dui.theme : LabelStyle;
import dui.theme_paint : SurfaceRole, hintSurface;
import std.algorithm : min;

/// Vertical stack that stretches children to full width.
Widget Col(Widget[] kids...) @safe
{
    return VStack(kids).spacing(8).alignItems(AlignItems.Stretch).width(Length.percent(100));
}

/// Horizontal row of controls, vertically centered.
Widget Row(Widget[] kids...) @safe
{
    return HStack(kids).spacing(8).alignItems(AlignItems.Center);
}

/// Full-width horizontal row (spacers work inside).
Widget WideRow(Widget[] kids...) @safe
{
    return HStack(kids).spacing(8).alignItems(AlignItems.Center).width(Length.percent(100));
}

/// Column that splits >100 children into nested groups to stay safely under per-node child caps.
Widget LongCol(Widget[] kids, float spacingPx = 6f) @safe
{
    enum size_t chunk = 100;
    if (kids.length <= chunk)
        return VStack(kids).spacing(spacingPx).alignItems(AlignItems.Stretch).width(Length.percent(100));
    Widget[] groups;
    for (size_t i = 0; i < kids.length; i += chunk)
    {
        const end = min(kids.length, i + chunk);
        groups ~= VStack(kids[i .. end])
            .spacing(spacingPx)
            .alignItems(AlignItems.Stretch)
            .width(Length.percent(100));
    }
    return LongCol(groups, spacingPx);
}

/// Clickable list row with theme-aware hover/selected surface.
Widget ClickRow(Widget content, bool selected, ClickHandler onClick,
    float padX = 10f, float padY = 6f, float spacingPx = 8f, float radius = 6f) @trusted
{
    auto row = HStack(content)
        .paddingXY(padX, padY)
        .spacing(spacingPx)
        .alignItems(AlignItems.Center)
        .width(Length.percent(100))
        .focusable()
        .onClick(onClick);
    return hintSurface(row, selected ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, radius);
}

/// Rounded single-line text field bound to a `State!string`.
Widget FieldBox(ref State!string target, const(char)[] placeholder, float heightPx = 32f,
    void delegate() @safe onEnter = null, TextEditState explicitState = null,
    string fieldKey = null) @trusted
{
    return hintSurface(
        boundTextField(target, placeholder, onEnter, explicitState, fieldKey)
            .width(Length.percent(100))
            .height(heightPx),
        SurfaceRole.none, false, 6f);
}

/// Button row wrapped to `maxWidth` logical px (labels estimated via `measureText`).
Widget ButtonWrap(Widget[] buttons, const(char)[][] labels, float maxWidth = 0f,
    float spacingPx = 6f) @trusted
{
    const limit = maxWidth > 160f ? maxWidth : (maxWidth > 0f ? 160f : 640f);
    Widget[] rows;
    Widget[] cur;
    float used = 0f;
    foreach (i, b; buttons)
    {
        const w = (i < labels.length ? measureText(labels[i], 13, false) : 80f) + 38f;
        if (cur.length && used + w > limit)
        {
            rows ~= HStack(cur).spacing(spacingPx).alignItems(AlignItems.Center);
            cur = null;
            used = 0f;
        }
        cur ~= b;
        used += w + spacingPx;
    }
    if (cur.length)
        rows ~= HStack(cur).spacing(spacingPx).alignItems(AlignItems.Center);
    if (!rows.length)
        return Container().height(0);
    if (rows.length == 1)
        return rows[0];
    return VStack(rows).spacing(spacingPx).alignItems(AlignItems.Start).width(Length.percent(100));
}

/// Page title with optional muted lede subtitle.
Widget PageHeader(const(char)[] title, const(char)[] lede = null) @safe
{
    if (!lede.length)
        return Label(title, LabelStyle.title1);
    return Col(
        Label(title, LabelStyle.title1),
        Label(lede, LabelStyle.secondary).wrap(true)
    ).spacing(4);
}

/// Horizontal `key: value` metadata row.
Widget KeyValueRow(const(char)[] key, const(char)[] value) @safe
{
    return Row(
        Label(key, LabelStyle.headline),
        Label(value.length ? value : "—", LabelStyle.body)
    );
}

unittest
{
    import dui.app;
    import dui.components : StyledButton;

    State!string text = State!string("hello");
    DuiApp app;
    app.bind(text);
    app.init((ref UiBuilder ui) {
        Widget[] many;
        foreach (i; 0 .. 125)
            many ~= Label("row", LabelStyle.body);
        return Col(
            PageHeader("Title", "Subtitle"),
            WideRow(KeyValueRow("Key", "Val"), Spacer()),
            FieldBox(text, "Placeholder"),
            ClickRow(Label("Pick me"), true, null),
            ButtonWrap([StyledButton("Alpha"), StyledButton("Beta"), StyledButton("Gamma")],
                ["Alpha", "Beta", "Gamma"], 200f),
            LongCol(many)
        );
    }, new SoftwareBackend(480, 360));

    app.dew.resize(480, 360);
    app.frame();
    assert(app.dew.list.cmds.length > 0);
}
