/// Reusable left-category-panel Settings shell template (`SettingsShell`).
///
/// Enforces consistent Settings layout across all DUI & DevCentr apps:
/// - Left category panel with Global Search (`Ctrl+F`) and match count badges
/// - Top header/breadcrumb bar hosting Back (when inline) or Dock/Detach, Light/Dark toggle, and Open in UniConfig
/// - Right pane with category title, description, In-Page Search (`Ctrl+Shift+F`), and scrollable cards
module dui.settings_shell;

import dew;
import dui.controls.button : IconLabelButton, StyledButton, ThemeToggleButton;
import dui.controls.text : SearchField;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.status : ConfigInvalidSummaryBanner, ConfigIssueNotice;
import dui.display.text : Label, VectorIcon;
import dui.icons_lucide;
import dui.layout.stack : Separator;
import dui.navigation.sidebar : NavRow;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.conv : to;
import std.string : strip;

/// Metadata for one category in `SettingsShell`'s left sidebar.
struct SettingsCategorySpec
{
    string id;
    string label;
    string description;
    const(IconGlyph)* icon;
    string searchPlaceholder = "Filter this page…";
}

/// Persistent state for a `SettingsShell` instance.
struct SettingsShellState
{
    State!string globalSearch = State!string("");
    State!string pageSearch = State!string("");
    string activeCategoryId;
    bool showAllResults;
    bool isDetached;
    /// Active invalid-config notices rendered at top of Settings (data supplied by host / config engine).
    ConfigIssueNotice[] configNotices;

    void selectCategory(string id) @safe
    {
        if (activeCategoryId != id)
            pageSearch = "";
        activeCategoryId = id;
        showAllResults = false;
    }
}

/// Optional header/breadcrumb chrome actions displayed in the Settings top bar.
struct SettingsChromeActions
{
    ClickHandler onBack;
    string backLabel = "Back";
    ClickHandler onToggleDockDetach;
    bool isDetached;
    ClickHandler onToggleLightDark;
    bool isDark = true;
    ClickHandler onOpenUniConfig;
    const(IconGlyph)* uniConfigIcon;
    /// Callback invoked when the user clicks an invalid-config notice to open its file/line in an editor.
    void delegate(const ref ConfigIssueNotice) @safe onOpenConfigIssue;
    string title = "Settings";
    string appBadge;
}

private ClickHandler makeCatClick(SettingsShellState* stPtr, string catId, void delegate(string) @safe onSelect) @trusted
{
    return () @trusted {
        if (stPtr !is null)
            stPtr.selectCategory(catId);
        if (onSelect !is null)
            onSelect(catId);
    };
}

/// Standard Settings hotkeys:
/// - `Ctrl+F` (no Shift) → Global Settings Search (`settings:global-search`)
/// - `Ctrl+Shift+F` → In-Page Settings Search (`settings:subpage-search`)
/// - `Escape` → clear in-page search, then global search, else invoke `onEscapeClose`.
bool handleSettingsHotkeys(KeyEvent ev, ref SettingsShellState st,
    void delegate(string focusKey) @safe focusByKey,
    void delegate() @safe onEscapeClose = null) @safe
{
    if (ev.phase != KeyPhase.Down)
        return false;
    if (ev.ctrl && !ev.alt && (ev.key == "F" || ev.key == "f"))
    {
        if (focusByKey !is null)
            focusByKey(ev.shift ? "settings:subpage-search" : "settings:global-search");
        return true;
    }
    if (ev.key == "Escape")
    {
        if (st.pageSearch.value.length)
        {
            st.pageSearch = "";
            return true;
        }
        if (st.globalSearch.value.length)
        {
            st.globalSearch = "";
            st.showAllResults = false;
            return true;
        }
        if (onEscapeClose !is null)
        {
            onEscapeClose();
            return true;
        }
    }
    return false;
}

/// Build the shared left-category-panel Settings shell with header bar, global & in-page search.
Widget SettingsShell(const(SettingsCategorySpec)[] categories, ref SettingsShellState st,
    Widget contentBody, SettingsChromeActions actions = SettingsChromeActions.init,
    void delegate(string catId) @safe onCategoryChanged = null,
    size_t[string] categoryMatchCounts = null,
    float sidebarWidth = 236f,
    bool showTopBar = true,
    bool embedded = false) @trusted
{
    if (!st.activeCategoryId.length && categories.length)
        st.activeCategoryId = categories[0].id;

    SettingsCategorySpec activeSpec;
    foreach (ref cat; categories)
        if (cat.id == st.activeCategoryId)
        {
            activeSpec = cat;
            break;
        }

    const string gq = st.globalSearch.value.strip;
    auto stPtr = &st;

    // Left category sidebar
    Widget[] navRows;
    if (gq.length && categoryMatchCounts !is null)
    {
        size_t totalMatches = 0;
        foreach (_, cnt; categoryMatchCounts)
            totalMatches += cnt;
        navRows ~= NavRow(lucideSearch(), "All Results", st.showAllResults, () @trusted {
            stPtr.showAllResults = true;
            if (onCategoryChanged !is null)
                onCategoryChanged("");
        }, "settings:cat:all", null, totalMatches.to!string);
        navRows ~= Separator(false);
    }

    foreach (ref cat; categories)
    {
        const bool sel = !st.showAllResults && cat.id == st.activeCategoryId;
        string trail;
        if (gq.length && categoryMatchCounts !is null)
        {
            if (auto p = cat.id in categoryMatchCounts)
            {
                if (*p == 0)
                    continue;
                trail = (*p).to!string;
            }
        }
        navRows ~= NavRow(cat.icon, cat.label, sel,
            makeCatClick(stPtr, cat.id, onCategoryChanged),
            "settings:cat:" ~ cat.id, null, trail);
    }

    Widget[] searchKids = [
        SearchField(st.globalSearch, "Find all settings…")
            .focusKey("settings:global-search")
            .width(Length.percent(100))
    ];
    if (gq.length)
    {
        searchKids ~= HStack(
            Spacer(),
            StyledButton("Clear", ButtonVariant.plain, () @trusted {
                stPtr.globalSearch = "";
                stPtr.showAllResults = false;
            }).margin(0)
        ).width(Length.percent(100)).alignItems(AlignItems.Center);
    }

    auto leftSidebar = hintSurface(
        VStack(
            VStack(searchKids).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Stretch),
            Separator(false),
            VStack(navRows).spacing(2).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch),
            Label("Ctrl+F global · Ctrl+Shift+F page", LabelStyle.caption).margin(0)
        ).spacing(6)
            .padding(12)
            .width(sidebarWidth)
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar
    );

    // Right content header + per-page filter
    const string pageTitle = (gq.length && st.showAllResults) ? "All Matching Settings" : activeSpec.label;
    const string pageDesc = (gq.length && st.showAllResults)
        ? ("Showing settings across all categories matching \"" ~ gq ~ "\".")
        : activeSpec.description;

    Widget[] pageHeaderKids = [
        Label(pageTitle, LabelStyle.title1).margin(0),
    ];
    if (pageDesc.length)
        pageHeaderKids ~= Label(pageDesc, LabelStyle.secondary).wrap(true).width(Length.percent(100)).margin(0);

    Widget[] filterRowKids = [
        VStack(
            SearchField(st.pageSearch, activeSpec.searchPlaceholder.length ? activeSpec.searchPlaceholder : "Filter this page…")
                .focusKey("settings:subpage-search")
                .width(Length.percent(100))
        ).flexGrow(1).alignItems(AlignItems.Stretch),
    ];
    if (st.pageSearch.value.length)
    {
        filterRowKids ~= StyledButton("Clear", ButtonVariant.bordered, () @trusted {
            stPtr.pageSearch = "";
        }).margin(0);
    }
    pageHeaderKids ~= HStack(filterRowKids).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center);

    Widget[] rightBodyKids;
    if (st.configNotices.length)
        rightBodyKids ~= ConfigInvalidSummaryBanner(st.configNotices, actions.onOpenConfigIssue);
    rightBodyKids ~= contentBody;

    auto rightPane = VStack(
        VStack(pageHeaderKids).spacing(6).paddingXY(18, 12).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        Separator(false),
        ScrollView(
            VStack(rightBodyKids).spacing(12).padding(16).width(Length.percent(100)).alignItems(AlignItems.Stretch)
        ).flexGrow(1).minWidth(0).width(Length.percent(100)).clipContent(true).middleClickScroll(true)
            .alignItems(AlignItems.Stretch)
    ).spacing(0).flexGrow(1).minWidth(0).height(Length.percent(100)).alignItems(AlignItems.Stretch);

    auto splitBody = HStack(leftSidebar, Separator(true), rightPane)
        .spacing(0)
        .flexGrow(1)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);

    if (!showTopBar)
        return splitBody;

    // Header / Breadcrumb chrome bar
    Widget[] topLeft;
    if (actions.onBack !is null)
        topLeft ~= IconLabelButton(lucideArrowLeft(), actions.backLabel.length ? actions.backLabel : "Back",
            actions.onBack, ButtonVariant.bordered).margin(0);
    topLeft ~= VectorIcon(lucideSettings(), 16);
    topLeft ~= Label(actions.title.length ? actions.title : "Settings", LabelStyle.title3).margin(0);
    if (actions.appBadge.length)
        topLeft ~= Badge(actions.appBadge, BadgeVariant.outline);

    Widget[] topRight;
    if (actions.onOpenUniConfig !is null)
        topRight ~= IconLabelButton(
            actions.uniConfigIcon !is null ? actions.uniConfigIcon : lucideExternalLink(),
            "Open in UniConfig",
            actions.onOpenUniConfig,
            ButtonVariant.bordered).margin(0);
    if (actions.onToggleDockDetach !is null)
        topRight ~= StyledButton(actions.isDetached ? "Dock" : "Detach",
            ButtonVariant.bordered, actions.onToggleDockDetach).margin(0);
    if (actions.onToggleLightDark !is null)
        topRight ~= ThemeToggleButton(actions.isDark, actions.onToggleLightDark).margin(0);

    auto topBar = hintSurface(
        HStack(
            HStack(topLeft).spacing(8).alignItems(AlignItems.Center),
            Spacer(),
            HStack(topRight).spacing(8).alignItems(AlignItems.Center)
        ).spacing(8).paddingXY(14, 6).height(44).width(Length.percent(100)).alignItems(AlignItems.Center),
        SurfaceRole.toolbar, false);

    auto root = VStack(topBar, Separator(false), splitBody)
        .spacing(0)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);
    if (embedded)
        return root.flexGrow(1).minWidth(0).clipContent(true);
    return root.height(Length.percent(100));
}

unittest
{
    SettingsShellState st;
    string focused;
    bool escaped;

    KeyEvent ctrlF;
    ctrlF.key = "F";
    ctrlF.ctrl = true;
    ctrlF.phase = KeyPhase.Down;
    assert(handleSettingsHotkeys(ctrlF, st, (string fk) @safe { focused = fk; }));
    assert(focused == "settings:global-search");

    KeyEvent ctrlShiftF = ctrlF;
    ctrlShiftF.shift = true;
    assert(handleSettingsHotkeys(ctrlShiftF, st, (string fk) @safe { focused = fk; }));
    assert(focused == "settings:subpage-search");

    st.pageSearch = "zoom";
    st.globalSearch = "theme";
    KeyEvent esc;
    esc.key = "Escape";
    esc.phase = KeyPhase.Down;
    assert(handleSettingsHotkeys(esc, st, null, () @safe { escaped = true; }));
    assert(st.pageSearch.value.length == 0 && st.globalSearch.value == "theme" && !escaped);
    assert(handleSettingsHotkeys(esc, st, null, () @safe { escaped = true; }));
    assert(st.globalSearch.value.length == 0 && !escaped);
    assert(handleSettingsHotkeys(esc, st, null, () @safe { escaped = true; }));
    assert(escaped);
}
