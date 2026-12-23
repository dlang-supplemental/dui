/// Classic three-pane desktop shell with two draggable dividers.
module dui.three_pane;

import dew;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : clamp;

private final class ThreePaneDragState
{
    bool dragging;
    float startMouse;
    float startSize;
}

private __gshared ThreePaneDragState[string] gThreePaneDrags;

private ThreePaneDragState dragStateFor(string key) @trusted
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
    auto leftSt = dragStateFor(id ~ ":left");
    auto rightSt = dragStateFor(id ~ ":right");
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
                leftSt.startMouse = ev.x;
                leftSt.startSize = leftPtr.value;
            }
            else if (ev.phase == PointerPhase.Move && leftSt.dragging)
            {
                const next = clamp(leftSt.startSize + (ev.x - leftSt.startMouse), minLeft, hiLeft);
                if (next != leftPtr.value)
                    *leftPtr = next;
            }
            else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
            {
                leftSt.dragging = false;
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
                rightSt.startMouse = ev.x;
                rightSt.startSize = rightPtr.value;
            }
            else if (ev.phase == PointerPhase.Move && rightSt.dragging)
            {
                // Right divider drags opposite: moving left makes the right pane wider.
                const next = clamp(rightSt.startSize - (ev.x - rightSt.startMouse), minRight, hiRight);
                if (next != rightPtr.value)
                    *rightPtr = next;
            }
            else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
            {
                rightSt.dragging = false;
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
