/// Two-pane and three-pane split containers (`SplitView`, `SplitPane`, `ThreePane`, `clampPaneWidths`).
module dui.layout.split;

import dew;
import dui.layout.stack : Separator;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : clamp;

/// Contract for any control whose drag interaction requires live compositor re-renders.
interface Resizable
{
    bool isResizing() const @safe @nogc nothrow;
}

private void delegate() @safe @nogc nothrow gLiveResizeNotifier;
private bool gSplitResizing;

/// Register a callback invoked whenever a `SplitPane` or `ThreePane` divider moves during drag.
void setLiveResizeNotifier(void delegate() @safe @nogc nothrow cb) @trusted @nogc nothrow
{
    gLiveResizeNotifier = cb;
}

/// True while the user is actively dragging any `SplitPane` or `ThreePane` divider.
bool isSplitResizing() @trusted @nogc nothrow
{
    return gSplitResizing;
}

private void notifyLiveResize() @trusted @nogc nothrow
{
    if (gLiveResizeNotifier !is null)
        gLiveResizeNotifier();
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
                gSplitResizing = true;
                st.startMouse = coord;
                st.startSize = sizePtr.value;
            }
            else if (ev.phase == PointerPhase.Move && st.dragging)
            {
                const next = clamp(st.startSize + (coord - st.startMouse), minSize, maxSize);
                if (next != sizePtr.value)
                {
                    *sizePtr = next;
                    notifyLiveResize();
                }
            }
            else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
            {
                if (st.dragging && onCommitted !is null)
                    onCommitted(sizePtr.value);
                st.dragging = false;
                gSplitResizing = false;
                notifyLiveResize();
            }
        });

    if (vertical)
        return VStack(sizedFirst, dividerHit, sizedSecond)
            .width(Length.percent(100)).flexGrow(1).alignItems(AlignItems.Stretch);
    return HStack(sizedFirst, dividerHit, sizedSecond)
        .width(Length.percent(100)).flexGrow(1).alignItems(AlignItems.Stretch);
}

private final class ThreePaneDragState
{
    bool dragging;
    float startMouse;
    float startSize;
}

private __gshared ThreePaneDragState[string] gThreePaneDrags;

private ThreePaneDragState threePaneDragStateFor(string key) @trusted
{
    if (auto p = key in gThreePaneDrags)
        return *p;
    auto s = new ThreePaneDragState();
    gThreePaneDrags[key] = s;
    return s;
}

/// Clamp `left` and `right` widths to `[minLeft, maxLeft]` and `[minRight, maxRight]`,
/// then if `left + right + minCenter > total`, shrink `right` first down to `minRight`,
/// then `left` down to `minLeft`.
void clampPaneWidths(float total, ref float left, ref float right,
    float minLeft, float maxLeft, float minRight, float maxRight, float minCenter) @safe pure nothrow @nogc
{
    const hiLeft = maxLeft >= minLeft ? maxLeft : minLeft;
    const hiRight = maxRight >= minRight ? maxRight : minRight;
    left = clamp(left, minLeft, hiLeft);
    right = clamp(right, minRight, hiRight);

    const overflow = left + right + minCenter - total;
    if (overflow <= 0f)
        return;

    const shrinkRight = right - minRight;
    if (overflow <= shrinkRight)
    {
        right -= overflow;
        return;
    }

    right = minRight;
    const rem = overflow - shrinkRight;
    const shrinkLeft = left - minLeft;
    left = rem <= shrinkLeft ? (left - rem) : minLeft;
}

/// Classic three-column shell: left navigation pane, flexible center content, and right context sidebar,
/// separated by two draggable 7px hit-area dividers (`id` keys drag state).
Widget ThreePane(string id, Widget left, Widget center, Widget right,
    ref State!float leftWidth, ref State!float rightWidth,
    float minLeft = 160f, float maxLeft = 480f,
    float minRight = 200f, float maxRight = 520f,
    float minCenter = 240f) @trusted
{
    const hiLeft = maxLeft >= minLeft ? maxLeft : minLeft;
    const hiRight = maxRight >= minRight ? maxRight : minRight;
    auto leftSt = threePaneDragStateFor(id ~ ":left");
    auto rightSt = threePaneDragStateFor(id ~ ":right");
    auto leftPtr = &leftWidth;
    auto rightPtr = &rightWidth;
    const clampedLeft = clamp(leftWidth.value, minLeft, hiLeft);
    const clampedRight = clamp(rightWidth.value, minRight, hiRight);

    auto sizedLeft = Container(left)
        .width(clampedLeft)
        .height(Length.percent(100))
        .clipContent(true);
    auto sizedCenter = Container(center)
        .flexGrow(1)
        .minWidth(0)
        .width(Length.auto_())
        .height(Length.percent(100))
        .clipContent(true);
    auto sizedRight = Container(right)
        .width(clampedRight)
        .height(Length.percent(100))
        .clipContent(true);

    auto leftDividerVisual = hintSurface(
        Container()
            .width(Length.px(1))
            .height(Length.percent(100)),
        SurfaceRole.divider);
    auto leftDividerHit = HStack(leftDividerVisual)
        .width(7)
        .height(Length.percent(100))
        .paddingXY(3, 0)
        .alignItems(AlignItems.Stretch)
        .cursor(CursorShape.ResizeEW)
        .draggable(true)
        .onPointer((PointerEvent ev) @trusted {
            if (ev.phase == PointerPhase.Down)
            {
                leftSt.dragging = true;
                gSplitResizing = true;
                leftSt.startMouse = ev.x;
                leftSt.startSize = leftPtr.value;
            }
            else if (ev.phase == PointerPhase.Move && leftSt.dragging)
            {
                const next = clamp(leftSt.startSize + (ev.x - leftSt.startMouse), minLeft, hiLeft);
                if (next != leftPtr.value)
                {
                    *leftPtr = next;
                    notifyLiveResize();
                }
            }
            else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
            {
                leftSt.dragging = false;
                gSplitResizing = false;
                notifyLiveResize();
            }
        });

    auto rightDividerVisual = hintSurface(
        Container()
            .width(Length.px(1))
            .height(Length.percent(100)),
        SurfaceRole.divider);
    auto rightDividerHit = HStack(rightDividerVisual)
        .width(7)
        .height(Length.percent(100))
        .paddingXY(3, 0)
        .alignItems(AlignItems.Stretch)
        .cursor(CursorShape.ResizeEW)
        .draggable(true)
        .onPointer((PointerEvent ev) @trusted {
            if (ev.phase == PointerPhase.Down)
            {
                rightSt.dragging = true;
                gSplitResizing = true;
                rightSt.startMouse = ev.x;
                rightSt.startSize = rightPtr.value;
            }
            else if (ev.phase == PointerPhase.Move && rightSt.dragging)
            {
                // Right divider drags opposite: moving left makes the right pane wider.
                const next = clamp(rightSt.startSize - (ev.x - rightSt.startMouse), minRight, hiRight);
                if (next != rightPtr.value)
                {
                    *rightPtr = next;
                    notifyLiveResize();
                }
            }
            else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
            {
                rightSt.dragging = false;
                gSplitResizing = false;
                notifyLiveResize();
            }
        });

    return HStack(sizedLeft, leftDividerHit, sizedCenter, rightDividerHit, sizedRight)
        .width(Length.percent(100))
        .flexGrow(1)
        .alignItems(AlignItems.Stretch);
}

unittest
{
    // Normal case: fits comfortably within total.
    float l = 220f, r = 280f;
    clampPaneWidths(1000f, l, r, 160f, 480f, 200f, 520f, 240f);
    assert(l == 220f && r == 280f);

    // Below min and above max limits.
    l = 80f;
    r = 700f;
    clampPaneWidths(1200f, l, r, 160f, 480f, 200f, 520f, 240f);
    assert(l == 160f && r == 520f);

    l = 600f;
    r = 100f;
    clampPaneWidths(1200f, l, r, 160f, 480f, 200f, 520f, 240f);
    assert(l == 480f && r == 200f);

    // Too narrow: shrink right first while leaving left untouched.
    l = 300f;
    r = 360f;
    clampPaneWidths(800f, l, r, 160f, 480f, 200f, 520f, 240f);
    assert(l == 300f && r == 260f);

    // Narrower still: right hits minRight (200), then left shrinks.
    l = 300f;
    r = 360f;
    clampPaneWidths(700f, l, r, 160f, 480f, 200f, 520f, 240f);
    assert(l == 260f && r == 200f);

    // Extremely narrow: both stop at their minimums.
    l = 300f;
    r = 360f;
    clampPaneWidths(400f, l, r, 160f, 480f, 200f, 520f, 240f);
    assert(l == 160f && r == 200f);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;

    State!float leftW = State!float(220f);
    State!float rightW = State!float(260f);

    DuiApp app;
    app.bind(leftW);
    app.bind(rightW);
    app.init((ref UiBuilder ui) {
        return VStack(
            ThreePane(
                "test-shell",
                Container(),
                Container(),
                Container(),
                leftW,
                rightW
            )
        ).width(Length.percent(100)).height(Length.percent(100));
    }, new SoftwareBackend(960, 480));

    app.dew.resize(960, 480);
    app.frame();
    assert(app.dew.list.cmds.length > 0);

    // Left divider starts at x = 220, width = 7 (hit center at x = 223.5).
    app.pointerAndFrame(touchDown(223.5f, 100f));
    app.pointerAndFrame(touchMove(263.5f, 100f));
    app.pointerAndFrame(touchUp(263.5f, 100f));
    assert(leftW.value == 260f);

    // Right divider sits right before the 260px right pane (960 - 260 - 7 = 693, center 696.5).
    // Dragging left by 30px widens the right pane to 290px.
    app.pointerAndFrame(touchDown(696.5f, 100f));
    app.pointerAndFrame(touchMove(666.5f, 100f));
    app.pointerAndFrame(touchUp(666.5f, 100f));
    assert(rightW.value == 290f);
}
