/// Reusable live brand / historical app icon picker (`IconBrandPicker`).
module dui.controls.icon_picker;

import dew;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label, VectorIcon;
import dui.layout.stack : Card, SectionHeader;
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
    /// Optional absolute or exe-relative `.ico` file applied live via `applyWindowIconFromIco` / `updateStartMenuShortcutIcons`.
    string icoPath;
}

private ClickHandler makeIconChoiceClick(void delegate(string) @safe onPick, string id) @safe
{
    return () @safe {
        if (onPick !is null)
            onPick(id);
    };
}

/// Interactive horizontal wrapping grid of full-color app icon cards with active highlight.
Widget IconBrandPicker(const(AppIconChoice)[] choices, string activeId,
    void delegate(string id) @safe onPick, float maxWidth = 560f) @trusted
{
    Widget[] cards;
    cards.length = choices.length;
    foreach (i, ref ch; choices)
    {
        const bool isActive = ch.id == activeId;
        const string badgeText = isActive ? "Active" : (ch.badge.length ? ch.badge : "Select");
        auto cardBody = VStack(
            ch.glyph !is null ? VectorIcon(ch.glyph, 56) : Container().width(56).height(56),
            Label(ch.title, LabelStyle.headline).margin(0),
            ch.subtitle.length
                ? Label(ch.subtitle, LabelStyle.caption).wrap(true).width(168).margin(0)
                : Container().height(0),
            Badge(badgeText, isActive ? BadgeVariant.accent : BadgeVariant.outline)
        ).spacing(6)
            .padding(14)
            .width(196)
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(makeIconChoiceClick(onPick, ch.id));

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
        AppIconChoice("current", "Current", "Primary mark", "v1", &dummyA, ""),
        AppIconChoice("legacy", "Archived", "Original mark", "history", &dummyB, ""),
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
    layoutTree(b.store, picker.id, 600, 200);
    size_t idx = 0;
    for (auto c = b.store[picker.id].firstChild; c.valid; c = b.store[c].nextSibling)
    {
        if (idx == 1 && b.store[c].onClick !is null)
            b.store[c].onClick();
        idx++;
    }
    assert(idx == 2);
    assert(picked == "legacy");
}
