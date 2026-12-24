/// Navigation sidebar widget (`Sidebar`) and zero-jitter `NavRow`.
module dui.navigation.sidebar;

import dew;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label, VectorIcon;
import dui.state;
import dui.theme : LabelStyle;
import dui.theme_paint : SurfaceRole, hintSurface;

private ClickHandler makeSelectHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted { *statePtr = idx; };
}

/**
 * Fixed-height, zero-jitter sidebar navigation row.
 *
 * Uses constant height (`rowHeight`), constant non-bold `LabelStyle.body` metrics,
 * an inset selection pill painted inside the row box (no layout shift on click),
 * and `CursorShape.Pointer`.
 */
Widget NavRow(const(IconGlyph)* icon, const(char)[] label, bool selected,
    ClickHandler onClick, string focusKeyStr = null,
    const(IconGlyph)* trailingIcon = null, const(char)[] badgeText = null,
    float rowHeight = 32f) @trusted
{
    Widget[] children;
    if (icon !is null)
        children ~= VectorIcon(icon, 16);
    auto lbl = Label(label, LabelStyle.body).flexGrow(1);
    children ~= lbl;
    if (badgeText.length)
        children ~= Badge(badgeText, selected ? BadgeVariant.accent : BadgeVariant.secondary);
    if (trailingIcon !is null)
        children ~= VectorIcon(trailingIcon, 13);

    auto row = HStack(children)
        .spacing(8)
        .paddingXY(10, 6)
        .height(rowHeight)
        .alignItems(AlignItems.Center)
        .width(Length.percent(100))
        .focusable(true)
        .touchFriendly(true)
        .cursor(CursorShape.Pointer);
    if (focusKeyStr.length)
        row = row.focusKey(focusKeyStr);
    if (onClick !is null)
        row = row.onClick(onClick);
    return hintSurface(row, selected ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 6f);
}

/// Navigation sidebar with stacked zero-jitter selectable items (defaults to 200px width).
Widget Sidebar(const(char)[][] items, ref State!size_t activeIndex, float sidebarWidth = 200) @trusted
{
    Widget[] rows;
    rows.reserve(items.length);
    auto ptr = &activeIndex;
    foreach (idx, item; items)
    {
        const isSelected = activeIndex.value == idx;
        rows ~= NavRow(null, item, isSelected, makeSelectHandler(ptr, idx));
    }
    return hintSurface(
        VStack(rows)
            .spacing(3)
            .padding(8)
            .width(sidebarWidth)
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar, true);
}

unittest
{
    import dew.layout : layoutTree;
    import dui.controls.button : StyledButton, ClickRow, Hyperlink, VectorIconButton, IconLabelButton;
    import dui.icons_lucide : lucideSettings;
    import dui.theme : ButtonVariant;
    import std.math : abs;

    // 1. Verify zero-jitter geometry across selection changes on Sidebar / NavRow
    State!size_t active = State!size_t(0);
    UiBuilder ui;
    beginUi(ui);
    auto sb0 = Sidebar(["Home", "Tools", "Environments", "Storage"], active, 220f);
    layoutTree(ui.store, sb0.id, 220f, 400f);
    float[4] y0, h0, w0;
    size_t k = 0;
    for (auto c = ui.store[sb0.id].firstChild; c.valid && k < 4; c = ui.store[c].nextSibling, k++)
    {
        y0[k] = ui.store[c].y;
        h0[k] = ui.store[c].h;
        w0[k] = ui.store[c].w;
        assert(ui.store[c].cursor == CursorShape.Pointer);
    }
    endUi();

    active = 2;
    UiBuilder ui2;
    beginUi(ui2);
    auto sb2 = Sidebar(["Home", "Tools", "Environments", "Storage"], active, 220f);
    layoutTree(ui2.store, sb2.id, 220f, 400f);
    k = 0;
    for (auto c = ui2.store[sb2.id].firstChild; c.valid && k < 4; c = ui2.store[c].nextSibling, k++)
    {
        assert(abs(ui2.store[c].y - y0[k]) < 0.001f);
        assert(abs(ui2.store[c].h - h0[k]) < 0.001f);
        assert(abs(ui2.store[c].w - w0[k]) < 0.001f);
        assert(ui2.store[c].cursor == CursorShape.Pointer);
    }
    endUi();

    // 2. Verify pointer cursor on all core clickable controls
    UiBuilder ui3;
    beginUi(ui3);
    auto b1 = StyledButton("Go", ButtonVariant.bordered, () @safe {});
    auto b2 = VectorIconButton(lucideSettings(), () @safe {});
    auto b3 = IconLabelButton(lucideSettings(), "Prefs", () @safe {});
    auto b4 = Hyperlink("Open", () @safe {});
    auto b5 = ClickRow(Label("Item", LabelStyle.body), false, () @safe {});
    assert(ui3.store[b1.id].cursor == CursorShape.Pointer);
    assert(ui3.store[b2.id].cursor == CursorShape.Pointer);
    assert(ui3.store[b3.id].cursor == CursorShape.Pointer);
    assert(ui3.store[b4.id].cursor == CursorShape.Pointer);
    assert(ui3.store[b5.id].cursor == CursorShape.Pointer);
    endUi();
}
