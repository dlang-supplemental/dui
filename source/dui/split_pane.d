/// Draggable horizontal / vertical split pane with persisted divider size.
module dui.split_pane;

import dew;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : clamp;

private final class SplitDragState
{
    bool dragging;
    float startMouse;
    float startSize;
}

private __gshared SplitDragState[string] gSplitDrags;

private SplitDragState dragStateFor(string id) @trusted
{
    if (auto p = id in gSplitDrags)
        return *p;
    auto s = new SplitDragState();
    gSplitDrags[id] = s;
    return s;
}

/// Horizontal or vertical two-pane layout with a draggable divider (`id` persists drag state).
Widget SplitPane(string id, Widget firstPane, Widget secondPane, ref State!float firstSize,
    bool vertical = false, float minSize = 120f, float maxSize = 560f,
    void delegate(float) @safe onCommitted = null) @trusted
{
    auto st = dragStateFor(id);
    auto sizePtr = &firstSize;
    const clamped = clamp(firstSize.value, minSize, maxSize);
    auto sizedFirst = vertical
        ? Container(firstPane).width(Length.percent(100)).height(clamped).clipContent(true)
        : Container(firstPane).width(clamped).height(Length.percent(100)).clipContent(true);
    auto sizedSecond = Container(secondPane)
        .flexGrow(1)
        .width(vertical ? Length.percent(100) : Length.auto_())
        .height(vertical ? Length.auto_() : Length.percent(100))
        .clipContent(true);

    auto dividerVisual = hintSurface(
        Container()
            .width(vertical ? Length.percent(100) : Length.px(1))
            .height(vertical ? Length.px(1) : Length.percent(100)),
        SurfaceRole.divider);

    auto dividerHit = (vertical
            ? VStack(dividerVisual).width(Length.percent(100)).height(7).paddingXY(0, 3)
            : HStack(dividerVisual).width(7).height(Length.percent(100)).paddingXY(3, 0))
        .alignItems(AlignItems.Stretch)
        .cursor(vertical ? CursorShape.ResizeNS : CursorShape.ResizeEW)
        .draggable(true)
        .onPointer((PointerEvent ev) @trusted {
            const coord = vertical ? ev.y : ev.x;
            if (ev.phase == PointerPhase.Down)
            {
                st.dragging = true;
                st.startMouse = coord;
                st.startSize = sizePtr.value;
            }
            else if (ev.phase == PointerPhase.Move && st.dragging)
            {
                const next = clamp(st.startSize + (coord - st.startMouse), minSize, maxSize);
                if (next != sizePtr.value)
                    *sizePtr = next;
            }
            else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
            {
                if (st.dragging && onCommitted !is null)
                    onCommitted(sizePtr.value);
                st.dragging = false;
            }
        });

    if (vertical)
        return VStack(sizedFirst, dividerHit, sizedSecond)
            .width(Length.percent(100)).flexGrow(1).alignItems(AlignItems.Stretch);
    return HStack(sizedFirst, dividerHit, sizedSecond)
        .width(Length.percent(100)).flexGrow(1).alignItems(AlignItems.Stretch);
}
