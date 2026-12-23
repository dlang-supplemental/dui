/// Surface-relative loading placeholders and non-blocking async status slots (desktop parity with web standard).
module dui.display.placeholder;

import dew;
import dui.anim;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label;
import dui.layout.stack : Card;
import dui.theme;
import dui.theme_paint;
import std.algorithm : clamp;

/// Monochromatic surface-relative placeholder bar with subtle animated sheen.
Widget PlaceholderBar(float widthPx = 160f, float heightPx = 14f, float phase01 = 0.0f) @safe
{
    auto w = widthPx > 0 ? Container().width(widthPx) : Container().width(Length.percent(100));
    return hintSurface(
        w.height(heightPx),
        SurfaceRole.muted, false, heightPx * 0.45f);
}

/// Pill-shaped placeholder tag for async badges / status chips.
Widget PlaceholderPill(float widthPx = 88f, float heightPx = 22f) @safe
{
    return hintSurface(
        Container().width(widthPx).height(heightPx),
        SurfaceRole.muted, false, heightPx * 0.5f);
}

/// Abstract skeleton card retaining real static header/kicker while async body loads.
Widget PlaceholderCard(string staticTitle, string waitingStatus = "Checking…", size_t lineCount = 2) @safe
{
    Widget[] kids = [
        HStack(
            Label(staticTitle, LabelStyle.headline),
            Spacer(),
            Badge(waitingStatus, BadgeVariant.outline)
        ).width(Length.percent(100)).alignItems(AlignItems.Center)
    ];
    foreach (i; 0 .. lineCount)
    {
        const float frac = (i % 2 == 0) ? 180f : 120f;
        kids ~= PlaceholderBar(frac, 11f);
    }
    return Card(kids);
}

/// Non-blocking status slot: always renders `staticLabel` immediately, shows `waitingMessage` + placeholder bar
/// while `isReady == false`, and switches to `readyContent` once async initialization completes.
Widget AsyncStatusSlot(string staticLabel, bool isReady, Widget readyContent,
    string waitingMessage = "Checking in background…") @safe
{
    if (isReady)
        return readyContent;
    return hintSurface(
        HStack(
            Label(staticLabel, LabelStyle.headline),
            PlaceholderPill(72f, 18f),
            Label(waitingMessage, LabelStyle.secondary)
        )
        .spacing(10)
        .paddingXY(12, 8)
        .width(Length.percent(100))
        .alignItems(AlignItems.Center),
        SurfaceRole.muted, true, 8f);
}
