/// Navigation sidebar widget (`Sidebar`) and zero-jitter `NavRow`.
module dui.navigation.sidebar;

import dew;
import dew.units : JustifyContent;
import dui.anim : AnimationRegistry;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label, VectorIcon;
import dui.state;
import dui.theme : LabelStyle, ThemeTokens;
import dui.theme_paint : SurfaceRole, hintCustomPaint, hintPostPaint, hintSuppressSelectionPill, hintSurface;
import std.algorithm : max;

private final class SidebarIndicatorBox
{
    float baseY = 0f;
}

/// Capture a value `val` by copy in its own frame so click handlers built inside
/// `foreach` loops never alias the last iteration's loop variable.
ClickHandler bindClick(T)(void delegate(T) @safe cb, T val) @safe
{
    return () @safe {
        if (cb !is null)
            cb(val);
    };
}

private ClickHandler makeSelectHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted { *statePtr = idx; };
}

/// Declarative navigation entry for `NavList` and `Sidebar`.
struct SidebarItem
{
    const(IconGlyph)* icon = null;
    const(char)[] label;
    const(char)[] badgeText = null;
    const(IconGlyph)* trailingIcon = null;
    string focusKey = null;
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
    float rowHeight = 32f, bool suppressSelectionPill = false) @trusted
{
    Widget[] children;
    if (icon !is null)
        children ~= VectorIcon(icon, 16);
    auto lbl = Label(label, LabelStyle.body).flexGrow(1).minWidth(0).clipContent(true);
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
    row = hintSurface(row, selected ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 6f);
    return suppressSelectionPill ? hintSuppressSelectionPill(row, true) : row;
}

/// Build stacked zero-jitter `NavRow` widgets from declarative `SidebarItem` entries.
/// Captures each item's index safely via `bindClick` so clicking any item selects that item.
Widget[] NavList(const(SidebarItem)[] items, size_t activeIndex,
    void delegate(size_t) @safe onSelect, float rowHeight = 32f,
    bool suppressSelectionPill = false) @trusted
{
    Widget[] rows;
    rows.reserve(items.length);
    foreach (idx, ref item; items)
    {
        rows ~= NavRow(
            item.icon,
            item.label,
            activeIndex == idx,
            onSelect !is null ? bindClick(onSelect, idx) : null,
            item.focusKey,
            item.trailingIcon,
            item.badgeText,
            rowHeight,
            suppressSelectionPill,
        );
    }
    return rows;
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
            .justifyContent(JustifyContent.Start)
            .padding(8)
            .width(sidebarWidth)
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar, true);
}

/// Callback-driven navigation sidebar with icons, optional header/footer slots, safe index capture,
/// and optional `RectSpring`-gliding selection pill.
Widget Sidebar(const(SidebarItem)[] items, size_t activeIndex,
    void delegate(size_t) @safe onSelect, float sidebarWidth = 200,
    Widget[] header = null, Widget[] footer = null, float rowHeight = 32f,
    float spacing = 4f, float padding = 10f,
    AnimationRegistry* anims = null, string indicatorKey = null) @trusted
{
    const bool useSpringPill = anims !is null && indicatorKey.length && items.length > 0;
    Widget[] children;
    children.reserve(header.length + items.length + (footer.length ? footer.length + 1 : 0));
    children ~= header;
    auto navRows = NavList(items, activeIndex, onSelect, rowHeight, useSpringPill);
    SidebarIndicatorBox box = useSpringPill ? new SidebarIndicatorBox() : null;
    if (useSpringPill)
    {
        const clamped = activeIndex < navRows.length ? activeIndex : 0;
        navRows[clamped] = hintCustomPaint(navRows[clamped],
            (ref DisplayList, const ref ThemeTokens, float, float ry, float, float rh) @safe
        {
            anims.setIndicatorTarget(indicatorKey, ry - box.baseY + 6f, max(8f, rh - 12f));
        });
    }
    children ~= navRows;
    if (footer.length > 0)
    {
        children ~= Spacer();
        children ~= footer;
    }
    auto sb = hintSurface(
        VStack(children)
            .spacing(spacing)
            .justifyContent(JustifyContent.Start)
            .padding(padding)
            .width(sidebarWidth)
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar, true);

    if (useSpringPill)
    {
        const float pillX = padding + 5f;
        sb = hintCustomPaint(sb, (ref DisplayList, const ref ThemeTokens, float, float sy, float, float) @safe
        {
            box.baseY = sy;
        });
        sb = hintPostPaint(sb, (ref DisplayList list, const ref ThemeTokens tokens,
            float sx, float sy, float, float) @safe
        {
            float relY = 0f;
            float pillH = 0f;
            if (anims.getIndicator(indicatorKey, relY, pillH) && pillH > 4f)
                list.fillRoundedRect(sx + pillX, sy + relY, 3f, max(6f, pillH), 1.5f, tokens.colors.focusRing);
        });
    }
    return sb;
}

/// State-bound convenience overload for `SidebarItem` navigation sidebars.
Widget Sidebar(const(SidebarItem)[] items, ref State!size_t activeIndex,
    float sidebarWidth = 200, Widget[] header = null, Widget[] footer = null,
    float rowHeight = 32f, float spacing = 4f, float padding = 10f) @trusted
{
    auto ptr = &activeIndex;
    return Sidebar(
        items,
        activeIndex.value,
        (size_t idx) @trusted { *ptr = idx; },
        sidebarWidth,
        header,
        footer,
        rowHeight,
        spacing,
        padding,
    );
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

    // 3. Verify clicking every row in rich Sidebar(SidebarItem[], ...) selects that exact index
    {
        import dew.backend.software : SoftwareBackend;
        import dui.app : DuiApp;
        import dui.icons_lucide : lucideActivity, lucideChartLine, lucideMonitor, lucideVideo;
        import std.algorithm : sort;

        static struct RowBox
        {
            float cx, cy, y;
        }

        RowBox[] collectClickableRows(ref NodeStore store)
        {
            RowBox[] outRows;
            foreach (ref n; store.nodes)
            {
                if (n.kind == NodeKind.HStack && n.onClick !is null && n.w > 10 && n.h > 10)
                    outRows ~= RowBox(n.x + n.w * 0.5f, n.y + n.h * 0.5f, n.y);
            }
            outRows.sort!((a, b) => a.y < b.y);
            return outRows;
        }

        SidebarItem[4] items = [
            SidebarItem(lucideVideo(), "Recording"),
            SidebarItem(lucideChartLine(), "PresentMon"),
            SidebarItem(lucideActivity(), "Diagnostics"),
            SidebarItem(lucideMonitor(), "Environment"),
        ];
        size_t picked = 99;
        State!size_t activeIdx = State!size_t(0);
        DuiApp app;
        app.bind(activeIdx);
        app.init((ref UiBuilder ui) {
            return Sidebar(
                items[],
                activeIdx.value,
                (size_t i) @safe {
                    picked = i;
                    activeIdx = i;
                },
                220f,
                [Label("HEADER", LabelStyle.title3).height(26)],
                [Label("FOOTER", LabelStyle.caption).height(16)],
                36f,
            );
        }, new SoftwareBackend(220, 400));
        app.dew.resize(220, 400);
        app.frame();

        foreach (size_t expected; 0 .. 4)
        {
            auto rows = collectClickableRows(app.dew.ui.store);
            assert(rows.length == 4);
            assert(app.tap(rows[expected].cx, rows[expected].cy));
            assert(picked == expected);
            assert(activeIdx.value == expected);
        }

        // 4. Verify plain Sidebar(const(char)[][], State!size_t) overload via DuiApp.tap
        State!size_t plainActive = State!size_t(3);
        DuiApp plainApp;
        plainApp.bind(plainActive);
        plainApp.init((ref UiBuilder ui) {
            return Sidebar(["Home", "Tools", "Environments", "Storage"], plainActive, 220f);
        }, new SoftwareBackend(220, 400));
        plainApp.dew.resize(220, 400);
        plainApp.frame();

        foreach (size_t expected; 0 .. 4)
        {
            auto rows = collectClickableRows(plainApp.dew.ui.store);
            assert(rows.length == 4);
            assert(plainApp.tap(rows[expected].cx, rows[expected].cy));
            assert(plainActive.value == expected);
        }
    }
}
