/// Data collection views: `ListView`, `ListBox`, `ListBoxSurface`, `DataTable`, and `TreeView`.
module dui.display.collection;

import dew;
import dui.controls.button : StyledButton;
import dui.display.text : Label;
import dui.icons_lucide : lucideChevronDown, lucideChevronRight;
import dui.layout.stack : Separator;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max, min;

private ClickHandler makeSelectHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted { *statePtr = idx; };
}

/// Selectable vertical list of items (replaces `ListWidget`).
Widget ListView(const(char)[][] items, ref State!size_t selectedIndex, float rowHeight = 28) @trusted
{
    Widget[] rows;
    rows.reserve(items.length);
    auto ptr = &selectedIndex;
    foreach (idx, item; items)
    {
        const selected = selectedIndex.value == idx;
        auto btn = StyledButton(item, ButtonVariant.plain, makeSelectHandler(ptr, idx), false, selected)
            .width(Length.percent(100))
            .height(rowHeight);
        rows ~= btn;
    }
    return hintSurface(
        VStack(rows).spacing(2).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);
}

/// Qt/shadcn-style data table with column headers and selectable rows.
Widget DataTable(const(char)[][] columns, const(char)[][][] rows, ref State!size_t selectedRow) @trusted
{
    Widget[] tableRows;
    tableRows.reserve(rows.length + 2);
    auto ptr = &selectedRow;

    Widget[] headerCells;
    headerCells.reserve(columns.length);
    foreach (col; columns)
        headerCells ~= Label(col, LabelStyle.headline).flexGrow(1);
    tableRows ~= hintSurface(
        HStack(headerCells).spacing(8).paddingXY(10, 6).width(Length.percent(100)).height(32).alignItems(AlignItems.Center),
        SurfaceRole.muted);
    tableRows ~= Separator(false);

    foreach (rIdx, row; rows)
    {
        const selected = selectedRow.value == rIdx;
        Widget[] cells;
        cells.reserve(row.length);
        foreach (cell; row)
            cells ~= Label(cell, LabelStyle.body).flexGrow(1);
        auto rowBox = HStack(cells)
            .spacing(8)
            .paddingXY(10, 6)
            .width(Length.percent(100))
            .height(32)
            .alignItems(AlignItems.Center)
            .onClick(makeSelectHandler(ptr, rIdx));
        tableRows ~= hintSurface(rowBox, selected ? SurfaceRole.listRowSelected : SurfaceRole.listRow);
    }

    return hintSurface(
        VStack(tableRows).spacing(2).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);
}

/// Inner background style for a list box of selectable items.
enum ListBoxStyle : ubyte
{
    /// Legacy look: same `SurfaceRole.card` surface as the surrounding card (can blend in).
    blend,
    /// Hard-coded colors chosen to match the light and dark themes.
    themeHardcoded,
    /// Derived at compile time from the theme tokens (CTFE).
    themeDerivedCompileTime,
    /// Derived at runtime by blending the container color toward the label color (transparency math).
    themeBlendedRuntime,
}

private ColorRgba opaque(ColorRgba c) @safe @nogc pure nothrow
{
    return ColorRgba(c.r, c.g, c.b, 255);
}

/// Source-over compositing of `top` (using its alpha) onto opaque `base`.
ColorRgba blendOver(ColorRgba base, ColorRgba top) @safe @nogc pure nothrow
{
    const a = top.a / 255f;
    ubyte ch(ubyte b, ubyte t)
    {
        const v = t * a + b * (1f - a);
        return cast(ubyte)(v + 0.5f);
    }
    return ColorRgba(ch(base.r, top.r), ch(base.g, top.g), ch(base.b, top.b), 255);
}

/// Hard-coded list-box inner colors matched to the theme palettes.
ColorRgba listBoxHardcodedColor(ThemeMode mode) @safe @nogc pure nothrow
{
    return mode == ThemeMode.dark ? ColorRgba.rgb(17, 17, 21) : ColorRgba.rgb(244, 244, 248);
}

/// Compile-time derivation: grouped background pushed slightly toward the window background.
template listBoxDerivedColor(ThemeMode mode)
{
    private ThemeTokens tokensAtCompileTime()
    {
        return mode == ThemeMode.dark ? Theme.dark().tokens : Theme.light().tokens;
    }
    enum ColorRgba listBoxDerivedColor = blendOver(tokensAtCompileTime().colors.groupedBackground,
        ColorRgba(tokensAtCompileTime().colors.windowBackground.r,
            tokensAtCompileTime().colors.windowBackground.g,
            tokensAtCompileTime().colors.windowBackground.b, 140));
}

/// Runtime derivation from the live theme tokens (tracks theme transitions).
ColorRgba listBoxRuntimeColor(const ref ThemeColors c) @safe @nogc pure nothrow
{
    return blendOver(c.cardBackground, ColorRgba(c.label.r, c.label.g, c.label.b, 16));
}

/// Resolve the inner background for `style`. `mode` selects the palette for the static styles.
ColorRgba listBoxInnerColor(ListBoxStyle style, ThemeMode mode, const ref ThemeColors c) @safe @nogc pure nothrow
{
    final switch (style)
    {
    case ListBoxStyle.blend:
        return c.cardBackground;
    case ListBoxStyle.themeHardcoded:
        return listBoxHardcodedColor(mode);
    case ListBoxStyle.themeDerivedCompileTime:
        return mode == ThemeMode.dark
            ? listBoxDerivedColor!(ThemeMode.dark)
            : listBoxDerivedColor!(ThemeMode.light);
    case ListBoxStyle.themeBlendedRuntime:
        return listBoxRuntimeColor(c);
    }
}

/// Selectable list box with an explicit inner style. Default keeps the legacy blended look.
Widget ListBox(const(char)[][] items, ref State!size_t selectedIndex,
    ListBoxStyle style = ListBoxStyle.blend, float rowHeight = 28) @trusted
{
    Widget[] rows;
    rows.reserve(items.length);
    auto ptr = &selectedIndex;
    foreach (idx, item; items)
    {
        const selected = selectedIndex.value == idx;
        rows ~= StyledButton(item, ButtonVariant.plain, makeListPick(ptr, idx), false, selected)
            .width(Length.percent(100))
            .height(rowHeight);
    }
    auto box = VStack(rows).spacing(2).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    if (style == ListBoxStyle.blend)
        return hintSurface(box, SurfaceRole.card, true);
    const st = style;
    box = hintCustomPaint(box, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        // Static styles need the palette; infer it from the window background luminance.
        const mode = tokens.colors.windowBackground.r < 128 ? ThemeMode.dark : ThemeMode.light;
        const r = tokens.metrics.radiusGroup;
        list.fillRoundedRect(x, y, w, h, r, listBoxInnerColor(st, mode, tokens.colors));
        list.strokeRect(x, y, w, h, tokens.colors.cardBorder, 1f, r);
    });
    return box;
}

/// Frame any content (icon rows, custom rows) in a list box with an explicit
/// inner style, so the list stands apart from the card that holds it.
/// Unlike `ListBox`, the caller builds the rows.
Widget ListBoxSurface(Widget content, ListBoxStyle style = ListBoxStyle.themeBlendedRuntime,
    float padding = 6, float radius = 8) @trusted
{
    auto box = VStack(content).padding(padding).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    if (style == ListBoxStyle.blend)
        return hintSurface(box, SurfaceRole.card, true, radius);
    const st = style;
    const rad = radius;
    box = hintCustomPaint(box, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        const mode = tokens.colors.windowBackground.r < 128 ? ThemeMode.dark : ThemeMode.light;
        list.fillRoundedRect(x, y, w, h, rad, listBoxInnerColor(st, mode, tokens.colors));
        list.strokeRect(x, y, w, h, tokens.colors.cardBorder, 1f, rad);
    });
    return box;
}


private ClickHandler makeListPick(State!size_t* ptr, size_t idx) @trusted
{
    return () @trusted { *ptr = idx; };
}

/// One node in an expandable navigation tree (e.g. owner > repo > worktree).
struct TreeNode
{
    string id;
    string label;
    const(IconGlyph)* icon;
    string badge;
    TreeNode[] children;
}

/// Flattened visible row produced by `flattenTree`.
struct TreeRow
{
    string id;
    string label;
    int depth;
    bool hasChildren;
    bool expanded;
    const(IconGlyph)* icon;
    string badge;
}

/// Flatten `roots` depth-first, including a node's children only when `isExpanded(node.id)` returns true.
TreeRow[] flattenTree(const(TreeNode)[] roots, scope bool delegate(string id) @safe isExpanded) @safe
{
    TreeRow[] rows;

    void visit(const(TreeNode)[] nodes, int depth) @safe
    {
        foreach (ref node; nodes)
        {
            const hasChildren = node.children.length > 0;
            const expanded = hasChildren && isExpanded !is null && isExpanded(node.id);
            rows ~= TreeRow(node.id, node.label, depth, hasChildren, expanded, node.icon, node.badge);
            if (expanded)
                visit(node.children, depth + 1);
        }
    }

    visit(roots, 0);
    return rows;
}

/// Return the visible row IDs in display order.
string[] visibleTreeIds(const(TreeRow)[] rows) @safe
{
    string[] ids;
    ids.reserve(rows.length);
    foreach (ref row; rows)
        ids ~= row.id;
    return ids;
}

/// Convenience overload returning visible IDs directly from `roots` and `isExpanded`.
string[] visibleTreeIds(const(TreeNode)[] roots, scope bool delegate(string id) @safe isExpanded) @safe
{
    return visibleTreeIds(flattenTree(roots, isExpanded));
}

/// Keyboard up/down navigation helper: moves from `currentId` by `delta`, clamped to `[0, rows.length - 1]`.
/// Returns `currentId` if `rows` is empty or `currentId` is not found.
string neighbourTreeId(const(TreeRow)[] rows, string currentId, int delta) @safe pure nothrow @nogc
{
    if (!rows.length)
        return currentId;
    size_t idx = rows.length;
    foreach (i, ref row; rows)
    {
        if (row.id == currentId)
        {
            idx = i;
            break;
        }
    }
    if (idx == rows.length)
        return currentId;
    ptrdiff_t target = cast(ptrdiff_t) idx + cast(ptrdiff_t) delta;
    if (target < 0)
        target = 0;
    const ptrdiff_t maxIdx = cast(ptrdiff_t) rows.length - 1;
    if (target > maxIdx)
        target = maxIdx;
    return rows[cast(size_t) target].id;
}

private ClickHandler makeTreeIdHandler(void delegate(string) @safe cb, string id) @safe
{
    return () @safe {
        if (cb !is null)
            cb(id);
    };
}

/// Render an expandable tree view with 14px indentation per depth level, chevrons for branch nodes,
/// optional icons, single-line clipped labels, and optional right-aligned badges.
/// The caller owns expansion and selection state and triggers rebuilds from `onToggle` / `onSelect`.
Widget TreeView(const(TreeNode)[] roots, string selectedId,
    bool delegate(string) @safe isExpanded,
    void delegate(string) @safe onToggle,
    void delegate(string) @safe onSelect,
    float rowHeight = 28f) @trusted
{
    const rows = flattenTree(roots, isExpanded);
    if (!rows.length)
        return VStack().spacing(2).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    Widget[] rowWidgets;
    rowWidgets.reserve(rows.length);

    foreach (ref row; rows)
    {
        const selected = row.id == selectedId;
        Widget[] cells;

        // Always emit the indent box (width 0 at depth 0) so each depth shifts by exactly 14px.
        cells ~= Container().width(row.depth > 0 ? row.depth * 14f : 0f).height(1);

        if (row.hasChildren)
        {
            auto chevIcon = Icon(row.expanded ? lucideChevronDown() : lucideChevronRight(), 12)
                .width(12)
                .height(12);
            auto chevBtn = HStack(chevIcon)
                .width(18)
                .height(18)
                .alignItems(AlignItems.Center)
                .justifyContent(JustifyContent.Center)
                .focusable(true)
                .cursor(CursorShape.Pointer);
            if (onToggle !is null)
                chevBtn = chevBtn.onClick(makeTreeIdHandler(onToggle, row.id));
            cells ~= hintSurface(chevBtn, SurfaceRole.listRow, false, 4f);
        }
        else
        {
            cells ~= Container().width(18).height(18);
        }

        if (row.icon !is null)
            cells ~= Icon(row.icon, 14).width(14).height(14);

        cells ~= Label(row.label, LabelStyle.body)
            .wrap(false)
            .flexGrow(1)
            .minWidth(0)
            .clipContent(true);

        if (row.badge.length)
        {
            auto badgeLbl = hintSurface(Label(row.badge, LabelStyle.caption).wrap(false), SurfaceRole.badge);
            cells ~= hintSurface(
                HStack(badgeLbl).paddingXY(6, 2).alignItems(AlignItems.Center),
                SurfaceRole.badge, false, 8f);
        }

        auto rowBox = HStack(cells)
            .spacing(4)
            .paddingXY(6, 0)
            .width(Length.percent(100))
            .height(rowHeight)
            .alignItems(AlignItems.Center)
            .clipContent(true)
            .focusable(true)
            .cursor(CursorShape.Pointer);
        if (onSelect !is null)
            rowBox = rowBox.onClick(makeTreeIdHandler(onSelect, row.id));
        rowWidgets ~= hintSurface(rowBox, selected ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 6f);
    }

    return VStack(rowWidgets)
        .spacing(2)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

unittest
{
    const TreeNode[] tree = [
        TreeNode("owner-a", "dlang-supplemental", null, "2", [
            TreeNode("repo-dui", "dui", null, "1", [
                TreeNode("wt-wish", "agent/wish-components", null, null, null),
            ]),
            TreeNode("repo-dew", "dew", null, null, null),
        ]),
        TreeNode("owner-b", "dev-centr", null, null, [
            TreeNode("repo-rules", "agent-rules", null, null, null),
        ]),
    ];

    // Collapsed by default: only roots visible.
    const collapsed = flattenTree(tree, (string id) @safe => false);
    assert(collapsed.length == 2);
    assert(collapsed[0].id == "owner-a" && collapsed[0].depth == 0 && collapsed[0].hasChildren && !collapsed[0].expanded);
    assert(collapsed[1].id == "owner-b" && collapsed[1].depth == 0 && collapsed[1].hasChildren && !collapsed[1].expanded);
    assert(visibleTreeIds(collapsed) == ["owner-a", "owner-b"]);

    // Null delegate behaves like collapsed.
    const nullExp = flattenTree(tree, null);
    assert(nullExp.length == 2);

    // Expand owner-a and repo-dui: depth-first order with nested depths 0, 1, 2, 1, 0.
    const expanded = flattenTree(tree, (string id) @safe => id == "owner-a" || id == "repo-dui");
    assert(expanded.length == 5);
    assert(visibleTreeIds(tree, (string id) @safe => id == "owner-a" || id == "repo-dui") ==
        ["owner-a", "repo-dui", "wt-wish", "repo-dew", "owner-b"]);
    assert(expanded[0].depth == 0 && expanded[0].hasChildren && expanded[0].expanded);
    assert(expanded[1].depth == 1 && expanded[1].hasChildren && expanded[1].expanded);
    assert(expanded[2].depth == 2 && !expanded[2].hasChildren && !expanded[2].expanded);
    assert(expanded[3].depth == 1 && !expanded[3].hasChildren && !expanded[3].expanded);
    assert(expanded[4].depth == 0 && expanded[4].hasChildren && !expanded[4].expanded);

    // neighbourTreeId navigation and clamping.
    assert(neighbourTreeId(expanded, "owner-a", 1) == "repo-dui");
    assert(neighbourTreeId(expanded, "owner-a", -1) == "owner-a");
    assert(neighbourTreeId(expanded, "owner-a", -5) == "owner-a");
    assert(neighbourTreeId(expanded, "wt-wish", 1) == "repo-dew");
    assert(neighbourTreeId(expanded, "wt-wish", -1) == "repo-dui");
    assert(neighbourTreeId(expanded, "repo-dew", 5) == "owner-b");
    assert(neighbourTreeId(expanded, "owner-b", 1) == "owner-b");
    assert(neighbourTreeId(expanded, "missing", 1) == "missing");
    assert(neighbourTreeId(null, "owner-a", 1) == "owner-a");
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;
    import dui.icons_lucide : lucideFileText, lucideFolder;

    const TreeNode[] tree = [
        TreeNode("owner-a", "dlang-supplemental", lucideFolder(), "2", [
            TreeNode("repo-dui", "dui", lucideFileText(), "active", null),
        ]),
        TreeNode("owner-b", "dev-centr", lucideFolder(), null, [
            TreeNode("repo-rules", "agent-rules", lucideFileText(), null, null),
        ]),
    ];

    bool ownerAOpen = true;
    string selectedId = "repo-dui";
    string lastToggled;
    string lastSelected;

    DuiApp app;
    app.init((ref UiBuilder ui) @trusted {
        return TreeView(
            tree,
            selectedId,
            (string id) @safe => id == "owner-a" && ownerAOpen,
            (string id) @safe { lastToggled = id; },
            (string id) @safe { lastSelected = id; }
        );
    }, new SoftwareBackend(360, 260));

    app.dew.resize(360, 260);
    app.frame();
    assert(app.dew.list.cmds.length > 0);

    bool sawSelected;
    bool sawUnselected;
    foreach (i, ref n; app.dew.ui.store.nodes)
    {
        const h = app.paintHints.lookup(NodeId(cast(uint) i));
        if (h.surfaceRole == SurfaceRole.listRowSelected)
            sawSelected = true;
        else if (h.surfaceRole == SurfaceRole.listRow)
            sawUnselected = true;
    }
    assert(sawSelected);
    assert(sawUnselected);

    // Tap the "dev-centr" row (third visible row) -> calls onSelect("owner-b").
    float rx, ry, rw, rh;
    bool foundRow;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Text && n.text == "dev-centr")
        {
            rx = n.x;
            ry = n.y;
            rw = n.w;
            rh = n.h;
            foundRow = true;
            break;
        }
    }
    assert(foundRow);
    assert(app.tap(rx + rw * 0.5f, ry + rh * 0.5f));
    assert(lastSelected == "owner-b");

    // Tap the chevron button on the first row ("owner-a") -> calls onToggle("owner-a").
    float cx, cy, cw, ch;
    bool foundChev;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.HStack && n.w == 18 && n.h == 18 && n.onClick !is null)
        {
            cx = n.x;
            cy = n.y;
            cw = n.w;
            ch = n.h;
            foundChev = true;
            break;
        }
    }
    assert(foundChev);
    assert(app.tap(cx + cw * 0.5f, cy + ch * 0.5f));
    assert(lastToggled == "owner-a");
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;

    State!size_t selectedRow = State!size_t(0);
    DuiApp app;
    app.bind(selectedRow);
    app.init((ref UiBuilder ui) {
        return DataTable(
            ["Name", "Status"],
            [["dew", "0.1.9"], ["dui", "0.2.0"]],
            selectedRow
        );
    }, new SoftwareBackend(400, 200));

    app.dew.resize(400, 200);
    app.frame();
    assert(app.dew.list.cmds.length > 0);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;

    static assert(listBoxDerivedColor!(ThemeMode.dark).a == 255);
    static assert(listBoxDerivedColor!(ThemeMode.light) != listBoxDerivedColor!(ThemeMode.dark));
    auto light = Theme.light().tokens.colors;
    auto dark = Theme.dark().tokens.colors;
    foreach (st; [ListBoxStyle.themeHardcoded, ListBoxStyle.themeDerivedCompileTime, ListBoxStyle.themeBlendedRuntime])
    {
        assert(listBoxInnerColor(st, ThemeMode.dark, dark) != dark.cardBackground);
        assert(listBoxInnerColor(st, ThemeMode.light, light) != light.cardBackground);
    }
    const g = blendOver(ColorRgba.rgb(255, 255, 255), ColorRgba(0, 0, 0, 128));
    assert(g.r > 120 && g.r < 135);

    State!size_t sel = State!size_t(1);
    foreach (st; [ListBoxStyle.blend, ListBoxStyle.themeHardcoded, ListBoxStyle.themeDerivedCompileTime, ListBoxStyle.themeBlendedRuntime])
    {
        DuiApp app;
        const s = st;
        app.init((ref UiBuilder ui) => VStack(
            ListBox(["Windows", "Linux", "macOS"], sel, s)
        ).spacing(4).padding(12).width(300), new SoftwareBackend(320, 240));
        app.theme.reset(ThemeMode.dark);
        app.frame();
        assert(app.dew.list.cmds.length > 0);
    }
}
