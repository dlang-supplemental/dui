/// Desktop & solid-ui-inspired component library built on `dew` + `dui.theme`.
module dui.components;

import dew;
import dew.layout : measureText;
import dui.anim;
import dui.reveal;
import dui.controls : RadioButton;
import dui.icons_lucide;
import dui.state;
import dui.theme;
import dui.theme_paint;
import dui.editor;
import dui.forms : boundTextField;
import dui.text_edit : TextEditState;
import std.math : ceil;

private ClickHandler makeSelectHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted { *statePtr = idx; };
}

private ClickHandler makeComboSelectHandler(State!size_t* statePtr, State!bool* openPtr, size_t idx) @trusted
{
    return () @trusted {
        *statePtr = idx;
        *openPtr = false;
    };
}

private ClickHandler makeAccordionToggleHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted {
        *statePtr = ((*statePtr).value == idx) ? size_t.max : idx;
    };
}

private ClickHandler makeBreadcrumbHandler(void delegate(size_t) @safe cb, size_t idx) @safe
{
    return () @safe {
        if (cb !is null)
            cb(idx);
    };
}

private ClickHandler makeMenuItemHandler(State!bool* openPtr, ClickHandler cb) @trusted
{
    return () @trusted {
        *openPtr = false;
        if (cb !is null)
            cb();
    };
}

// ---------------------------------------------------------------------------
// Typography & Buttons
// ---------------------------------------------------------------------------

/// Styled text label using `LabelStyle` tokens.
Widget Label(const(char)[] text, LabelStyle style = LabelStyle.body) @safe
{
    float size = 13;
    bool isBold = false;
    final switch (style)
    {
    case LabelStyle.largeTitle:
        size = 24;
        isBold = true;
        break;
    case LabelStyle.title1:
        size = 20;
        isBold = true;
        break;
    case LabelStyle.title2:
        size = 16;
        isBold = true;
        break;
    case LabelStyle.title3:
        size = 14;
        isBold = true;
        break;
    case LabelStyle.headline:
        size = 13;
        isBold = true;
        break;
    case LabelStyle.body:
        size = 13;
        break;
    case LabelStyle.secondary:
        size = 12;
        break;
    case LabelStyle.tertiary:
        size = 11;
        break;
    case LabelStyle.caption:
        size = 10;
        break;
    }
    return hintLabel(Text(text).fontSize(size).bold(isBold), style);
}

/// Button with explicit `ButtonVariant` (`accent`, `secondary`, `destructive`, `plain`, `bordered`, `segmented`, `link`).
Widget StyledButton(const(char)[] label, ButtonVariant variant = ButtonVariant.accent,
    ClickHandler onClick = null, bool disabled = false, bool selected = false) @safe
{
    const isBold = variant == ButtonVariant.accent || variant == ButtonVariant.destructive || selected;
    const minW = ceil(measureText(label, 13, isBold)) + 24 + 6;
    auto w = Button(label)
        .fontSize(13)
        .bold(isBold)
        .paddingXY(12, 6)
        .height(32)
        .minWidth(minW)
        .focusable(!disabled)
        .touchFriendly(!disabled);
    if (!disabled && onClick !is null)
        w = w.onClick(onClick);
    return hintButton(w, variant, disabled, selected);
}

/// Compact square icon/glyph button (toolbar, close, overflow actions).
Widget IconButton(const(char)[] glyph, ClickHandler onClick = null,
    ButtonVariant variant = ButtonVariant.plain, bool disabled = false,
    const(char)[] tooltip = null) @safe
{
    auto w = StyledButton(glyph, variant, onClick, disabled)
        .width(28)
        .minWidth(28)
        .height(28)
        .padding(4);
    w = hintCenteredText(w, true);
    return tooltip.length ? hintTooltip(w, tooltip) : w;
}

/// Inline vector icon widget (`dew.icon.IconGlyph`).
Widget VectorIcon(const(IconGlyph)* glyph, float size = 16, SurfaceRole role = SurfaceRole.none) @safe
{
    auto ic = Icon(glyph, size).width(size).height(size);
    return role == SurfaceRole.none ? ic : hintSurface(ic, role);
}

/// Clickable square vector icon button with theme-aware hover/pressed surface.
Widget VectorIconButton(const(IconGlyph)* glyph, ClickHandler onClick = null,
    ButtonVariant variant = ButtonVariant.plain, bool disabled = false,
    float boxSize = 30, float iconSz = 16, SurfaceRole hoverRole = SurfaceRole.listRow,
    const(char)[] tooltip = null) @safe
{
    const pad = (boxSize - iconSz) * 0.5f;
    auto ic = Icon(glyph, iconSz).width(iconSz).height(iconSz);
    if (disabled)
        hintButton(ic, variant, true);
    auto box = HStack(ic)
        .width(boxSize)
        .height(boxSize)
        .padding(pad > 0 ? pad : 0)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center);
    if (!disabled)
    {
        box = box.focusable(true).touchFriendly(true);
        if (onClick !is null)
            box = box.onClick(onClick);
    }
    SurfaceRole role = hoverRole;
    if (variant == ButtonVariant.accent)
        role = SurfaceRole.badgeAccent;
    else if (variant == ButtonVariant.bordered || variant == ButtonVariant.secondary)
        box = hintSurface(box, role, true, 6);
    else
        box = hintSurface(box, role, false, 6);
    return tooltip.length ? hintTooltip(box, tooltip) : box;
}

/// Clickable button pairing a vector icon and a text label (e.g. top-bar Feedback, Back).
Widget IconLabelButton(const(IconGlyph)* glyph, const(char)[] label, ClickHandler onClick = null,
    ButtonVariant variant = ButtonVariant.plain, bool disabled = false, float iconSz = 14) @safe
{
    auto lbl = Label(label, LabelStyle.secondary);
    if (variant == ButtonVariant.accent)
        lbl = hintSurface(lbl, SurfaceRole.badgeAccent);
    auto ic = Icon(glyph, iconSz).width(iconSz).height(iconSz);
    if (variant == ButtonVariant.accent)
        ic = hintSurface(ic, SurfaceRole.badgeAccent);
    const minW = ceil(measureText(label, 12, false)) + iconSz + 6 + 20 + 4;
    auto row = HStack(ic, lbl)
        .spacing(6)
        .paddingXY(10, 5)
        .height(28)
        .minWidth(minW)
        .alignItems(AlignItems.Center);
    if (!disabled)
    {
        row = row.focusable(true).touchFriendly(true);
        if (onClick !is null)
            row = row.onClick(onClick);
    }
    SurfaceRole role = SurfaceRole.listRow;
    bool border = false;
    if (variant == ButtonVariant.accent)
        role = SurfaceRole.badgeAccent;
    else if (variant == ButtonVariant.bordered || variant == ButtonVariant.secondary)
    {
        role = SurfaceRole.tabActive;
        border = true;
    }
    return hintSurface(row, role, border, 6);
}

/// Soft rounded `X` close/hide button modeled after Google Antigravity (0.1s ease-out transparent -> red fade on hover).
Widget SoftCloseButton(ClickHandler onClick, AnimationRegistry* anims = null,
    bool hovered = false, float boxSize = 28f, float iconSz = 14f, string animKey = "soft-close",
    const(char)[] tooltip = "Close") @safe
{
    float alpha = hovered ? 1.0f : 0.0f;
    if (anims !is null)
    {
        anims.animateTo(animKey, hovered ? 1.0f : 0.0f, 100f, 0.0f);
        alpha = anims.get(animKey, alpha);
    }
    const pad = (boxSize - iconSz) * 0.5f;
    auto ic = Icon(lucideX(), iconSz).width(iconSz).height(iconSz);
    auto box = HStack(ic)
        .width(boxSize)
        .height(boxSize)
        .padding(pad > 0 ? pad : 0)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center)
        .focusable(true)
        .touchFriendly(true)
        .cursor(CursorShape.Pointer);
    if (onClick !is null)
        box = box.onClick(onClick);
    auto w = hintSurface(box, SurfaceRole.windowCloseHover, false, 8f);
    w = hintHoverAlpha(w, alpha);
    return tooltip.length ? hintTooltip(w, tooltip) : w;
}

/// Icon button whose border/background stays hidden until hovered or active (e.g. Pin button).
Widget GhostIconButton(const(IconGlyph)* glyph, ClickHandler onClick, bool active = false,
    float boxSize = 28f, float iconSz = 15f, const(char)[] tooltip = null) @safe
{
    const pad = (boxSize - iconSz) * 0.5f;
    auto ic = Icon(glyph, iconSz).width(iconSz).height(iconSz);
    auto box = HStack(ic)
        .width(boxSize)
        .height(boxSize)
        .padding(pad > 0 ? pad : 0)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center)
        .focusable(true)
        .touchFriendly(true)
        .cursor(CursorShape.Pointer);
    if (onClick !is null)
        box = box.onClick(onClick);
    auto w = hintSurface(box, active ? SurfaceRole.listRowSelected : SurfaceRole.listRow, active, 6f);
    return tooltip.length ? hintTooltip(w, tooltip) : w;
}

/// Interactive text link (turns accent color and underlines on hover).
Widget Hyperlink(const(char)[] label, ClickHandler onClick,
    LabelStyle style = LabelStyle.tertiary, bool alwaysAccent = false) @safe
{
    float size = 11;
    if (style == LabelStyle.body)
        size = 13;
    else if (style == LabelStyle.secondary)
        size = 12;
    else if (style == LabelStyle.caption)
        size = 10;
    auto w = Button(label)
        .fontSize(size)
        .bold(false)
        .paddingXY(2, 2)
        .height(22)
        .focusable(true)
        .touchFriendly(true);
    if (onClick !is null)
        w = w.onClick(onClick);
    return hintButton(w, ButtonVariant.link, false, alwaysAccent);
}

// ---------------------------------------------------------------------------
// Layout & Shell Chrome
// ---------------------------------------------------------------------------

/// Horizontal or vertical 1px divider line.
Widget Separator(bool vertical = false) @safe
{
    auto w = vertical
        ? Container().width(1).height(Length.percent(100))
        : Container().width(Length.percent(100)).height(1);
    return hintSurface(w, SurfaceRole.divider);
}

/// Elevated card surface with crisp rounded border and comfortable breathing room.
Widget Card(Widget[] kids...) @safe
{
    return hintSurface(
        VStack(kids).spacing(10).padding(14).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);
}

/// Standard card title + optional muted subtitle header.
Widget CardHeader(const(char)[] title, const(char)[] subtitle = null) @safe
{
    if (subtitle.length)
        return VStack(
            Label(title, LabelStyle.title3),
            Label(subtitle, LabelStyle.secondary)
        ).spacing(2).alignItems(AlignItems.Stretch);
    return Label(title, LabelStyle.title3);
}

/// Standardized desktop chrome metrics (logical px) shared across DUI apps.
enum float StandardTopBarHeight = 44f;
enum float topBarHeightPx = StandardTopBarHeight;
enum float StandardStatusBarHeight = 28f;
enum float StandardControlHeight = 30f;

/// Icon-only light/dark theme switcher button using shared Lucide sun/moon glyphs.
/// Shows sun in dark mode (switch to light) and moon in light mode (switch to dark).
Widget ThemeToggleButton(bool isDark, ClickHandler onToggle,
    ButtonVariant variant = ButtonVariant.plain, float boxSize = StandardControlHeight,
    float iconSz = 16f, const(char)[] tooltip = null) @safe
{
    const autoTip = tooltip.length ? tooltip : (isDark ? "Switch to light theme" : "Switch to dark theme");
    return VectorIconButton(isDark ? lucideSun() : lucideMoon(), onToggle, variant, false, boxSize,
        iconSz, SurfaceRole.listRow, autoTip);
}

/// Rimless-ready window control callbacks.
struct WindowControlActions
{
    ClickHandler onMinimize;
    ClickHandler onMaximizeRestore;
    ClickHandler onClose;
    bool isMaximized;
    bool softClose;
    AnimationRegistry* anims;
    bool closeHovered;
    string closeAnimKey = "window-close";
    NodeId* closeNodeIdOut;
}

/// Reusable top title/action bar with an optional centered slot (e.g. `ModeThroggle`).
Widget WindowTitleBar(WindowChromeMode chromeMode, Widget[] leftKids, Widget[] centerKids,
    Widget[] rightKids, WindowControlActions winActions = WindowControlActions.init,
    float barHeight = StandardTopBarHeight) @safe
{
    Widget[] row;
    foreach (k; leftKids)
        row ~= k;
    row ~= Spacer().windowDragRegion(chromeMode == WindowChromeMode.rimless);
    if (centerKids.length)
    {
        foreach (k; centerKids)
            row ~= k;
        row ~= Spacer().windowDragRegion(chromeMode == WindowChromeMode.rimless);
    }
    foreach (k; rightKids)
        row ~= k;
    if (chromeMode == WindowChromeMode.rimless)
    {
        row ~= Container().width(6).height(1);
        row ~= VectorIconButton(&iconWinMinimize, winActions.onMinimize, ButtonVariant.plain,
            winActions.onMinimize is null, 32, 14, SurfaceRole.listRow, "Minimize")
            .hitTestRole(HitTestRole.minimizeButton);
        row ~= VectorIconButton(winActions.isMaximized ? &iconWinRestore : &iconWinMaximize,
            winActions.onMaximizeRestore, ButtonVariant.plain,
            winActions.onMaximizeRestore is null, 32, 14, SurfaceRole.listRow,
            winActions.isMaximized ? "Restore" : "Maximize")
            .hitTestRole(HitTestRole.maximizeButton);
        Widget closeBtn = winActions.softClose
            ? SoftCloseButton(winActions.onClose, winActions.anims, winActions.closeHovered,
                28f, 14f, winActions.closeAnimKey, "Close")
            : VectorIconButton(&iconWinClose, winActions.onClose, ButtonVariant.plain,
                winActions.onClose is null, 34, 14, SurfaceRole.windowCloseHover, "Close");
        closeBtn = closeBtn.hitTestRole(HitTestRole.closeButton);
        if (winActions.closeNodeIdOut !is null)
            *winActions.closeNodeIdOut = closeBtn.id;
        row ~= closeBtn;
    }
    return hintSurface(
        HStack(row)
            .spacing(6)
            .paddingXY(10, 6)
            .width(Length.percent(100))
            .height(barHeight)
            .alignItems(AlignItems.Center)
            .windowDragRegion(chromeMode == WindowChromeMode.rimless),
        SurfaceRole.titleBar, false);
}

/// Reusable top title/action bar working identically in `native_` and `rimless` chrome modes.
Widget WindowTitleBar(WindowChromeMode chromeMode, Widget[] leftKids, Widget[] rightKids,
    WindowControlActions winActions = WindowControlActions.init,
    float barHeight = StandardTopBarHeight) @safe
{
    return WindowTitleBar(chromeMode, leftKids, null, rightKids, winActions, barHeight);
}

/// Top desktop toolbar strip (`HorizontalLayout` + spacer + actions).
Widget Toolbar(Widget[] kids...) @safe
{
    return hintSurface(
        HStack(kids)
            .spacing(8)
            .padding(6)
            .width(Length.percent(100))
            .height(StandardTopBarHeight)
            .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, true);
}

/// Qt-style bottom status bar.
Widget StatusBar(Widget left, Widget right) @safe
{
    return hintSurface(
        HStack(left, Spacer(), right)
            .spacing(8)
            .padding(6)
            .width(Length.percent(100))
            .height(StandardStatusBarHeight)
            .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, true);
}

/// Navigation sidebar with stacked selectable items (defaults to 200px width).
Widget Sidebar(const(char)[][] items, ref State!size_t activeIndex, float sidebarWidth = 200) @trusted
{
    Widget[] rows;
    rows.reserve(items.length);
    auto ptr = &activeIndex;
    foreach (idx, item; items)
    {
        const isSelected = activeIndex.value == idx;
        rows ~= StyledButton(item, ButtonVariant.plain, makeSelectHandler(ptr, idx), false, isSelected)
            .width(Length.percent(100));
    }
    return hintSurface(
        VStack(rows)
            .spacing(4)
            .padding(8)
            .width(sidebarWidth)
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar, true);
}

/// Two-pane horizontal split view with a 1px divider.
Widget SplitView(Widget left, Widget right) @safe
{
    return HStack(
        left,
        Separator(true),
        Container(right).flexGrow(1).height(Length.percent(100))
    ).width(Length.percent(100)).flexGrow(1).alignItems(AlignItems.Stretch);
}

/// Stacked page switcher (replaces `dlangui` `FrameLayout`); renders only `pages[activeIndex]`.
Widget PageStack(size_t activeIndex, Widget[] pages...) @safe
{
    if (!pages.length)
        return Container().flexGrow(1);
    const clamped = activeIndex < pages.length ? activeIndex : 0;
    return Container(pages[clamped])
        .width(Length.percent(100))
        .flexGrow(1);
}

/// Themed scroll panel bound to `State!float scrollY`.
Widget ScrollPanel(ref State!float scrollY, float viewportHeight, Widget[] kids...) @safe
{
    auto sv = ScrollView(kids)
        .width(Length.percent(100))
        .height(viewportHeight)
        .scrollOffset(0, scrollY.value)
        .spacing(6)
        .padding(8)
        .alignItems(AlignItems.Stretch);
    return hintSurface(sv, SurfaceRole.none);
}

// ---------------------------------------------------------------------------
// Selection & Navigation (Tabs, List, Table, Segmented, Breadcrumb)
// ---------------------------------------------------------------------------

/// Horizontal tab strip bound to `State!size_t activeTab`.
Widget TabBar(const(char)[][] tabs, ref State!size_t activeTab) @trusted
{
    Widget[] buttons;
    buttons.reserve(tabs.length);
    auto ptr = &activeTab;
    foreach (idx, label; tabs)
    {
        const active = activeTab.value == idx;
        buttons ~= StyledButton(label, ButtonVariant.segmented, makeSelectHandler(ptr, idx), false, active);
    }
    return hintSurface(
        HStack(buttons).spacing(4).padding(4).alignItems(AlignItems.Center),
        SurfaceRole.muted, true);
}

/// Tab bar + active tab content panel (replaces `TabWidget`).
Widget TabView(const(char)[][] tabs, ref State!size_t activeTab, Widget[] panels...) @safe
{
    return VStack(
        TabBar(tabs, activeTab),
        PageStack(activeTab.value, panels)
    ).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Stretch);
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

/// Horizontal segmented control bound to `State!size_t`.
Widget SegmentedControl(const(char)[][] options, ref State!size_t selectedIndex) @safe
{
    return TabBar(options, selectedIndex);
}

/// Clickable breadcrumb trail (`Home / Section / Page`).
Widget Breadcrumb(const(char)[][] crumbs, void delegate(size_t) @safe onSelect = null) @safe
{
    Widget[] items;
    foreach (idx, crumb; crumbs)
    {
        if (idx > 0)
            items ~= VectorIcon(&iconChevronRight, 13);
        if (idx + 1 == crumbs.length)
            items ~= Label(crumb, LabelStyle.headline);
        else
            items ~= StyledButton(crumb, ButtonVariant.plain, makeBreadcrumbHandler(onSelect, idx))
                .height(24).paddingXY(6, 2);
    }
    return HStack(items).spacing(4).alignItems(AlignItems.Center);
}

/// Standard page navigation header bar: Back arrow button + optional Forward + clickable breadcrumb trail.
Widget BreadcrumbBar(const(char)[][] crumbs, void delegate(size_t) @safe onSelect,
    ClickHandler onBack, bool canBack, ClickHandler onForward = null, bool canForward = false) @safe
{
    Widget[] items;
    items ~= VectorIconButton(&iconBack, onBack, ButtonVariant.bordered, !canBack, 26, 14);
    if (canForward && onForward !is null)
        items ~= VectorIconButton(&iconForward, onForward, ButtonVariant.plain, false, 26, 14);
    items ~= Breadcrumb(crumbs, onSelect);
    return hintSurface(
        HStack(items)
            .spacing(8)
            .paddingXY(12, 6)
            .width(Length.percent(100))
            .height(36)
            .alignItems(AlignItems.Center),
        SurfaceRole.toolbar, false);
}

// ---------------------------------------------------------------------------
// Forms & Inputs (RadioGroup, Switch, ComboBox/Select, Slider, TextArea)
// ---------------------------------------------------------------------------

/// Exclusive radio button group using vector `RadioButton` rows.
Widget RadioGroup(const(char)[][] options, ref State!size_t selectedIndex) @trusted
{
    Widget[] rows;
    rows.reserve(options.length);
    auto ptr = &selectedIndex;
    foreach (idx, opt; options)
    {
        const selected = selectedIndex.value == idx;
        rows ~= RadioButton(opt, selected, makeSelectHandler(ptr, idx))
            .width(Length.percent(100));
    }
    return VStack(rows).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

/// shadcn/solid-ui toggle switch bound to `State!bool`.
Widget SwitchControl(ref State!bool on, const(char)[] label = null) @safe
{
    const active = on.value;
    auto thumb = hintSurface(Container().width(14).height(14), SurfaceRole.switchThumb, false, 7);
    auto track = hintSurface(
        HStack(active ? Spacer() : Container().width(0), thumb, active ? Container().width(0) : Spacer())
            .padding(3)
            .width(36)
            .height(20)
            .alignItems(AlignItems.Center)
            .focusable()
            .onClick(() { on = !on.value; }),
        active ? SurfaceRole.switchTrackOn : SurfaceRole.switchTrackOff,
        false, 10);

    if (label.length)
        return HStack(track, Label(label, LabelStyle.body))
            .spacing(8)
            .alignItems(AlignItems.Center);
    return track;
}

/// Dropdown select / combo box (replaces `ComboBox`).
Widget ComboBox(const(char)[][] options, ref State!size_t selectedIndex, ref State!bool open,
    const(char)[] placeholder = "Select...") @trusted
{
    const(char)[] currentLabel = (selectedIndex.value < options.length)
        ? options[selectedIndex.value]
        : placeholder;
    auto trigger = StyledButton(currentLabel ~ (open.value ? " ^" : " v"),
        ButtonVariant.bordered, () { open = !open.value; })
        .width(Length.percent(100));

    if (!open.value)
        return VStack(trigger).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    Widget[] menuRows;
    menuRows.reserve(options.length);
    auto idxPtr = &selectedIndex;
    auto openPtr = &open;
    foreach (idx, opt; options)
    {
        const isSel = selectedIndex.value == idx;
        menuRows ~= StyledButton(opt, ButtonVariant.plain, makeComboSelectHandler(idxPtr, openPtr, idx), false, isSel)
            .width(Length.percent(100));
    }

    auto dropdown = hintSurface(
        VStack(menuRows).spacing(2).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.popover, true);

    return VStack(trigger, dropdown)
        .spacing(4)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

/// Horizontal range slider with step controls bound to `State!float`.
Widget Slider(ref State!float value, float minVal = 0, float maxVal = 100, float step = 5) @safe
{
    const span = maxVal > minVal ? (maxVal - minVal) : 1f;
    float frac = (value.value - minVal) / span;
    if (frac < 0)
        frac = 0;
    if (frac > 1)
        frac = 1;

    auto dec = IconButton("-", () {
        const next = value.value - step;
        value = next < minVal ? minVal : next;
    }, ButtonVariant.bordered);
    auto inc = IconButton("+", () {
        const next = value.value + step;
        value = next > maxVal ? maxVal : next;
    }, ButtonVariant.bordered);

    return HStack(dec, ProgressBar(frac, 8).flexGrow(1), inc)
        .spacing(8)
        .width(Length.percent(100))
        .alignItems(AlignItems.Center);
}

/// Single-line search input with a leading search icon rendered inside the text box.
Widget SearchField(ref State!string text, const(char)[] placeholder = "Search…",
    void delegate() @safe onEnter = null, float iconSize = 14f) @trusted
{
    auto w = boundTextField(text, placeholder, onEnter);
    return hintLeadingIcon(w, lucideSearch(), iconSize);
}

/// Themed multiline text area (replaces `EditBox`).
Widget TextArea(ref State!string text, const(char)[] placeholder = "Type here...", float boxHeight = 120) @safe
{
    return boundTextArea(text, placeholder).height(boxHeight);
}

// ---------------------------------------------------------------------------
// Overlays & Feedback (Dialog, PopupMenu, Badge, Alert, Progress, Accordion, Tooltip)
// ---------------------------------------------------------------------------

/// Modal dialog overlay (replaces `Dialog`). Returns empty container when `!open.value`.
Widget Dialog(ref State!bool open, const(char)[] title, Widget bodyContent, Widget[] actions...) @safe
{
    if (!open.value)
        return Container().width(0).height(0);

    auto header = HStack(
        Label(title, LabelStyle.title2),
        Spacer(),
        IconButton("X", () { open = false; }, ButtonVariant.plain)
    ).width(Length.percent(100)).alignItems(AlignItems.Center);

    Widget[] dialogKids = [header, Separator(false), bodyContent];
    if (actions.length)
        dialogKids ~= HStack(Spacer(), HStack(actions).spacing(8))
            .width(Length.percent(100))
            .alignItems(AlignItems.Center);

    auto surface = hintSurface(
        VStack(dialogKids).spacing(12).padding(16).width(420).alignItems(AlignItems.Stretch),
        SurfaceRole.dialogSurface, true);

    return hintSurface(
        VStack(surface)
            .padding(24)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center),
        SurfaceRole.dialogBackdrop);
}

/// Single entry in a `PopupMenu`.
struct MenuItemSpec
{
    const(char)[] label;
    ClickHandler onSelect;
    bool destructive;
    bool disabled;
    bool separator;
}

/// Popover action menu (replaces `PopupMenu` / `MenuItem`).
Widget PopupMenu(ref State!bool open, MenuItemSpec[] items) @trusted
{
    if (!open.value)
        return Container().width(0).height(0);

    Widget[] rows;
    rows.reserve(items.length);
    auto openPtr = &open;
    foreach (item; items)
    {
        if (item.separator)
        {
            rows ~= Separator(false);
            continue;
        }
        auto variant = item.destructive ? ButtonVariant.destructive : ButtonVariant.plain;
        rows ~= StyledButton(item.label, variant, makeMenuItemHandler(openPtr, item.onSelect), item.disabled)
            .width(Length.percent(100));
    }

    return hintSurface(
        VStack(rows).spacing(2).padding(4).width(200).alignItems(AlignItems.Stretch),
        SurfaceRole.popover, true);
}

enum BadgeVariant : ubyte
{
    default_,
    secondary,
    accent,
    destructive,
    outline,
}

/// Compact pill/tag badge with comfortable horizontal padding.
Widget Badge(const(char)[] text, BadgeVariant variant = BadgeVariant.secondary) @safe
{
    SurfaceRole role;
    final switch (variant)
    {
    case BadgeVariant.default_:
    case BadgeVariant.secondary:
        role = SurfaceRole.badge;
        break;
    case BadgeVariant.accent:
        role = SurfaceRole.badgeAccent;
        break;
    case BadgeVariant.destructive:
        role = SurfaceRole.badgeDestructive;
        break;
    case BadgeVariant.outline:
        role = SurfaceRole.badgeOutline;
        break;
    }
    auto lbl = hintSurface(Label(text, LabelStyle.tertiary), role);
    return hintSurface(
        HStack(lbl).paddingXY(10, 4).alignItems(AlignItems.Center),
        role, variant == BadgeVariant.outline, 10);
}

enum AlertVariant : ubyte
{
    info,
    success,
    warning,
    destructive,
}

/// Inline status callout banner.
Widget Alert(const(char)[] title, const(char)[] message, AlertVariant variant = AlertVariant.info) @safe
{
    SurfaceRole role;
    final switch (variant)
    {
    case AlertVariant.info:
        role = SurfaceRole.alertInfo;
        break;
    case AlertVariant.success:
        role = SurfaceRole.alertSuccess;
        break;
    case AlertVariant.warning:
        role = SurfaceRole.alertWarning;
        break;
    case AlertVariant.destructive:
        role = SurfaceRole.alertDestructive;
        break;
    }
    return hintSurface(
        VStack(
            Label(title, LabelStyle.headline),
            Label(message, LabelStyle.secondary)
        ).spacing(4).padding(12).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        role, true);
}

/// Determinate progress bar (`value01` clamped to `[0, 1]`).
Widget ProgressBar(float value01, float barHeight = 8) @safe
{
    float pct = value01;
    if (pct < 0)
        pct = 0;
    if (pct > 1)
        pct = 1;
    auto fill = hintSurface(
        Container().width(Length.percent(pct * 100f)).height(barHeight),
        SurfaceRole.progressFill, false, barHeight * 0.5f);
    return hintSurface(
        HStack(fill).width(Length.percent(100)).height(barHeight).alignItems(AlignItems.Stretch),
        SurfaceRole.progressTrack, false, barHeight * 0.5f);
}

/// Single collapsible section in an `Accordion`.
struct AccordionSection
{
    const(char)[] title;
    Widget content;
}

/// Collapsible accordion bound to `State!size_t openIndex` (`size_t.max` = all closed).
Widget Accordion(AccordionSection[] sections, ref State!size_t openIndex) @trusted
{
    Widget[] rows;
    auto ptr = &openIndex;
    foreach (idx, sec; sections)
    {
        const isOpen = openIndex.value == idx;
        auto caret = Icon(isOpen ? lucideChevronDown() : lucideChevronRight(), 14).width(14).height(14);
        auto hdr = StyledButton(sec.title, ButtonVariant.plain,
            makeAccordionToggleHandler(ptr, idx), false, isOpen).width(Length.percent(100));
        rows ~= HStack(caret, hdr).spacing(6).alignItems(AlignItems.Center).width(Length.percent(100));
        const akey = "accordion:" ~ sec.title.idup;
        const progress = revealProgress(akey, isOpen);
        if (progress > 0.001f)
            rows ~= RevealBody(akey, progress, Container(sec.content).padding(8).width(Length.percent(100)));
        if (idx + 1 < sections.length)
            rows ~= Separator(false);
    }
    return hintSurface(
        VStack(rows).spacing(4).padding(6).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);
}

/// Attach a floating hover tooltip to `trigger` (managed by `DuiApp.tooltips`).
Widget Tooltip(Widget trigger, const(char)[] tipText) @safe
{
    return hintTooltip(trigger, tipText);
}

/// Inline tooltip wrapper (renders tip pill below trigger when `visible`).
Widget Tooltip(Widget trigger, const(char)[] tipText, bool visible) @safe
{
    if (!visible)
        return trigger;
    auto pill = hintSurface(
        HStack(hintSurface(Label(tipText, LabelStyle.caption), SurfaceRole.tooltip))
            .padding(4)
            .alignItems(AlignItems.Center),
        SurfaceRole.tooltip, false, 4);
    return VStack(trigger, pill).spacing(4);
}

// ---------------------------------------------------------------------------
// Unittests
// ---------------------------------------------------------------------------

unittest
{
    import dui.app;

    State!size_t navIdx = State!size_t(0);
    State!size_t tabIdx = State!size_t(0);
    State!size_t listIdx = State!size_t(0);
    State!size_t radioIdx = State!size_t(0);
    State!bool swOn = State!bool(false);
    State!size_t comboIdx = State!size_t(0);
    State!bool comboOpen = State!bool(true);
    State!bool dlgOpen = State!bool(false);
    State!bool menuOpen = State!bool(false);
    State!size_t accIdx = State!size_t(0);
    State!float sliderVal = State!float(50);

    DuiApp app;
    app.bind(navIdx);
    app.bind(tabIdx);
    app.bind(listIdx);
    app.bind(radioIdx);
    app.bind(swOn);
    app.bind(comboIdx);
    app.bind(comboOpen);
    app.bind(dlgOpen);
    app.bind(menuOpen);
    app.bind(accIdx);
    app.bind(sliderVal);

    app.init((ref UiBuilder ui) {
        return VStack(
            Toolbar(
                Label("DevCentr", LabelStyle.title3),
                Spacer(),
                StyledButton("Save", ButtonVariant.accent),
                StyledButton("Cancel", ButtonVariant.secondary),
                StyledButton("Delete", ButtonVariant.destructive),
                StyledButton("Ghost", ButtonVariant.plain)
            ),
            SplitView(
                Sidebar(["Overview", "Projects", "Settings"], navIdx),
                VStack(
                    PageStack(navIdx.value,
                        Card(
                            CardHeader("Overview", "Clean solid-ui defaults"),
                            TabView(["General", "Advanced"], tabIdx,
                                ListView(["Alpha", "Beta"], listIdx),
                                RadioGroup(["Opt A", "Opt B"], radioIdx)
                            ),
                            SwitchControl(swOn, "Dark mode"),
                            ComboBox(["One", "Two"], comboIdx, comboOpen),
                            Slider(sliderVal, 0, 100, 10),
                            Badge("v0.1.6", BadgeVariant.accent),
                            Alert("Ready", "Migration components wired", AlertVariant.success),
                            Accordion([AccordionSection("Details", Label("Body"))], accIdx),
                            Tooltip(Label("Hover"), "Hint text", true)
                        ),
                        Label("Projects"),
                        Label("Settings")
                    ),
                    Dialog(dlgOpen, "Confirm", Label("Proceed?"), StyledButton("OK")),
                    PopupMenu(menuOpen, [MenuItemSpec("Refresh"), MenuItemSpec(null, null, false, false, true), MenuItemSpec("Quit", null, true)])
                ).spacing(8).padding(12)
            ),
            StatusBar(Label("Ready", LabelStyle.caption), Label("tgc 0.2.0", LabelStyle.caption))
        ).width(Length.percent(100)).height(Length.percent(100));
    }, new SoftwareBackend(960, 720));

    app.dew.resize(960, 720);
    app.frame();

    // Verify ThemePaintHints were populated for styled buttons & surfaces.
    assert(app.paintHints.hints.length > 0);
    bool sawPlainButton;
    bool sawDestructiveButton;
    foreach (i, ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Button)
        {
            const h = app.paintHints.lookup(NodeId(cast(uint) i));
            if (h.hasButtonVariant && h.buttonVariant == ButtonVariant.plain)
                sawPlainButton = true;
            if (h.hasButtonVariant && h.buttonVariant == ButtonVariant.destructive)
                sawDestructiveButton = true;
        }
    }
    assert(sawPlainButton);
    assert(sawDestructiveButton);

    // Click the "Projects" sidebar item and verify PageStack switches.
    float px, py, pw, ph;
    bool foundProjects;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Button && n.text == "Projects")
        {
            px = n.x;
            py = n.y;
            pw = n.w;
            ph = n.h;
            foundProjects = true;
            break;
        }
    }
    assert(foundProjects);
    assert(app.tap(px + pw * 0.5f, py + ph * 0.5f));
    assert(navIdx.value == 1);
}

unittest
{
    import dui.app;

    State!size_t selectedRow = State!size_t(0);
    DuiApp app;
    app.bind(selectedRow);
    app.init((ref UiBuilder ui) {
        return DataTable(
            ["Name", "Status"],
            [["dew", "0.1.9"], ["dui", "0.1.6"]],
            selectedRow
        );
    }, new SoftwareBackend(400, 200));

    app.dew.resize(400, 200);
    app.frame();
    assert(app.dew.list.cmds.length > 0);
}

unittest
{
    import dui.app;

    State!string q = State!string("abc");
    DuiApp app;
    app.bind(q);
    app.init((ref UiBuilder ui) {
        return SearchField(q, "Find settings…").width(240).height(32);
    }, new SoftwareBackend(260, 60));

    app.dew.resize(260, 60);
    app.frame();

    NodeId tfId;
    foreach (i, ref n; app.dew.ui.store.nodes)
        if (n.kind == NodeKind.TextField)
            tfId = NodeId(cast(uint) i);
    assert(tfId.valid);
    const h = app.paintHints.lookup(tfId);
    assert(h.leadingIcon !is null);
    assert(h.editStatePtr != 0);
    auto es = cast(TextEditState) cast(void*) h.editStatePtr;
    assert(es.lastLeadingInset > 10.0f);
    assert(es.byteOffsetAtPoint("abc", es.lastX + 4, es.lastY + 12) == 0);
    bool drewIconStroke;
    foreach (ref cmd; app.dew.list.cmds)
        if (cmd.op == DrawOp.PathStroke || cmd.op == DrawOp.StrokeCircle)
            drewIconStroke = true;
    assert(drewIconStroke);
}

unittest
{
    import dui.app;

    DuiApp app;
    NodeId closeId;
    bool toggledDark;
    app.init((ref UiBuilder ui) @trusted {
        WindowControlActions wa;
        wa.softClose = true;
        wa.closeNodeIdOut = &closeId;
        return WindowTitleBar(
            WindowChromeMode.rimless,
            [Label("Demo", LabelStyle.headline)],
            [Label("Center", LabelStyle.secondary)],
            [ThemeToggleButton(true, () @safe { toggledDark = true; })],
            wa
        );
    }, new SoftwareBackend(640, 80));

    app.dew.resize(640, 80);
    app.frame();
    assert(StandardTopBarHeight == 44f);
    assert(topBarHeightPx == 44f);
    assert(closeId.valid);
    const barNode = app.dew.ui.store[app.dew.root];
    assert(barNode.h == StandardTopBarHeight);
    assert(app.paintHints.lookup(closeId).tooltipText == "Close");
}

unittest
{
    import dui.app;
    import std.math : fabs;

    DuiApp app;
    app.init((ref UiBuilder ui) @trusted {
        WindowControlActions wa;
        return WindowTitleBar(
            WindowChromeMode.rimless,
            [
                VectorIcon(lucideRefreshCw(), 20),
                Label("Pathman", LabelStyle.title3),
                Tooltip(Badge("v0.5.1", BadgeVariant.accent), "Installed version"),
            ],
            [
                VectorIconButton(lucideRefreshCw(), null, ButtonVariant.plain, false,
                    StandardControlHeight, 16f, SurfaceRole.listRow, "Refresh"),
                ThemeToggleButton(true, null),
            ],
            wa
        );
    }, new SoftwareBackend(800, 80));

    app.dew.resize(800, 80);
    app.frame();
    const barNode = app.dew.ui.store[app.dew.root];
    assert(barNode.h == 44f);
    bool sawRefresh, sawTheme, sawMin, sawMax, sawClose, sawBadge;
    for (NodeId c = barNode.firstChild; c.valid; c = app.dew.ui.store[c].nextSibling)
    {
        const n = app.dew.ui.store[c];
        if (n.kind == NodeKind.Spacer || (n.w == 6 && n.h == 1))
            continue;
        const cy = n.y + n.h * 0.5f;
        assert(fabs(cy - 22.0f) <= 0.5f);
        const tip = app.paintHints.lookup(c).tooltipText;
        if (tip == "Refresh") sawRefresh = true;
        else if (tip == "Switch to light theme") sawTheme = true;
        else if (tip == "Minimize") sawMin = true;
        else if (tip == "Maximize") sawMax = true;
        else if (tip == "Close") sawClose = true;
        else if (tip == "Installed version") sawBadge = true;
    }
    assert(sawRefresh && sawTheme && sawMin && sawMax && sawClose && sawBadge);
}