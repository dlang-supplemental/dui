/// Reusable live brand / historical app icon picker (`IconBrandPicker`).
module dui.controls.icon_picker;

import dew;
import dui.controls.button : StyledButton;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label, VectorIcon;
import dui.icons_lucide : lucideCheck;
import dui.theme;
import dui.theme_paint;

/// One selectable app icon variant (brand mark, historical archive, or themed tile).
struct AppIconChoice
{
    string id;
    string title;
    string subtitle;
    string badge;
    const(IconGlyph)* glyph;
    /// Optional absolute or exe-relative `.ico` file applied live via `applyWindowIconFromIco` / `updateAppShortcutIcons`.
    string icoPath;
}

/// Optional busy/status customization for `IconBrandPicker`.
struct IconBrandPickerOptions
{
    string pendingId;
    bool busy;
    float maxWidth = 560f;
    string activeActionLabel = "Active Icon";
    string selectActionLabel = "Use This Icon";
    string applyingActionLabel = "Applying…";
}

private ClickHandler makeIconChoiceClick(void delegate(string) @safe onPick, string id, bool enabled) @safe
{
    return () @safe {
        if (enabled && onPick !is null)
            onPick(id);
    };
}

/// Interactive horizontal wrapping grid of full-color app icon cards with active highlight and explicit action buttons.
Widget IconBrandPicker(const(AppIconChoice)[] choices, string activeId,
    void delegate(string id) @safe onPick, float maxWidth = 560f) @trusted
{
    IconBrandPickerOptions opts;
    opts.maxWidth = maxWidth;
    return IconBrandPicker(choices, activeId, onPick, opts);
}

/// Interactive icon picker supporting busy/pending feedback while shortcuts refresh asynchronously.
Widget IconBrandPicker(const(AppIconChoice)[] choices, string activeId,
    void delegate(string id) @safe onPick, IconBrandPickerOptions opts) @trusted
{
    Widget[] cards;
    cards.length = choices.length;
    foreach (i, ref ch; choices)
    {
        const bool isActive = ch.id == activeId;
        const bool isPending = opts.busy && ch.id == opts.pendingId;
        const bool canPick = !opts.busy && !isActive;
        auto onPickClick = makeIconChoiceClick(onPick, ch.id, canPick);

        Widget[] topRowKids;
        if (ch.badge.length)
            topRowKids ~= Badge(ch.badge, BadgeVariant.outline);
        topRowKids ~= Spacer();
        if (isPending)
            topRowKids ~= Badge("Applying…", BadgeVariant.secondary);
        else if (isActive)
            topRowKids ~= Badge("Active", BadgeVariant.accent);

        Widget actionBtn;
        if (isPending)
        {
            actionBtn = StyledButton(opts.applyingActionLabel, ButtonVariant.secondary, null, true)
                .width(Length.percent(100));
        }
        else if (isActive)
        {
            actionBtn = HStack(
                VectorIcon(lucideCheck(), 14),
                Label(opts.activeActionLabel, LabelStyle.caption).margin(0)
            ).spacing(6)
                .paddingXY(12, 7)
                .width(Length.percent(100))
                .justifyContent(JustifyContent.Center)
                .alignItems(AlignItems.Center);
            actionBtn = hintSurface(actionBtn, SurfaceRole.listRowSelected, true, 6f);
        }
        else
        {
            actionBtn = StyledButton(opts.selectActionLabel, ButtonVariant.secondary, onPickClick, opts.busy)
                .width(Length.percent(100));
        }

        auto previewBox = hintSurface(
            Container(
                ch.glyph !is null ? VectorIcon(ch.glyph, 60) : Container().width(60).height(60)
            ).padding(10).alignItems(AlignItems.Center).justifyContent(JustifyContent.Center),
            SurfaceRole.card,
            true,
            12f
        );

        auto cardBody = VStack(
            HStack(topRowKids).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center),
            previewBox,
            Label(ch.title, LabelStyle.headline).margin(0),
            ch.subtitle.length
                ? Label(ch.subtitle, LabelStyle.caption).wrap(true).width(184).margin(0)
                : Container().height(0),
            actionBtn
        ).spacing(8)
            .padding(14)
            .width(216)
            .alignItems(AlignItems.Center)
            .focusable(canPick)
            .touchFriendly(true)
            .cursor(canPick ? CursorShape.Pointer : CursorShape.Default)
            .onClick(onPickClick);

        cards[i] = hintSurface(cardBody, isActive ? SurfaceRole.listRowSelected : SurfaceRole.muted, true, 10f);
    }

    return HStack(cards)
        .spacing(12)
        .flexWrap(FlexWrap.Wrap)
        .width(Length.percent(100))
        .marginTop(4f)
        .marginBottom(4f)
        .alignItems(AlignItems.Start);
}

unittest
{
    import dew.layout : layoutTree;

    static immutable IconGlyph dummyA = IconGlyph("a", 24f, []);
    static immutable IconGlyph dummyB = IconGlyph("b", 24f, []);
    AppIconChoice[] choices = [
        AppIconChoice("current", "Current", "Primary mark", "Default", &dummyA, ""),
        AppIconChoice("legacy", "Archived", "Original mark", "Classic", &dummyB, ""),
    ];
    string picked;
    UiBuilder b;
    ThemePaintHints hints;
    beginUi(b);
    beginPaintHints(hints);
    scope (exit)
    {
        endPaintHints();
        endUi();
    }
    auto picker = IconBrandPicker(choices, "current", (string id) @safe { picked = id; });
    layoutTree(b.store, picker.id, 600, 260);
    size_t idx = 0;
    for (auto c = b.store[picker.id].firstChild; c.valid; c = b.store[c].nextSibling)
    {
        if (idx == 0 && b.store[c].onClick !is null)
            b.store[c].onClick(); // active card should be a no-op
        idx++;
    }
    assert(idx == 2);
    assert(picked == "");

    idx = 0;
    for (auto c = b.store[picker.id].firstChild; c.valid; c = b.store[c].nextSibling)
    {
        if (idx == 1 && b.store[c].onClick !is null)
            b.store[c].onClick();
        idx++;
    }
    assert(picked == "legacy");

    // Busy state must block clicks on inactive cards.
    picked = "";
    IconBrandPickerOptions opts;
    opts.busy = true;
    opts.pendingId = "legacy";
    auto busyPicker = IconBrandPicker(choices, "current", (string id) @safe { picked = id; }, opts);
    layoutTree(b.store, busyPicker.id, 600, 260);
    idx = 0;
    for (auto c = b.store[busyPicker.id].firstChild; c.valid; c = b.store[c].nextSibling)
    {
        if (idx == 1 && b.store[c].onClick !is null)
            b.store[c].onClick();
        idx++;
    }
    assert(picked == "");
}
