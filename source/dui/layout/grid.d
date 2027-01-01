/// Responsive uniform-width card grid layout helper for `dui`.
module dui.layout.grid;

import dew;
import std.algorithm : max, min;
import std.math : floor;

/**
 * How a `CardGrid` treats leftover space in each cell and in an incomplete row.
 *
 * `expand` (the default) stretches every item to its row height, and a short
 * last row — including a single remaining card — shares the leftover width.
 * `contract` keeps each card at its content height and keeps incomplete-row
 * cards at the same column width as a full row.
 */
enum CardGridFill : ubyte
{
    /// Stretch items to the row cell. A short or single-item row fills leftover width.
    expand,
    /// Keep content size. Incomplete rows keep the column width of a full row.
    contract,
}

/**
 * Lay out peer `cards` into uniform-width rows matching `containerWidth`.
 *
 * Every card sits in a cell. With `CardGridFill.expand`, those cells fill the
 * row height and leftover columns on a short row, so one remaining card grows
 * to the full row. Pass `CardGridFill.contract` when cards should keep their
 * intrinsic height and a short row should keep full-row column widths.
 */
Widget CardGrid(
    Widget[] cards,
    float containerWidth,
    float minCardWidth = 240f,
    float gap = 12f,
    CardGridFill fill = CardGridFill.expand
) @safe
{
    if (!cards.length)
        return Container().width(Length.percent(100)).height(0);

    const effW = containerWidth > 0f ? containerWidth : 720f;
    const effMin = minCardWidth > 80f ? minCardWidth : 240f;
    const effGap = gap >= 0f ? gap : 12f;

    const size_t cols = max(cast(size_t) 1, cast(size_t) floor((effW + effGap) / (effMin + effGap)));
    const bool expand = fill == CardGridFill.expand;

    Widget[] rows;
    for (size_t i = 0; i < cards.length; i += cols)
    {
        const size_t end = min(cards.length, i + cols);
        Widget[] rowKids;
        rowKids.reserve(expand ? (end - i) : cols);
        foreach (j; i .. end)
        {
            auto cell = Container(cards[j]).flexGrow(1);
            if (expand)
                cell = cell.alignItems(AlignItems.Stretch);
            rowKids ~= cell;
        }
        if (!expand)
        {
            const size_t missing = cols - (end - i);
            foreach (_; 0 .. missing)
                rowKids ~= Container().flexGrow(1).height(0);
        }
        auto row = HStack(rowKids)
            .spacing(effGap)
            .width(Length.percent(100));
        if (expand)
            row = row.alignItems(AlignItems.Stretch);
        else
            row = row.alignItems(AlignItems.Start);
        rows ~= row;
    }

    return VStack(rows)
        .spacing(effGap)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

private void collectCardBoxes(ref NodeStore store, NodeId id, ref float[] heights, ref float[] widths) @trusted
{
    if (!id.valid)
        return;
    auto n = store[id];
    if (n.kind == NodeKind.VStack && n.padding == 14f && n.paddingX < 0f)
    {
        heights ~= n.h;
        widths ~= n.w;
    }
    for (auto c = n.firstChild; c.valid; c = store[c].nextSibling)
        collectCardBoxes(store, c, heights, widths);
}

unittest
{
    import dui.app;
    import dui.display.text : Label;
    import dui.layout.stack : Card;
    import std.math : abs;

    DuiApp app;
    app.init((ref UiBuilder ui) {
        Widget[] items = [
            Card(Label("Short")),
            Card(
                Label("Long wrap").wrap(true).width(Length.percent(100)),
                Label("Second line of copy that makes this card taller than its neighbor.").wrap(true).width(Length.percent(100))
            ),
            Card(Label("Mid")),
            Card(Label("Last of four"))
        ];
        return CardGrid(items, 800f, 240f, 12f);
    }, new SoftwareBackend(800, 400));

    app.dew.resize(800, 400);
    app.frame();
    assert(app.dew.list.cmds.length > 0);

    float[] heights;
    float[] widths;
    collectCardBoxes(app.dew.ui.store, app.dew.root, heights, widths);
    assert(heights.length == 4);
    assert(abs(heights[0] - heights[1]) < 1.5f);
    assert(abs(heights[0] - heights[2]) < 1.5f);
    assert(widths[3] > widths[0] * 1.5f);
}

unittest
{
    import dui.app;
    import dui.display.text : Label;
    import dui.layout.stack : Card;
    import std.math : abs;

    DuiApp app;
    app.init((ref UiBuilder ui) {
        Widget[] items = [
            Card(Label("Short")),
            Card(
                Label("Long wrap").wrap(true).width(Length.percent(100)),
                Label("Second line of copy that makes this card taller than its neighbor.").wrap(true).width(Length.percent(100))
            ),
            Card(Label("Mid")),
            Card(Label("Last of four"))
        ];
        return CardGrid(items, 800f, 240f, 12f, CardGridFill.contract);
    }, new SoftwareBackend(800, 400));

    app.dew.resize(800, 400);
    app.frame();

    float[] heights;
    float[] widths;
    collectCardBoxes(app.dew.ui.store, app.dew.root, heights, widths);
    assert(heights.length == 4);
    assert(heights[1] > heights[0] + 8f);
    assert(abs(widths[3] - widths[0]) < 4f);
}
