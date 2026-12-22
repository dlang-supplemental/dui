/// Tag cloud and message cards for dui.
module dui.tags;

import dew;
import dui.components : Label;
import dui.controls : Chip;
import dui.status : UiStatus, StatusIcon;
import dui.theme;
import dui.theme_paint;

/// One entry in a `TagCloud`.
struct TagCloudItem
{
    string label;
    /// Optional trailing count, shown as "(n)". Use a negative value to hide it.
    long count = -1;
    bool selected = false;
    /// Optional anchor id placed on the chip (for scroll-to targets).
    string anchor;
}

/// Wrapping cloud of clickable tag chips, for tag-based sections and filters.
/// `onPick` receives the index of the clicked tag (may be null for a read-only cloud).
Widget TagCloud(TagCloudItem[] items, void delegate(size_t index) @safe onPick = null,
    float gap = 6f) @trusted
{
    Widget[] chips;
    foreach (i, it; items)
    {
        const idx = i;
        string text = it.label;
        if (it.count >= 0)
        {
            import std.conv : to;
            text ~= " (" ~ it.count.to!string ~ ")";
        }
        ClickHandler click = null;
        if (onPick !is null)
            click = () @trusted { onPick(idx); };
        auto chip = Chip(text, it.selected, click);
        if (it.anchor.length)
            chip = chip.anchorId(it.anchor);
        chips ~= chip;
    }
    return HStack(chips).spacing(gap).alignItems(AlignItems.Center)
        .flexWrap(FlexWrap.Wrap).width(Length.percent(100));
}

/// A button placed in a `MessageCard` footer.
struct MessageCardAction
{
    string label;
    ClickHandler onClick;
    bool primary = false;
}

private SurfaceRole roleFor(UiStatus s) @safe @nogc pure nothrow
{
    switch (s)
    {
    case UiStatus.warning:
    case UiStatus.stopped:
        return SurfaceRole.alertWarning;
    case UiStatus.error:
        return SurfaceRole.alertDestructive;
    case UiStatus.success:
    case UiStatus.active:
    case UiStatus.ready:
    case UiStatus.running:
        return SurfaceRole.alertSuccess;
    default:
        return SurfaceRole.alertInfo;
    }
}

/// Small colored message card with a status icon, wrapping text, and optional action buttons.
/// Replaces plaintext "[warning] ..." / "[info] ..." lines. `width` fixes the card width
/// (use at least `minWidth`); pass 0 to stretch. Cards in a wrapping row keep `minWidth`.
Widget MessageCard(UiStatus status, const(char)[] title, const(char)[] detail = null,
    MessageCardAction[] actions = null, float width = 280f, float minWidth = 220f) @trusted
{
    import dui.components : StyledButton;
    import dui.theme : ButtonVariant;
    Widget[] head = [
        StatusIcon(status, 16),
        Label(title, LabelStyle.headline).wrap(true).flexGrow(1),
    ];
    Widget[] k = [
        HStack(head).spacing(8).alignItems(AlignItems.Start).width(Length.percent(100)),
    ];
    if (detail.length)
        k ~= Label(detail, LabelStyle.secondary).wrap(true).width(Length.percent(100));
    if (actions.length)
    {
        Widget[] btns;
        foreach (a; actions)
            btns ~= StyledButton(a.label, a.primary ? ButtonVariant.secondary : ButtonVariant.bordered, a.onClick);
        k ~= HStack(btns).spacing(6).alignItems(AlignItems.Center).flexWrap(FlexWrap.Wrap);
    }
    auto body = VStack(k).spacing(6).padding(12).alignItems(AlignItems.Stretch);
    if (width > 0)
        body = body.width(width);
    else
        body = body.width(Length.percent(100));
    body = body.minWidth(minWidth);
    return hintSurface(body, roleFor(status), true, 8f).clipContent(true);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;
    TagCloudItem[] tags = [TagCloudItem("git", 2), TagCloudItem("api", 1, true)];
    size_t picked = size_t.max;
    DuiApp app;
    app.init((ref UiBuilder ui) => VStack(
        TagCloud(tags, (size_t i) @safe { picked = i; }),
        MessageCard(UiStatus.warning, "Combined PATH is approaching the cliff", "Only 386 characters remain.",
            [MessageCardAction("See evidence", null)]),
        MessageCard(UiStatus.info, "PATH exceeds legacy limits", null, null, 0)
    ).spacing(8).padding(12).width(420), new SoftwareBackend(460, 320));
    app.frame();
}
