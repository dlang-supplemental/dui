/**
 * Piped Coupled Companion Side-Window model and visual chrome helpers.
 *
 * A coupled companion window handles a follow-up decision (for example, asking
 * whether to delete an older installation after an upgrade) without blocking
 * access to the parent window:
 * - Emerges smoothly from behind the parent's right edge across a small gap.
 * - Connects visually to the parent with **2 evenly-spaced horizontal pipes**
 *   along the shared vertical edge of the smaller window.
 * - Has **no own window controls** (no min/max/close); the user follows the
 *   dialog flow to return to the parent.
 * - Prevents closing/exiting the parent window until the companion finishes
 *   (`blocksParentExit()`), without freezing parent controls.
 */
module dui.window.coupled_companion;

import dew;
import dui.display.text : Label;
import dui.theme : LabelStyle, ThemeTokens;
import dui.theme_paint : hintCustomPaint, hintSurface, SurfaceRole;
import std.algorithm : clamp, max, min;

/// Simple floating-point rectangle (logical px).
struct CompanionRect
{
    float x = 0f;
    float y = 0f;
    float w = 0f;
    float h = 0f;

    float right() const @safe @nogc pure nothrow { return x + w; }
    float bottom() const @safe @nogc pure nothrow { return y + h; }
}

/// One horizontal pipe connector spanning the gap between parent and companion windows.
struct PipeBridge
{
    float y = 0f;         /// Center Y in screen/logical space
    float xStart = 0f;    /// Left attachment edge
    float xEnd = 0f;      /// Right attachment edge
    float thickness = 6f; /// Pipe height in logical px
}

/// Computed layout for the coupled companion window and its 2 connecting pipes.
struct CompanionGeometry
{
    float x = 0f;
    float y = 0f;
    float w = 0f;
    float h = 0f;
    float gap = 14f;
    bool placedLeft = false;
    float emergeProgress = 1f;
    PipeBridge[2] pipes;
}

/// Compute position and 2 evenly-spaced pipes linking a companion side-window to its parent.
/// When `workAreaRight` is provided and there is not enough room on the right, flips to the left.
CompanionGeometry computeCompanionGeometry(
    CompanionRect parent,
    float companionW,
    float companionH,
    float gap = 14f,
    float emergeProgress = 1f,
    float pipeThickness = 6f,
    float workAreaLeft = -1e9f,
    float workAreaRight = 1e9f,
) @safe @nogc pure nothrow
{
    CompanionGeometry g;
    g.w = companionW > 0f ? companionW : 320f;
    g.h = companionH > 0f ? companionH : 220f;
    g.gap = gap >= 0f ? gap : 14f;
    g.emergeProgress = clamp(emergeProgress, 0f, 1f);

    const bool fitsRight = (parent.right() + g.gap + g.w) <= workAreaRight;
    const bool fitsLeft = (parent.x - g.gap - g.w) >= workAreaLeft;
    g.placedLeft = !fitsRight && fitsLeft;

    // Vertically align to parent center so the smaller edge overlaps cleanly.
    g.y = parent.y + (parent.h - g.h) * 0.5f;

    // Slide smoothly out from behind the parent window as emergeProgress goes 0 -> 1.
    if (!g.placedLeft)
    {
        const float hiddenX = parent.right() - g.w;
        const float targetX = parent.right() + g.gap;
        g.x = hiddenX + (targetX - hiddenX) * g.emergeProgress;
    }
    else
    {
        const float hiddenX = parent.x;
        const float targetX = parent.x - g.gap - g.w;
        g.x = hiddenX + (targetX - hiddenX) * g.emergeProgress;
    }

    // Evenly space 2 pipes along the shared edge of the smaller window's overlap span.
    const float overlapTop = max(parent.y, g.y);
    const float overlapBottom = min(parent.bottom(), g.y + g.h);
    const float spanTop = overlapBottom > overlapTop ? overlapTop : g.y;
    const float spanH = overlapBottom > overlapTop ? (overlapBottom - overlapTop) : min(parent.h, g.h);

    const float pLeft = g.placedLeft ? (g.x + g.w) : parent.right();
    const float pRight = g.placedLeft ? parent.x : g.x;
    const float y1 = spanTop + spanH / 3.0f;
    const float y2 = spanTop + (spanH * 2.0f) / 3.0f;

    g.pipes[0] = PipeBridge(y1, pLeft, pRight, pipeThickness);
    g.pipes[1] = PipeBridge(y2, pLeft, pRight, pipeThickness);
    return g;
}

/// Lifecycle controller for a non-blocking, exit-guarded coupled companion window.
final class CoupledCompanionController
{
    bool isOpen;
    bool isCompleted;
    string resultAction;
    float emergeProgress = 0f;
    float pulseTimer = 0f; /// >0 while highlighting the companion after blocked parent-close attempt
    float gap = 14f;
    void delegate() @trusted onFocusCompanion;
    void delegate(string action) @trusted onCompleted;

    /// Open (or re-focus) the coupled companion dialog.
    void open(bool startCollapsed = true) @trusted
    {
        isOpen = true;
        isCompleted = false;
        resultAction = "";
        emergeProgress = startCollapsed ? 0f : 1f;
        pulseTimer = 0f;
    }

    /// Advance slide-out emergence animation and blocked-exit pulse timer.
    /// Returns true while still animating.
    bool tick(float dtMs) @safe @nogc pure nothrow
    {
        bool animating = false;
        if (isOpen && !isCompleted && emergeProgress < 1f)
        {
            emergeProgress = clamp(emergeProgress + dtMs / 240f, 0f, 1f);
            animating = true;
        }
        else if (isCompleted && emergeProgress > 0f)
        {
            emergeProgress = clamp(emergeProgress - dtMs / 180f, 0f, 1f);
            animating = true;
            if (emergeProgress <= 0f)
                isOpen = false;
        }
        if (pulseTimer > 0f)
        {
            pulseTimer = max(0f, pulseTimer - dtMs);
            animating = true;
        }
        return animating;
    }

    /// Parent stays interactive, but cannot exit while companion dialog is still unfinished.
    bool blocksParentExit() const @safe @nogc pure nothrow
    {
        return isOpen && !isCompleted;
    }

    /// Call from the parent window's close/exit handler. Returns true if close was allowed.
    bool requestParentClose() @trusted
    {
        if (!blocksParentExit())
            return true;
        pulseTimer = 600f;
        if (onFocusCompanion !is null)
            onFocusCompanion();
        return false;
    }

    /// Complete the companion dialog flow, returning control cleanly to the parent window.
    void complete(string action) @trusted
    {
        if (isCompleted)
            return;
        isCompleted = true;
        resultAction = action;
        pulseTimer = 0f;
        if (onCompleted !is null)
            onCompleted(action);
    }
}

/// Companion header chrome with NO window controls (user completes the flow to return).
Widget CoupledCompanionChrome(string title, Widget body, string badgeLabel = "") @trusted
{
    Widget[] headerKids = [
        Label(title, LabelStyle.headline).flexGrow(1),
    ];
    if (badgeLabel.length)
        headerKids ~= Label(badgeLabel, LabelStyle.caption);

    auto header = hintSurface(
        HStack(headerKids)
            .spacing(8)
            .paddingXY(14, 10)
            .width(Length.percent(100))
            .alignItems(AlignItems.Center),
        SurfaceRole.titleBar, false
    );
    return hintSurface(
        VStack(header, body)
            .spacing(0)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .clipContent(true)
            .alignItems(AlignItems.Stretch),
        SurfaceRole.card, true, 10f
    );
}

/// Lightweight custom-painted 2-pipe horizontal visual linking two adjacent surfaces.
Widget PipeBridgeVisual(float gapWidth = 18f, float heightPx = 120f, bool pulsed = false) @trusted
{
    auto w = Container().width(gapWidth).height(heightPx);
    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @trusted
    {
        const float p1 = y + bh / 3.0f;
        const float p2 = y + (bh * 2.0f) / 3.0f;
        const float thick = 6f;
        const ColorRgba pipeColor = pulsed ? tokens.colors.accent : tokens.colors.controlBorder;
        const ColorRgba sheen = pulsed ? ColorRgba.rgba(255, 255, 255, 110) : ColorRgba.rgba(255, 255, 255, 45);
        foreach (py; [p1, p2])
        {
            list.fillRect(x, py - thick * 0.5f, bw, thick, pipeColor);
            list.fillRect(x, py - thick * 0.5f + 1f, bw, 1.5f, sheen);
        }
    });
}

unittest
{
    // Right-side placement with 2 evenly-spaced pipes along the smaller window (companion).
    const parent = CompanionRect(100, 100, 520, 420);
    auto g = computeCompanionGeometry(parent, 320, 240, 14f, 1f);
    assert(!g.placedLeft);
    assert(g.x == 634f); // 100 + 520 + 14
    assert(g.y == 190f); // centered: 100 + (420 - 240) / 2
    assert(g.pipes[0].xStart == 620f && g.pipes[0].xEnd == 634f);
    assert(g.pipes[0].y > g.y && g.pipes[0].y < g.pipes[1].y && g.pipes[1].y < g.y + g.h);
    // Even spacing: top gap == middle gap == bottom gap == 80px.
    assert(g.pipes[0].y - g.y == 80f);
    assert(g.pipes[1].y - g.pipes[0].y == 80f);
    assert((g.y + g.h) - g.pipes[1].y == 80f);

    // Emergence animation starts tucked behind parent right edge.
    auto tucked = computeCompanionGeometry(parent, 320, 240, 14f, 0f);
    assert(tucked.x == parent.right() - 320f);

    // Flips left cleanly when right edge hits work area boundary (and left side fits).
    const parentNearRight = CompanionRect(500, 100, 520, 420);
    auto flipped = computeCompanionGeometry(parentNearRight, 320, 240, 14f, 1f, 6f, 0f, 1100f);
    assert(flipped.placedLeft);
    assert(flipped.x == 500f - 14f - 320f);

    // Controller blocks parent exit only while open & incomplete; focuses companion on blocked close.
    auto c = new CoupledCompanionController();
    bool focused;
    string doneAction;
    c.onFocusCompanion = () @trusted { focused = true; };
    c.onCompleted = (string act) @trusted { doneAction = act; };

    assert(c.requestParentClose());
    c.open(true);
    assert(c.blocksParentExit());
    assert(!c.requestParentClose());
    assert(focused);
    assert(c.pulseTimer > 0f);
    assert(c.tick(120f));
    assert(c.emergeProgress > 0f && c.emergeProgress < 1f);
    c.complete("keep");
    assert(doneAction == "keep");
    assert(!c.blocksParentExit());
    assert(c.requestParentClose());
}
