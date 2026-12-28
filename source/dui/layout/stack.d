/// Pure spatial framing containers: `Col`, `Row`, `WideRow`, `LongCol`, `ButtonWrap`, `Separator`, `Card`, `CardHeader`, `GroupBox`, `SettingRow`, `formRow`.
module dui.layout.stack;

import dew;
import dew.layout : measureText;
import dui.display.text : Label;
import dui.theme : LabelStyle;
import dui.theme_paint : AccentEdge, EdgeAccentStyle, SurfaceRole, hintEdgeAccent, hintSurface;
import std.algorithm : max, min;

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

/// Button row wrapped to `maxWidth` logical px (labels estimated via `measureText`).
/// When `maxWidth <= 0f`, emits an auto-reflowing `FlowBox` so buttons wrap to the container's real width.
Widget ButtonWrap(Widget[] buttons, const(char)[][] labels, float maxWidth = 0f,
    float spacingPx = 6f) @trusted
{
    if (!buttons.length)
        return Container().height(0);
    if (maxWidth <= 0f)
    {
        return HStack(buttons)
            .spacing(spacingPx)
            .flexWrap(FlexWrap.Wrap)
            .width(Length.percent(100))
            .marginTop(4f)
            .marginBottom(4f)
            .alignItems(AlignItems.Center);
    }
    const limit = maxWidth > 160f ? maxWidth : 160f;
    Widget[] rows;
    Widget[] cur;
    float used = 0f;
    foreach (i, b; buttons)
    {
        const w = (i < labels.length
            ? max(measureText(labels[i], 13, false), measureText(labels[i], 13, true))
            : 80f) + 40f;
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
        return rows[0].marginTop(4f).marginBottom(4f);
    return VStack(rows).spacing(spacingPx).marginTop(4f).marginBottom(4f).alignItems(AlignItems.Start).width(Length.percent(100));
}

unittest
{
    import dui.controls.button : StyledButton;
    import dui.theme : ButtonVariant;
    import dew.units : FlexWrap;
    UiBuilder b;
    beginUi(b);
    scope (exit) endUi();
    auto row = ButtonWrap([StyledButton("One", ButtonVariant.secondary, null), StyledButton("Two", ButtonVariant.secondary, null)], null, 0f, 8f);
    assert(b.store[row.id].flexWrap == FlexWrap.Wrap);
}

/// Horizontal or vertical 1px divider line.
Widget Separator(bool vertical = false) @safe
{
    auto w = vertical
        ? Container().width(1).height(Length.percent(100))
        : Container().width(Length.percent(100)).height(1).marginTop(4f).marginBottom(4f);
    return hintSurface(w, SurfaceRole.divider);
}

/// Edge-to-edge 1px chrome divider with zero outer margins (prevents banding between toolbar/sidebar and content).
Widget FlushSeparator(bool vertical = false) @safe
{
    auto w = vertical
        ? Container().width(1).height(Length.percent(100)).margin(0)
        : Container().width(Length.percent(100)).height(1).margin(0);
    return hintSurface(w, SurfaceRole.divider);
}

/// Elevated card surface with crisp rounded border and comfortable breathing room.
Widget Card(Widget[] kids...) @safe
{
    return hintSurface(
        VStack(kids).spacing(10).padding(14).marginTop(4f).marginBottom(4f).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);
}

/**
 * Generalized edge-accented card (`left`, `right`, `top`, `bottom`).
 * Automatically clips the accent bar inside the card's rounded corners when `edgeInset == 0`,
 * or floats a detached pill at `edgeInset > 0`, and pre-fills an inner content container
 * with baked-in clearance (`edgeInset + thickness + contentGap`) along the accented edge so
 * callers can drop content directly inside without manual padding math.
 */
Widget EdgeAccentCard(EdgeAccentStyle accent, Widget[] kids...) @safe
{
    return EdgeAccentCard(accent, SurfaceRole.card, true, 10f, 12f, 6f, kids);
}

/// Full overload for `EdgeAccentCard` specifying surface role, border, corner radius, base padding, and spacing.
Widget EdgeAccentCard(EdgeAccentStyle accent, SurfaceRole role, bool border,
    float radius, float basePad, float spacingPx, Widget[] kids...) @safe
{
    const float accentOffset = accent.contentOffset();
    const float padL = accent.edge == AccentEdge.left ? max(basePad, accentOffset) : basePad;
    const float padR = accent.edge == AccentEdge.right ? max(basePad, accentOffset) : basePad;
    const float padT = accent.edge == AccentEdge.top ? max(basePad, accentOffset) : basePad;
    const float padB = accent.edge == AccentEdge.bottom ? max(basePad, accentOffset) : basePad;

    // Pre-filled inner content column with asymmetric offsets along the accented edge.
    // Using explicit Spacer strips for horizontal/vertical offsets guarantees exact layout
    // clearance regardless of parent margin collapsing rules.
    auto inner = VStack(kids)
        .spacing(spacingPx)
        .padding(0)
        .flexGrow(1)
        .minWidth(0)
        .alignItems(AlignItems.Stretch);

    Widget midRow = HStack(
        Container().width(padL).height(1),
        inner,
        Container().width(padR).height(1)
    ).spacing(0).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    auto shell = VStack(
        Container().width(1).height(padT),
        midRow,
        Container().width(1).height(padB)
    ).spacing(0)
        .padding(0)
        .width(Length.percent(100))
        .clipContent(true)
        .alignItems(AlignItems.Stretch);

    shell = hintSurface(shell, role, border, radius);
    if (accent.edge != AccentEdge.none)
        shell = hintEdgeAccent(shell, accent);
    return shell;
}

unittest
{
    import dew.layout : layoutTree;
    UiBuilder b;
    beginUi(b);
    scope (exit) endUi();

    foreach (edge; [AccentEdge.left, AccentEdge.right, AccentEdge.top, AccentEdge.bottom])
    {
        foreach (inset; [0f, 6f])
        {
            EdgeAccentStyle st;
            st.edge = edge;
            st.edgeInset = inset;
            st.thickness = 4f;
            st.contentGap = 12f;
            auto marker = Label("Hello").height(20).width(Length.percent(100));
            auto card = EdgeAccentCard(st, SurfaceRole.card, true, 10f, 10f, 4f, marker);
            layoutTree(b.store, card.id, 300f, 200f);
            const outer = b.store[card.id];
            const inner = b.store[marker.id];
            const expected = inset + 4f + 12f;
            if (edge == AccentEdge.left)
                assert(inner.x - outer.x >= expected - 0.1f);
            else if (edge == AccentEdge.right)
                assert((outer.x + outer.w) - (inner.x + inner.w) >= expected - 0.1f);
            else if (edge == AccentEdge.top)
                assert(inner.y - outer.y >= expected - 0.1f);
            else if (edge == AccentEdge.bottom)
                assert((outer.y + outer.h) - (inner.y + inner.h) >= expected - 0.1f);
        }
    }
}

/// Standardized section header holding a consistent vertical slot whether or not an action/badge sits on the right.
Widget SectionHeader(const(char)[] title, Widget rightAction = Widget.init, float minHeaderHeight = 32f) @safe
{
    auto titleLbl = Label(title, LabelStyle.title3).margin(0);
    if (rightAction.id.valid)
    {
        rightAction.margin(0);
        return HStack(titleLbl, Spacer(), rightAction)
            .spacing(8)
            .minHeight(minHeaderHeight)
            .marginTop(2f)
            .marginBottom(4f)
            .width(Length.percent(100))
            .alignItems(AlignItems.Center);
    }
    return HStack(titleLbl, Spacer())
        .spacing(8)
        .minHeight(minHeaderHeight)
        .marginTop(2f)
        .marginBottom(4f)
        .width(Length.percent(100))
        .alignItems(AlignItems.Center);
}

/// Standard card title + optional muted subtitle header.
Widget CardHeader(const(char)[] title, const(char)[] subtitle = null) @safe
{
    if (subtitle.length)
        return VStack(
            Label(title, LabelStyle.title3).wrap(true).width(Length.percent(100)),
            Label(subtitle, LabelStyle.secondary).wrap(true).width(Length.percent(100))
        ).spacing(2).alignItems(AlignItems.Stretch);
    return Label(title, LabelStyle.title3).wrap(true).width(Length.percent(100));
}

/// Vertically-centered settings row pairing left title/description with a right-aligned control.
Widget SettingRow(const(char)[] title, const(char)[] description, Widget control) @safe
{
    Widget[] leftKids;
    leftKids ~= Label(title, LabelStyle.headline).wrap(true).width(Length.percent(100));
    if (description.length)
        leftKids ~= Label(description, LabelStyle.caption).wrap(true).width(Length.percent(100));
    auto leftCol = VStack(leftKids)
        .spacing(2)
        .flexGrow(1)
        .minWidth(0)
        .alignItems(AlignItems.Stretch);

    return HStack(leftCol, control)
        .spacing(16)
        .paddingXY(2, 2)
        .width(Length.percent(100))
        .alignItems(AlignItems.Center);
}

/// Titled bordered group container (HTML `<fieldset><legend>` / .NET `GroupBox`).
Widget GroupBox(const(char)[] title, Widget[] kids...) @safe
{
    Widget[] body;
    body.reserve(kids.length + 2);
    body ~= Label(title, LabelStyle.headline);
    body ~= Separator(false);
    foreach (k; kids)
        body ~= k;
    return Card(body);
}

Widget formRow(const(char)[] label, Widget control) @safe
{
    return VStack(
        Text(label).fontSize(12).bold(),
        control
    ).spacing(4).alignItems(AlignItems.Stretch);
}
