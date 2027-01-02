/// Navigation sidebar widget (`Sidebar`) and zero-jitter `NavRow`.
module dui.navigation.sidebar;

import dew;
import dew.layout;
import dew.units : JustifyContent;
import dui.anim : AnimationRegistry;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label, VectorIcon;
import dui.icons_lucide : lucidePanelLeft;
import dui.layout.scroll : scrollEdgeFadeAbove;
import dui.layout.stack : Separator;
import dui.state;
import dui.theme : LabelStyle, ThemeTokens;
import dui.theme_paint : SurfaceRole, hintCustomPaint, hintHoverFlyout, hintPostPaint,
    hintSelectionMarkUnder, hintSuppressSelectionPill, hintSurface;
import std.algorithm : max;
import std.string : startsWith;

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
        .spacing(7)
        .paddingXY(12, 6)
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

// ── Composable collapsible icon-only sidebar (`CollapsibleSidebar` + hover flyout groups) ──

/// Single navigable action entry inside a `CollapsibleSidebar` or `SidebarGroup`.
struct SidebarActionItem
{
    string id;
    const(IconGlyph)* icon = null;
    string label;
    string badgeText;
    bool selected;
    ClickHandler onClick;
    string focusKey;
}

/// Composable tab-group / section that expands inline when the sidebar is wide,
/// and collapses to ONE section icon (hovering 0.5s opens its scrollable item overlay).
struct SidebarGroup
{
    string id;
    string title;
    const(IconGlyph)* icon = null;
    SidebarActionItem[] items;
    Widget footerAction;
    string emptyText = "None yet";

    bool hasSelectedChild() const @safe pure nothrow
    {
        foreach (ref it; items)
            if (it.selected)
                return true;
        return false;
    }
}

enum SidebarEntryKind : ubyte
{
    item,
    group,
    separator,
}

/// Tagged union entry composing a `CollapsibleSidebar`.
struct SidebarEntry
{
    SidebarEntryKind kind = SidebarEntryKind.item;
    SidebarActionItem item_;
    SidebarGroup group_;

    static SidebarEntry item(SidebarActionItem it) @safe
    {
        SidebarEntry e;
        e.kind = SidebarEntryKind.item;
        e.item_ = it;
        return e;
    }

    static SidebarEntry group(SidebarGroup g) @safe
    {
        SidebarEntry e;
        e.kind = SidebarEntryKind.group;
        e.group_ = g;
        return e;
    }

    static SidebarEntry separator() @safe
    {
        SidebarEntry e;
        e.kind = SidebarEntryKind.separator;
        return e;
    }
}

private Widget railIconButton(const(IconGlyph)* icon, bool selected, ClickHandler onClick,
    string flyoutId, bool isGroup, string label, string focusKeyStr = null) @trusted
{
    auto ic = icon !is null ? VectorIcon(icon, 18) : Container().width(18).height(18);
    auto box = HStack(ic)
        .width(38)
        .height(38)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center)
        .focusable(true)
        .cursor(CursorShape.Pointer);
    if (focusKeyStr.length)
        box = box.focusKey(focusKeyStr);
    if (onClick !is null)
        box = box.onClick(onClick);
    box = hintSurface(box, selected ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 8f);
    if (selected)
        box = hintSelectionMarkUnder(box, true);
    if (flyoutId.length)
        box = hintHoverFlyout(box, flyoutId, isGroup, label);
    return box;
}

/// Sidebar collapse / expand control. Apps usually place this in the top bar
/// beside other sidebar and macro tools, not inside the rail header.
Widget SidebarCollapseButton(bool collapsed, ClickHandler onToggleCollapse,
    string anchor = "nav:toggle-collapse") @trusted
{
    return railIconButton(lucidePanelLeft(), false, onToggleCollapse,
        "item:__toggle__", false, collapsed ? "Expand sidebar" : "Collapse sidebar", anchor)
        .anchorId(anchor);
}

/// Composable sidebar supporting full expanded mode and compact icon-only rail mode.
/// Groups collapse to a single section icon; static items collapse to their own icons.
/// Pass `showCollapseToggle = false` when the host puts `SidebarCollapseButton` in the top bar.
Widget CollapsibleSidebar(const(SidebarEntry)[] entries, bool collapsed,
    ClickHandler onToggleCollapse, float expandedWidth = 228f, float collapsedWidth = 56f,
    Widget[] header = null, Widget[] footer = null, string scrollAnchor = "sidebar-nav",
    bool showCollapseToggle = true) @trusted
{
    Widget[] topKids;
    if (showCollapseToggle)
    {
        auto toggleIcon = SidebarCollapseButton(collapsed, onToggleCollapse);
        if (collapsed)
        {
            topKids ~= HStack(toggleIcon)
                .width(Length.percent(100))
                .justifyContent(JustifyContent.Center)
                .alignItems(AlignItems.Center);
        }
        else
        {
            Widget[] rowKids;
            rowKids ~= header;
            if (!header.length)
                rowKids ~= Spacer();
            rowKids ~= toggleIcon;
            topKids ~= HStack(rowKids)
                .spacing(6)
                .paddingXY(8, 2)
                .width(Length.percent(100))
                .alignItems(AlignItems.Center);
        }
    }
    else if (!collapsed && header.length)
    {
        topKids ~= HStack(header)
            .spacing(6)
            .paddingXY(8, 2)
            .width(Length.percent(100))
            .alignItems(AlignItems.Center);
    }

    Widget[] body;
    foreach (ref entry; entries)
    {
        final switch (entry.kind)
        {
        case SidebarEntryKind.separator:
            body ~= Separator(false);
            break;
        case SidebarEntryKind.item:
            if (collapsed)
            {
                body ~= HStack(railIconButton(entry.item_.icon, entry.item_.selected,
                    entry.item_.onClick, "item:" ~ entry.item_.id, false,
                    entry.item_.label, entry.item_.focusKey))
                    .width(Length.percent(100))
                    .justifyContent(JustifyContent.Center);
            }
            else
            {
                body ~= NavRow(entry.item_.icon, entry.item_.label, entry.item_.selected,
                    entry.item_.onClick, entry.item_.focusKey, null,
                    entry.item_.badgeText);
            }
            break;
        case SidebarEntryKind.group:
            if (collapsed)
            {
                body ~= HStack(railIconButton(entry.group_.icon, entry.group_.hasSelectedChild(),
                    null, "group:" ~ entry.group_.id, true, entry.group_.title,
                    "nav:group:" ~ entry.group_.id))
                    .width(Length.percent(100))
                    .justifyContent(JustifyContent.Center);
            }
            else
            {
                body ~= Label(entry.group_.title, LabelStyle.caption)
                    .paddingXY(4, 2);
                if (!entry.group_.items.length)
                {
                    body ~= Label(entry.group_.emptyText, LabelStyle.secondary)
                        .paddingXY(8, 2);
                }
                else
                {
                    foreach (ref it; entry.group_.items)
                    {
                        body ~= NavRow(it.icon, it.label, it.selected, it.onClick,
                            it.focusKey, null, it.badgeText);
                    }
                }
                if (entry.group_.footerAction.id.valid)
                    body ~= cast(Widget) entry.group_.footerAction;
            }
            break;
        }
    }

    Widget chin;
    float chinH = 0f;
    if (footer.length)
    {
        chin = hintSurface(
            VStack(footer)
                .spacing(collapsed ? 4 : 6)
                .paddingXY(collapsed ? 0 : 8, collapsed ? 6 : 4)
                .width(Length.percent(100)),
            SurfaceRole.sidebar, false);
        chinH = estimateWidgetHeight(chin);
        if (chinH < 1f)
            chinH = collapsed ? 84f : 78f;
        body ~= Container().height(chinH).width(Length.percent(100));
    }

    auto scrollBody = VStack(body)
        .spacing(3)
        .paddingXY(collapsed ? 0 : 8, 4)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);

    auto scroll = ScrollView(scrollBody)
        .anchorId(scrollAnchor)
        .middleClickScroll(true)
        .clipContent(true)
        .flexGrow(1)
        .minHeight(0)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);
    if (collapsed)
        scroll = scroll.hideScrollbar(true);
    if (footer.length)
        scroll = scrollEdgeFadeAbove(scroll, chin.id);

    Widget[] shellKids;
    shellKids ~= topKids;
    shellKids ~= scroll;
    if (footer.length)
        shellKids ~= chin;

    auto shell = VStack(shellKids)
        .spacing(4)
        .paddingXY(0, 8)
        .width(collapsed ? collapsedWidth : expandedWidth)
        .height(Length.percent(100))
        .clipContent(true)
        .alignItems(AlignItems.Stretch);
    if (footer.length)
        shell = shell.overlayLastChild(true);

    return hintSurface(shell, SurfaceRole.sidebar, false);
}

private float estimateWidgetHeight(Widget w) @trusted
{
    if (!w.id.valid)
        return 0f;
    return estimateNodeHeight(*w.store, w.id);
}

private float estimateNodeHeight(ref NodeStore store, NodeId id) @trusted
{
    import std.math : isNaN;
    if (!id.valid)
        return 0f;
    ref Node n = store[id];
    const explicitH = n.height.resolve(0);
    if (!isNaN(explicitH) && n.height.kind != Length.Kind.Percent)
        return explicitH + n.marginTop + n.marginBottom;
    float sum = n.padY * 2f;
    size_t count;
    for (auto c = n.firstChild; c.valid; c = store[c].nextSibling)
    {
        if (count)
            sum += n.spacing;
        sum += estimateNodeHeight(store, c);
        count++;
    }
    return sum + n.marginTop + n.marginBottom;
}

private ClickHandler wrapDismiss(ClickHandler inner, ClickHandler dismiss) @trusted
{
    return () @trusted {
        if (dismiss !is null)
            dismiss();
        if (inner !is null)
            inner();
    };
}

/// Build the anchored hover-flyout content for a collapsed `CollapsibleSidebar` rail icon.
Widget buildSidebarHoverFlyout(const(SidebarEntry)[] entries, string flyoutId,
    ClickHandler onDismiss) @trusted
{
    if (flyoutId == "item:__toggle__")
    {
        return HStack(Label("Expand sidebar", LabelStyle.body).margin(0))
            .paddingXY(10, 6).height(Length.percent(100)).alignItems(AlignItems.Center);
    }
    if (flyoutId.startsWith("item:"))
    {
        const targetId = flyoutId["item:".length .. $];
        foreach (ref e; entries)
        {
            if (e.kind == SidebarEntryKind.item && e.item_.id == targetId)
            {
                Widget[] kids = [Label(e.item_.label, LabelStyle.body).margin(0)];
                if (e.item_.badgeText.length)
                    kids ~= Badge(e.item_.badgeText, BadgeVariant.secondary);
                return HStack(kids)
                    .spacing(6).paddingXY(10, 6).height(Length.percent(100))
                    .alignItems(AlignItems.Center);
            }
        }
    }
    else if (flyoutId.startsWith("group:"))
    {
        const targetId = flyoutId["group:".length .. $];
        foreach (ref e; entries)
        {
            if (e.kind == SidebarEntryKind.group && e.group_.id == targetId)
            {
                Widget[] rows;
                if (!e.group_.items.length)
                    rows ~= Label(e.group_.emptyText, LabelStyle.secondary).paddingXY(8, 4);
                else
                {
                    foreach (ref it; e.group_.items)
                    {
                        rows ~= NavRow(it.icon, it.label, it.selected,
                            wrapDismiss(it.onClick, onDismiss), it.focusKey, null, it.badgeText);
                    }
                }
                Widget[] kids = [
                    Label(e.group_.title, LabelStyle.headline)
                        .margin(0)
                        .paddingXY(6, 4)
                        .width(Length.percent(100)),
                    Separator(false),
                    ScrollView(
                        VStack(rows).spacing(2).width(Length.percent(100)).alignItems(AlignItems.Stretch)
                    )
                        .anchorId("flyout:" ~ targetId)
                        .middleClickScroll(true)
                        .clipContent(true)
                        .flexGrow(1)
                        .width(Length.percent(100))
                        .alignItems(AlignItems.Stretch)
                ];
                return VStack(kids)
                    .spacing(2)
                    .width(Length.percent(100))
                    .height(Length.percent(100))
                    .alignItems(AlignItems.Stretch);
            }
        }
    }
    return Container().width(1).height(1);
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

        // 5. Verify hovering unselected NavRow paints hoverBackground distinct from sidebarBackground
        {
            import dui.theme : ThemeMode;
            foreach (mode; [ThemeMode.light, ThemeMode.dark])
            {
                State!size_t hoverActive = State!size_t(0);
                DuiApp hoverApp;
                hoverApp.theme.reset(mode);
                hoverApp.bind(hoverActive);
                hoverApp.init((ref UiBuilder ui) {
                    return Sidebar(["Home", "Tools", "Environments", "Storage"], hoverActive, 220f);
                }, new SoftwareBackend(220, 400));
                hoverApp.dew.resize(220, 400);
                hoverApp.frame();
                const cols = hoverApp.theme.current.colors;
                const int dr = cast(int) abs(cast(int) cols.hoverBackground.r - cast(int) cols.sidebarBackground.r);
                const int dg = cast(int) abs(cast(int) cols.hoverBackground.g - cast(int) cols.sidebarBackground.g);
                const int db = cast(int) abs(cast(int) cols.hoverBackground.b - cast(int) cols.sidebarBackground.b);
                const int maxDiff = dr > dg ? (dr > db ? dr : db) : (dg > db ? dg : db);
                assert(maxDiff >= 10);

                auto rows = collectClickableRows(hoverApp.dew.ui.store);
                assert(rows.length == 4);
                hoverApp.pointer(mouseMove(rows[1].cx, rows[1].cy));
                hoverApp.requestRebuild();
                hoverApp.frame();
                assert(hoverApp.hoveredNode.valid);
                bool sawHoverFill = false;
                foreach (ref cmd; hoverApp.dew.list.cmds)
                    if (cmd.op == DrawOp.FillRoundedRect && cmd.color == cols.hoverBackground)
                        sawHoverFill = true;
                assert(sawHoverFill);

                hoverApp.clearHover();
                hoverApp.frame();
                bool sawHoverAfterClear = false;
                foreach (ref cmd; hoverApp.dew.list.cmds)
                    if (cmd.op == DrawOp.FillRoundedRect && cmd.color == cols.hoverBackground)
                        sawHoverAfterClear = true;
                assert(!sawHoverAfterClear);
            }
        }

        // 6. CollapsibleSidebar NavRow hover survives a rebuild while the pointer stays put.
        {
            import dui.app : DuiApp;
            import dew.backend.software : SoftwareBackend;
            import dui.theme : ThemeMode;
            ClickHandler noop = () @safe {};
            SidebarActionItem[] railItems = [
                SidebarActionItem("home", null, "Home", "", true, noop, "nav.home"),
                SidebarActionItem("tools", null, "Tools", "", false, noop, "nav.tools"),
            ];
            SidebarEntry[] entries = [
                SidebarEntry.item(railItems[0]),
                SidebarEntry.item(railItems[1]),
            ];
            DuiApp railApp;
            railApp.theme.reset(ThemeMode.light);
            railApp.init((ref UiBuilder ui) {
                return CollapsibleSidebar(entries, false, null, 224f, 56f, null, null, "test.sidebar.scroll");
            }, new SoftwareBackend(224, 400));
            railApp.dew.resize(224, 400);
            railApp.frame();
            const cols = railApp.theme.current.colors;
            float hx = 40f, hy = 80f;
            bool foundTools;
            foreach (ref n; railApp.dew.ui.store.nodes)
            {
                if (n.onClick !is null && n.h >= 24f && n.h <= 40f && n.w >= 120f)
                {
                    hx = n.x + n.w * 0.5f;
                    hy = n.y + n.h * 0.5f;
                    foundTools = true;
                }
            }
            assert(foundTools);
            railApp.pointer(mouseMove(hx, hy));
            railApp.requestRebuild();
            railApp.frame();
            assert(railApp.hoveredNode.valid);
            bool sawRailHover = false;
            foreach (ref cmd; railApp.dew.list.cmds)
                if (cmd.op == DrawOp.FillRoundedRect && cmd.color == cols.hoverBackground)
                    sawRailHover = true;
            assert(sawRailHover);
        }

        // 6b. Host can omit the built-in collapse toggle and place it in the top bar.
        {
            import dui.app : DuiApp;
            import dew.backend.software : SoftwareBackend;
            import dew.probe : findNodeByAnchor;
            import dui.theme : ThemeMode;
            ClickHandler noop = () @safe {};
            SidebarEntry[] entries = [
                SidebarEntry.item(SidebarActionItem("home", null, "Home", "", true, noop, "nav.home")),
            ];
            DuiApp sideApp;
            sideApp.theme.reset(ThemeMode.light);
            sideApp.init((ref UiBuilder ui) {
                return CollapsibleSidebar(entries, false, noop, 224f, 56f, null, null, "test.sidebar.scroll", false);
            }, new SoftwareBackend(224, 400));
            sideApp.dew.resize(224, 400);
            sideApp.frame();
            assert(!findNodeByAnchor(sideApp.dew.ui.store, sideApp.dew.root, "nav:toggle-collapse").valid);
        }

        // 7. Compact rail chin overlays scrolling icons and hides the scrollbar.
        {
            import dui.app : DuiApp;
            import dew.backend.software : SoftwareBackend;
            import dui.theme : ThemeMode;
            ClickHandler noop = () @safe {};
            SidebarEntry[] many;
            foreach (i; 0 .. 16)
            {
                many ~= SidebarEntry.item(SidebarActionItem(
                    "item", null, "Item", "", false, noop, "nav.item"));
            }
            DuiApp chinApp;
            chinApp.theme.reset(ThemeMode.dark);
            chinApp.init((ref UiBuilder ui) {
                // Footer widgets must be built in this frame. Node ids from an
                // earlier builder are stale after the store resets.
                Widget[] footer = [
                    Container().height(36).width(36),
                    Container().height(36).width(36),
                ];
                return CollapsibleSidebar(many, true, null, 224f, 56f, null, footer, "test.chin.scroll");
            }, new SoftwareBackend(56, 220));
            chinApp.dew.resize(56, 220);
            chinApp.frame();
            NodeId scrollId;
            NodeId chinId;
            foreach (i, ref n; chinApp.dew.ui.store.nodes)
            {
                if (n.kind == NodeKind.ScrollView)
                    scrollId = NodeId(cast(uint) i);
            }
            assert(scrollId.valid);
            assert(chinApp.dew.ui.store[scrollId].hideScrollbar);
            auto root = chinApp.dew.root;
            chinId = chinApp.dew.ui.store[root].firstChild;
            while (chinApp.dew.ui.store[chinId].nextSibling.valid)
                chinId = chinApp.dew.ui.store[chinId].nextSibling;
            assert(chinId.valid);
            const scrollBottom = chinApp.dew.ui.store[scrollId].y + chinApp.dew.ui.store[scrollId].h;
            assert(scrollBottom > chinApp.dew.ui.store[chinId].y + 1f);
            bool sawBar = false;
            foreach (ref cmd; chinApp.dew.list.cmds)
                if (cmd.op == DrawOp.FillRoundedRect && cmd.w <= 10f && cmd.h >= 24f
                    && cmd.x > 40f)
                    sawBar = true;
            assert(!sawBar);
            bool sawFade = false;
            const chinTop = chinApp.dew.ui.store[chinId].y;
            foreach (ref cmd; chinApp.dew.list.cmds)
            {
                if (cmd.hasGradient && cmd.y < chinTop && cmd.y + cmd.h >= chinTop - 1f
                    && cmd.y + cmd.h <= chinTop + 1f)
                    sawFade = true;
            }
            assert(sawFade);
        }

        // 8. Compact selected rail icons paint the accent under the icon, not on the left.
        {
            import dui.app : DuiApp;
            import dew.backend.software : SoftwareBackend;
            import dui.theme : ThemeMode;
            ClickHandler noop = () @safe {};
            SidebarEntry[] entries = [
                SidebarEntry.item(SidebarActionItem("home", null, "Home", "", true, noop, "nav.home")),
                SidebarEntry.item(SidebarActionItem("tools", null, "Tools", "", false, noop, "nav.tools")),
            ];
            DuiApp markApp;
            markApp.theme.reset(ThemeMode.dark);
            markApp.init((ref UiBuilder ui) {
                return CollapsibleSidebar(entries, true, null, 224f, 56f, null, null, "test.mark.scroll");
            }, new SoftwareBackend(56, 220));
            markApp.dew.resize(56, 220);
            markApp.frame();

            bool sawLeftPill;
            bool sawUnderMark;
            foreach (ref cmd; markApp.dew.list.cmds)
            {
                if (cmd.op != DrawOp.FillRoundedRect)
                    continue;
                if (cmd.w == 3f && cmd.h >= 20f)
                    sawLeftPill = true;
                if (cmd.h == 3f && cmd.w >= 10f && cmd.w <= 18f)
                    sawUnderMark = true;
            }
            assert(!sawLeftPill);
            assert(sawUnderMark);
        }
    }
}
