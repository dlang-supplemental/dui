/// Responsive uniform-width card grid layout helper for `dui`.
module dui.layout.grid;

import dew;
import std.algorithm : max, min;
import std.math : floor;

/**
 * Lay out peer `cards` into uniform-width rows matching `containerWidth`.
 * Invisible flex spacers fill any incomplete trailing row so peer cards keep
 * identical widths instead of stretching awkwardly.
 */
Widget CardGrid(Widget[] cards, float containerWidth, float minCardWidth = 240f, float gap = 12f) @safe
{
    if (!cards.length)
        return Container().width(Length.percent(100)).height(0);

    const effW = containerWidth > 0f ? containerWidth : 720f;
    const effMin = minCardWidth > 80f ? minCardWidth : 240f;
    const effGap = gap >= 0f ? gap : 12f;

    const size_t cols = max(cast(size_t) 1, cast(size_t) floor((effW + effGap) / (effMin + effGap)));

    Widget[] rows;
    for (size_t i = 0; i < cards.length; i += cols)
    {
        const size_t end = min(cards.length, i + cols);
        Widget[] rowKids;
        rowKids.reserve(cols);
        foreach (j; i .. end)
            rowKids ~= Container(cards[j]).flexGrow(1);
        const size_t missing = cols - (end - i);
        foreach (_; 0 .. missing)
            rowKids ~= Container().flexGrow(1).height(0);
        rows ~= HStack(rowKids)
            .spacing(effGap)
            .width(Length.percent(100))
            .alignItems(AlignItems.Stretch);
    }

    return VStack(rows)
        .spacing(effGap)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

unittest
{
    import dui.app;
    import dui.display.text : Label;
import dui.layout.stack : Card;

    DuiApp app;
    app.init((ref UiBuilder ui) {
        Widget[] items;
        foreach (i; 0 .. 5)
            items ~= Card(Label("Card"));
        return CardGrid(items, 800f, 240f, 12f);
    }, new SoftwareBackend(800, 400));

    app.dew.resize(800, 400);
    app.frame();
    assert(app.dew.list.cmds.length > 0);
}
