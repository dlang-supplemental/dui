/// Reusable in-app changelog surface ("What's new") for DUI applications.
/// The same cards render inside Settings and inside the decoupled edgeless window.
module dui.whats_new;

import dew;
import dui.controls.button : SoftCloseButton, StyledButton;
import dui.controls.button : Hyperlink;
import dui.display.text : Label, VectorIcon;
import dui.icons_lucide;
import dui.layout.stack : Card, EdgeAccentCard;
import dui.theme : ButtonVariant, LabelStyle;
import dui.theme_paint : AccentEdge, EdgeAccentStyle, SurfaceRole, hintSurface;
import std.uni : toLower;

/// One curated highlight card.
struct WhatsNewHighlight
{
    string icon; /// lucide key: sparkles, layers, code, terminal, palette, settings, …
    string title;
    string body;
    string settingTarget; /// optional Settings control/section id
    string actionLabel;   /// defaults to "Open this setting" when `settingTarget` is set
    string notesAnchor;   /// optional fragment on the full release notes URL
    string notesUrl;      /// optional absolute URL for this card's details
}

/// One bundled release shown in What's new.
struct WhatsNewRelease
{
    string version_;
    string summary;
    string fullNotesHost;
    string fullNotesUrl;
    immutable(WhatsNewHighlight)[] items;
}

/// Host callbacks for card, setting, and footer actions.
struct WhatsNewActions
{
    void delegate(string url) @safe onOpenUrl;
    void delegate(string settingTarget) @safe onOpenSetting;
    void delegate() @safe onOpenInSettings;
    void delegate() @safe onClose;
}

/// Copy a consumer changelog record into the shared What's new model.
WhatsNewHighlight toWhatsNewHighlight(T)(const ref T item) @safe pure
{
    WhatsNewHighlight o;
    static if (__traits(hasMember, T, "icon")) o.icon = item.icon;
    static if (__traits(hasMember, T, "title")) o.title = item.title;
    static if (__traits(hasMember, T, "body")) o.body = item.body;
    static if (__traits(hasMember, T, "settingTarget")) o.settingTarget = item.settingTarget;
    static if (__traits(hasMember, T, "actionLabel")) o.actionLabel = item.actionLabel;
    static if (__traits(hasMember, T, "notesAnchor")) o.notesAnchor = item.notesAnchor;
    static if (__traits(hasMember, T, "notesUrl")) o.notesUrl = item.notesUrl;
    return o;
}

WhatsNewRelease toWhatsNewRelease(T)(const ref T rel) @safe pure
{
    WhatsNewRelease o;
    static if (__traits(hasMember, T, "version_")) o.version_ = rel.version_;
    else static if (__traits(hasMember, T, "versionText")) o.version_ = rel.versionText;
    static if (__traits(hasMember, T, "summary")) o.summary = rel.summary;
    static if (__traits(hasMember, T, "fullNotesHost")) o.fullNotesHost = rel.fullNotesHost;
    static if (__traits(hasMember, T, "fullNotesUrl")) o.fullNotesUrl = rel.fullNotesUrl;
    static if (__traits(hasMember, T, "items"))
    {
        WhatsNewHighlight[] items;
        foreach (ref item; rel.items)
            items ~= toWhatsNewHighlight(item);
        o.items = items.idup;
    }
    return o;
}

WhatsNewRelease[] toWhatsNewReleases(T)(const T[] rels) @safe pure
{
    WhatsNewRelease[] out_;
    foreach (ref rel; rels)
        out_ ~= toWhatsNewRelease(rel);
    return out_;
}

/// GitHub-style heading fragment from a card title.
string whatsNewSlug(string title) @safe pure
{
    char[] buf;
    bool pendingDash;
    foreach (dchar ch; title)
    {
        const c = toLower(ch);
        const bool word = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
        if (word)
        {
            if (pendingDash && buf.length)
                buf ~= '-';
            pendingDash = false;
            buf ~= cast(char) c;
        }
        else
            pendingDash = buf.length > 0;
    }
    return buf.idup;
}

/// URL for a highlight: explicit `notesUrl`, else release notes plus a section fragment.
string whatsNewItemNotesUrl(const ref WhatsNewRelease rel, const ref WhatsNewHighlight item) @safe pure
{
    if (item.notesUrl.length)
        return item.notesUrl;
    if (!rel.fullNotesUrl.length)
        return "";
    const frag = item.notesAnchor.length ? item.notesAnchor : whatsNewSlug(item.title);
    if (!frag.length)
        return rel.fullNotesUrl;
    return rel.fullNotesUrl ~ "#" ~ frag;
}

const(IconGlyph)* whatsNewIcon(string key) @safe
{
    switch (key)
    {
    case "layers":   return lucideLayers();
    case "code":     return lucideCode();
    case "terminal": return lucideTerminal();
    case "palette":  return lucidePalette();
    case "settings": return lucideSettings();
    case "layout":
    case "grid":     return lucideLayoutGrid();
    case "shield":   return lucideShield();
    case "zap":      return lucideCpu();
    case "wrap":     return lucideSlidersHorizontal();
    case "zoom":
    case "math":     return lucideSearch();
    case "eye":      return lucideMonitor();
    case "history":  return lucideRefreshCw();
    case "download": return lucideCircleArrowUp();
    default:         return lucideSparkles();
    }
}

/// Hero + highlight cards + full-notes footer. Card clicks open that item's notes section.
/// Nested "Open this setting" buttons keep their own hit target so they do not also open notes.
Widget WhatsNewCards(string appName, const(WhatsNewRelease)[] releases, WhatsNewActions actions) @trusted
{
    Widget[] sections;
    foreach (ref rel; releases)
    {
        EdgeAccentStyle heroAccent;
        heroAccent.edge = AccentEdge.bottom;
        heroAccent.edgeInset = 6f;
        heroAccent.thickness = 3.5f;
        heroAccent.contentGap = 10f;
        heroAccent.endInset = 16f;
        auto hero = EdgeAccentCard(heroAccent, SurfaceRole.listRowSelected, true, 10f, 16f, 6f,
            HStack(VectorIcon(lucideSparkles(), 16), Label(appName ~ " " ~ rel.version_, LabelStyle.secondary))
                .spacing(6).alignItems(AlignItems.Center),
            Label("What's new in " ~ rel.version_, LabelStyle.title2).margin(0),
            Label(rel.summary, LabelStyle.secondary).wrap(true).width(Length.percent(100))
        );
        sections ~= hero;

        foreach (ref item; rel.items)
        {
            const ico = whatsNewIcon(item.icon);
            const notesUrl = whatsNewItemNotesUrl(rel, item);
            const settingTarget = item.settingTarget;
            Widget[] cardKids = [
                HStack(
                    hintSurface(HStack(VectorIcon(ico, 16)).padding(8), SurfaceRole.muted, false, 8f),
                    VStack(
                        Label(item.title, LabelStyle.headline).margin(0),
                        Label(item.body, LabelStyle.secondary).wrap(true).width(Length.percent(100))
                    ).spacing(3).flexGrow(1).alignItems(AlignItems.Stretch)
                ).spacing(12).width(Length.percent(100)).alignItems(AlignItems.Start)
            ];
            if (item.settingTarget.length)
            {
                const label = item.actionLabel.length ? item.actionLabel : "Open this setting";
                auto openSetting = () @safe {
                    if (actions.onOpenSetting !is null)
                        actions.onOpenSetting(settingTarget);
                };
                cardKids ~= HStack(
                    Spacer(),
                    StyledButton(label, ButtonVariant.bordered, openSetting)
                        .anchorId("whats-new.setting." ~ settingTarget)
                ).width(Length.percent(100));
            }
            auto card = Card(cardKids);
            if (notesUrl.length)
            {
                card = card.cursor(CursorShape.Pointer).onClick(() @safe {
                    if (actions.onOpenUrl !is null)
                        actions.onOpenUrl(notesUrl);
                });
            }
            card = card.anchorId("whats-new.card." ~ item.title);
            sections ~= card;
        }

        if (rel.fullNotesUrl.length)
        {
            const url = rel.fullNotesUrl;
            const host = rel.fullNotesHost.length ? rel.fullNotesHost : "GitHub";
            sections ~= HStack(
                VectorIcon(lucideExternalLink(), 14),
                Hyperlink("Read the full release notes on " ~ host, () @safe {
                    if (actions.onOpenUrl !is null)
                        actions.onOpenUrl(url);
                }, LabelStyle.body, true)
            ).spacing(6).alignItems(AlignItems.Center);
        }
    }
    // Wide Settings pages should not stretch cards past a readable column.
    // The edgeless What's new window is already narrower than this cap.
    enum float cardsMaxWidth = 640f;
    auto cards = VStack(sections)
        .spacing(10)
        .width(Length.percent(100))
        .maxWidth(cardsMaxWidth)
        .alignItems(AlignItems.Stretch)
        .anchorId("whats-new.cards");
    return VStack(cards)
        .spacing(0)
        .width(Length.percent(100))
        .alignItems(AlignItems.Center);
}

/// Edgeless window chrome: drag region, close only, then the scrollable cards.
Widget WhatsNewWindowRoot(string appName, string version_, const(WhatsNewRelease)[] releases,
    WhatsNewActions actions) @trusted
{
    auto closeBtn = SoftCloseButton(() @safe {
        if (actions.onClose !is null)
            actions.onClose();
    }, null, false, 32f, 14f).margin(0).cursor(CursorShape.Default)
        .hitTestRole(HitTestRole.closeButton).anchorId("whats-new.close");

    auto header = HStack(
        HStack(
            VectorIcon(lucideSparkles(), 16),
            Label(version_.length ? ("What's new in " ~ appName ~ " " ~ version_) : ("What's new in " ~ appName),
                LabelStyle.title3).margin(0)
        ).spacing(8).alignItems(AlignItems.Center).flexGrow(1).windowDragRegion(true),
        closeBtn
    ).spacing(8).paddingXY(14, 10).width(Length.percent(100)).alignItems(AlignItems.Center);

    auto body = ScrollView(WhatsNewCards(appName, releases, actions).paddingXY(12, 4))
        .anchorId("whats-new.scroll")
        .middleClickScroll(true)
        .width(Length.percent(100)).flexGrow(1).clipContent(true);

    Widget[] kids = [header, body];
    if (actions.onOpenInSettings !is null)
    {
        auto openSettingsBtn = StyledButton("Open in Settings", ButtonVariant.bordered, () @safe {
            if (actions.onOpenInSettings !is null)
                actions.onOpenInSettings();
        }).anchorId("whats-new.open-in-settings");
        kids ~= hintSurface(
            HStack(
                Label("Always available under Settings", LabelStyle.caption).margin(0),
                Spacer(),
                openSettingsBtn
            ).spacing(8).paddingXY(14, 8).width(Length.percent(100)).alignItems(AlignItems.Center),
            SurfaceRole.toolbar, false);
    }

    return hintSurface(
        VStack(kids).spacing(0)
            .width(Length.percent(100)).height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.dialogSurface, true
    );
}

unittest
{
    assert(whatsNewSlug("Preserve launch theme tint") == "preserve-launch-theme-tint");
    assert(whatsNewSlug("Ctrl+Enter shows a file") == "ctrl-enter-shows-a-file");

    WhatsNewRelease rel;
    rel.fullNotesUrl = "https://example.test/releases/tag/v1.0.0";
    WhatsNewHighlight item;
    item.title = "Preserve launch theme tint";
    assert(whatsNewItemNotesUrl(rel, item)
        == "https://example.test/releases/tag/v1.0.0#preserve-launch-theme-tint");
    item.notesAnchor = "theme-tint";
    assert(whatsNewItemNotesUrl(rel, item) == "https://example.test/releases/tag/v1.0.0#theme-tint");
    item.notesUrl = "https://example.test/notes/theme";
    assert(whatsNewItemNotesUrl(rel, item) == "https://example.test/notes/theme");
}

unittest
{
    import dui.app : DuiApp;
    import dew.backend.software : SoftwareBackend;
    import dew.event : mouseDown, mouseUp;
    import dew.probe : findNodeByAnchor;

    int notesHits;
    int settingHits;
    string lastUrl;
    string lastSetting;

    static immutable WhatsNewHighlight[] items = [
        WhatsNewHighlight("palette", "Preserve launch theme tint",
            "Theme tokens stay put across startup.", "settings.rendering", "Open this setting"),
    ];
    static immutable WhatsNewRelease[] releases = [
        WhatsNewRelease("1.0.0", "A quieter launch.", "GitHub",
            "https://example.test/releases/tag/v1.0.0", items),
    ];

    WhatsNewActions acts;
    acts.onOpenUrl = (string url) @safe { notesHits++; lastUrl = url; };
    acts.onOpenSetting = (string id) @safe { settingHits++; lastSetting = id; };

    DuiApp app;
    app.init((ref UiBuilder ui) @safe => WhatsNewWindowRoot("Demo", "1.0.0", releases, acts),
        new SoftwareBackend(460, 620));
    app.dew.resize(460, 620);
    app.frame();

    auto btn = findNodeByAnchor(app.dew.ui.store, app.dew.root, "whats-new.setting.settings.rendering");
    assert(btn.valid);
    const bx = app.dew.ui.store[btn].x + app.dew.ui.store[btn].w * 0.5f;
    const by = app.dew.ui.store[btn].y + app.dew.ui.store[btn].h * 0.5f;
    app.pointerAndFrame(mouseDown(bx, by));
    app.pointerAndFrame(mouseUp(bx, by));
    assert(settingHits == 1);
    assert(lastSetting == "settings.rendering");
    assert(notesHits == 0); // button hit box must not also fire the card

    auto card = findNodeByAnchor(app.dew.ui.store, app.dew.root, "whats-new.card.Preserve launch theme tint");
    assert(card.valid);
    const cx = app.dew.ui.store[card].x + 24;
    const cy = app.dew.ui.store[card].y + 16;
    app.pointerAndFrame(mouseDown(cx, cy));
    app.pointerAndFrame(mouseUp(cx, cy));
    assert(notesHits == 1);
    assert(lastUrl == "https://example.test/releases/tag/v1.0.0#preserve-launch-theme-tint");
    assert(settingHits == 1);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dew.event : hitTestWindowRole, mouseDown, mouseMove, mouseUp;
    import dew.probe : findNodeByAnchor;
    import dew.units : HitTestRole;
    import dui.app : DuiApp;

    int closeHits;
    WhatsNewActions acts;
    acts.onClose = () @safe { closeHits++; };

    static immutable WhatsNewRelease[] releases = [
        WhatsNewRelease("1.0.0", "Close button hover.", "GitHub",
            "https://example.test/releases/tag/v1.0.0", null),
    ];

    DuiApp app;
    app.init((ref UiBuilder ui) @safe => WhatsNewWindowRoot("Demo", "1.0.0", releases, acts),
        new SoftwareBackend(460, 620));
    app.dew.resize(460, 620);
    app.frame();

    auto closeBtn = findNodeByAnchor(app.dew.ui.store, app.dew.root, "whats-new.close");
    assert(closeBtn.valid);
    const n = app.dew.ui.store[closeBtn];
    assert(n.w >= 32f && n.h >= 32f);
    const cx = n.x + n.w * 0.5f;
    const cy = n.y + n.h * 0.5f;

    assert(hitTestWindowRole(app.dew.ui.store, app.dew.root, cx, cy) == HitTestRole.client);
    assert(hitTestWindowRole(app.dew.ui.store, app.dew.root, 40f, cy) == HitTestRole.caption);

    app.pointerAndFrame(mouseMove(cx, cy));
    assert(app.hoveredNode.valid);
    app.pointerAndFrame(mouseMove(40f, cy));
    assert(!app.hoveredNode.valid || app.hoveredNode.index != closeBtn.index);

    app.pointerAndFrame(mouseMove(cx, cy));
    app.clearHover();
    app.frame();
    assert(!app.hoveredNode.valid);

    app.pointerAndFrame(mouseDown(cx, cy));
    app.pointerAndFrame(mouseUp(cx, cy));
    assert(closeHits == 1);

    // A near-miss just outside the painted close box must not count as the close control.
    app.pointerAndFrame(mouseDown(n.x - 3f, cy));
    app.pointerAndFrame(mouseUp(n.x - 3f, cy));
    assert(closeHits == 1);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;

    static immutable WhatsNewRelease[] releases = [
        WhatsNewRelease("1.0.0", "Hero accent sits under the card.", "GitHub",
            "https://example.test/releases/tag/v1.0.0", null),
    ];

    DuiApp app;
    app.init((ref UiBuilder ui) @safe => WhatsNewWindowRoot("Demo", "1.0.0", releases, WhatsNewActions.init),
        new SoftwareBackend(460, 620));
    app.dew.resize(460, 620);
    app.frame();

    bool sawLeftPill;
    bool sawBottomBar;
    foreach (ref cmd; app.dew.list.cmds)
    {
        if (cmd.op != DrawOp.FillRoundedRect)
            continue;
        if (cmd.w == 3f && cmd.h >= 20f && cmd.x < 40f)
            sawLeftPill = true;
        if (cmd.h >= 3f && cmd.h <= 4f && cmd.w >= 80f)
            sawBottomBar = true;
    }
    assert(!sawLeftPill);
    assert(sawBottomBar);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dew.probe : findNodeByAnchor;
    import dui.app : DuiApp;
    import std.math : fabs;

    static immutable WhatsNewHighlight[] items = [
        WhatsNewHighlight("palette", "Preserve launch theme tint",
            "Theme tokens stay put across startup.", "", ""),
    ];
    static immutable WhatsNewRelease[] releases = [
        WhatsNewRelease("1.0.0", "A quieter launch.", "GitHub",
            "https://example.test/releases/tag/v1.0.0", items),
    ];

    DuiApp wide;
    wide.init((ref UiBuilder ui) @safe => WhatsNewCards("Demo", releases, WhatsNewActions.init),
        new SoftwareBackend(1000, 700));
    wide.dew.resize(1000, 700);
    wide.frame();
    auto wideCard = findNodeByAnchor(wide.dew.ui.store, wide.dew.root,
        "whats-new.card.Preserve launch theme tint");
    assert(wideCard.valid);
    const wideW = wide.dew.ui.store[wideCard].w;
    assert(wideW <= 640.5f);
    assert(wideW >= 600f);
    const wideLeft = wide.dew.ui.store[wideCard].x;
    const wideRight = 1000f - (wideLeft + wideW);
    assert(fabs(wideLeft - wideRight) < 2f);

    DuiApp narrow;
    narrow.init((ref UiBuilder ui) @safe => WhatsNewCards("Demo", releases, WhatsNewActions.init),
        new SoftwareBackend(400, 700));
    narrow.dew.resize(400, 700);
    narrow.frame();
    auto narrowCard = findNodeByAnchor(narrow.dew.ui.store, narrow.dew.root,
        "whats-new.card.Preserve launch theme tint");
    assert(narrowCard.valid);
    const narrowW = narrow.dew.ui.store[narrowCard].w;
    assert(narrowW <= 400.5f);
    assert(narrowW >= 360f);
    assert(narrow.dew.ui.store[narrowCard].x + narrowW <= 400.5f);

    DuiApp popup;
    popup.init((ref UiBuilder ui) @safe => WhatsNewWindowRoot("Demo", "1.0.0", releases, WhatsNewActions.init),
        new SoftwareBackend(460, 620));
    popup.dew.resize(460, 620);
    popup.frame();
    auto popupCard = findNodeByAnchor(popup.dew.ui.store, popup.dew.root,
        "whats-new.card.Preserve launch theme tint");
    assert(popupCard.valid);
    const popupW = popup.dew.ui.store[popupCard].w;
    assert(popupW < 460f);
    assert(popupW >= 400f);
}
