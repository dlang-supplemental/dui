/// Two-mode scrollbar component, live thumb drag, and browser-style middle-click autoscroll.
module dui.scrollbar;

import core.time : MonoTime;
import dew;
import dew.layout : shiftSubtree;
import dui.overlay : maxScrollYFor;
import dui.theme;
import std.algorithm : clamp, max, min;
import std.math : fabs;

enum ScrollbarStyle : ubyte
{
    /// Thin bar inset from window edge; smoothly expands when cursor approaches.
    proximityExpand,
    /// Medium rounded pill hidden at rest; fades in during scroll or edge hover (macOS style).
    macOsOverlay,
}

struct ScrollbarTrackState
{
    NodeId scrollNode;
    float x, y, w, h;        // ScrollView viewport
    float maxScroll = 0;
    float hoverWeight = 0;   // 0..1 proximity expansion
    float visibility = 1;    // 0..1 opacity (used by macOsOverlay)
    bool dragging;
    float dragStartMouseY = 0;
    float dragStartScrollY = 0;
    MonoTime lastActivity;
}

/// Active middle-click pan / autoscroll state for a content `ScrollView`.
struct AutoScrollState
{
    bool active;
    NodeId scrollNode;
    float originX = 0;
    float originY = 0;
    float curX = 0;
    float curY = 0;
    float subpixelRem = 0;
    bool heldDrag;
    MonoTime lastTick;
}

/// Active linear smooth-scroll transition for wheel-tick scrolling.
struct SmoothScrollAnim
{
    bool active;
    NodeId scrollNode;
    float startScrollY = 0;
    float targetScrollY = 0;
    float elapsedMs = 0;
    float durationMs = 100.0f;
    MonoTime lastTick;
}

/// Manages hit-testing, proximity expansion, macOS auto-hide visibility, live thumb dragging,
/// browser-style middle-click autoscroll, and optional smooth linear wheel transitions.
struct ScrollbarController
{
    ScrollbarStyle style = ScrollbarStyle.proximityExpand;
    /// Safe inset from right window edge so users never accidentally grab window resize borders.
    float edgeInset = 6.0f;
    float proximityZone = 22.0f;
    /// When true, wheel ticks interpolate linearly over `smoothWheelDurationMs` instead of jumping.
    bool smoothWheelEnabled = false;
    float smoothWheelDurationMs = 100.0f;

    private ScrollbarTrackState[] _tracks;
    private ScrollbarTrackState[] _scratchTracks;
    private SmoothScrollAnim[] _smoothScrolls;
    private int _dragIdx = -1;
    private AutoScrollState _auto;

    bool hasSmoothScroll() const @safe @nogc pure nothrow
    {
        foreach (ref a; _smoothScrolls)
            if (a.active)
                return true;
        return false;
    }

    void cancelSmoothScroll(NodeId onlyNode = NodeId.init) @safe @nogc nothrow
    {
        foreach (ref a; _smoothScrolls)
        {
            if (!onlyNode.valid || a.scrollNode.index == onlyNode.index)
                a.active = false;
        }
    }

    /// Start or accumulate a linear smooth wheel scroll on the innermost `ScrollView` under `(x, y)`.
    bool smoothWheelScroll(ref NodeStore store, float x, float y, float deltaY,
        float durationMs = 100.0f) @safe nothrow
    {
        NodeId best;
        foreach (i, ref n; store.nodes)
        {
            if (n.kind != NodeKind.ScrollView)
                continue;
            if (x >= n.x && x <= n.x + n.w && y >= n.y && y <= n.y + n.h)
                best = NodeId(cast(uint) i);
        }
        if (!best.valid)
            return false;
        const float maxS = maxScrollYFor(store, best);
        if (maxS <= 0.01f)
            return false;
        const float curY = store[best].scrollY;
        const float dur = durationMs > 1.0f ? durationMs : 100.0f;
        const now = MonoTime.currTime;
        foreach (ref a; _smoothScrolls)
        {
            if (a.active && a.scrollNode.index == best.index)
            {
                const float nextTarget = clamp(a.targetScrollY + deltaY, 0.0f, maxS);
                if (fabs(nextTarget - curY) < 0.01f && fabs(nextTarget - a.targetScrollY) < 0.01f)
                    return false;
                a.startScrollY = curY;
                a.targetScrollY = nextTarget;
                a.elapsedMs = 0.0f;
                a.durationMs = dur;
                a.lastTick = now;
                return true;
            }
        }
        const float target = clamp(curY + deltaY, 0.0f, maxS);
        if (fabs(target - curY) < 0.01f)
            return false;
        foreach (ref a; _smoothScrolls)
        {
            if (!a.active)
            {
                a = SmoothScrollAnim(true, best, curY, target, 0.0f, dur, now);
                return true;
            }
        }
        _smoothScrolls ~= SmoothScrollAnim(true, best, curY, target, 0.0f, dur, now);
        return true;
    }

    /// Advance all active linear smooth-scroll animations.
    bool tickSmoothScroll(ref NodeStore store, float dtOverrideMs = -1) @safe nothrow
    {
        bool anyMoved = false;
        const now = MonoTime.currTime;
        foreach (ref a; _smoothScrolls)
        {
            if (!a.active)
                continue;
            if (!a.scrollNode.valid || a.scrollNode.index >= store.length
                || store[a.scrollNode].kind != NodeKind.ScrollView)
            {
                a.active = false;
                continue;
            }
            float dtMs = dtOverrideMs > 0
                ? dtOverrideMs
                : (cast(float)(now - a.lastTick).total!"usecs" / 1000.0f);
            a.lastTick = now;
            if (dtMs < 0.0f)
                dtMs = 0.0f;
            if (dtMs > 50.0f)
                dtMs = 50.0f;
            a.elapsedMs += dtMs;
            const float t = clamp(a.elapsedMs / max(1.0f, a.durationMs), 0.0f, 1.0f);
            const float nextY = a.startScrollY + (a.targetScrollY - a.startScrollY) * t;
            applyScrollY(store, a.scrollNode, nextY);
            anyMoved = true;
            if (t >= 1.0f)
                a.active = false;
        }
        return anyMoved;
    }

    bool isDragging() const @safe @nogc pure nothrow
    {
        return _dragIdx >= 0;
    }

    bool isAutoScrolling() const @safe @nogc pure nothrow
    {
        return _auto.active;
    }

    void cancelAutoScroll() @safe @nogc nothrow
    {
        _auto = AutoScrollState.init;
    }

    /// True if pointer move changed scrollbar proximity weight visibly enough to merit a repaint.
    bool hoverProximityChanged(float mouseX, float mouseY) const @safe @nogc pure nothrow
    {
        foreach (ref t; _tracks)
        {
            const rightEdge = t.x + t.w - edgeInset;
            const dist = (mouseX >= 0 && mouseY >= t.y && mouseY <= t.y + t.h)
                ? (rightEdge - mouseX)
                : 999.0f;
            float targetW = 0.0f;
            if (t.dragging || (mouseX <= t.x + t.w && dist <= proximityZone && dist >= -edgeInset))
                targetW = clamp(1.0f - max(0.0f, dist) / proximityZone, 0.25f, 1.0f);
            if (fabs(targetW - t.hoverWeight) > 0.02f)
                return true;
        }
        return false;
    }

    void notifyScrollActivity(float mouseX, float mouseY) @safe nothrow
    {
        const now = MonoTime.currTime;
        foreach (ref t; _tracks)
        {
            if (mouseX >= t.x && mouseX <= t.x + t.w && mouseY >= t.y && mouseY <= t.y + t.h)
            {
                t.lastActivity = now;
                t.visibility = 1.0f;
            }
        }
    }

    bool hasActiveAnimations() const @safe nothrow
    {
        if (_auto.active || hasSmoothScroll())
            return true;
        if (style != ScrollbarStyle.macOsOverlay)
            return false;
        const now = MonoTime.currTime;
        foreach (ref t; _tracks)
        {
            if (t.maxScroll <= 0)
                continue;
            const idleMs = (now - t.lastActivity).total!"msecs";
            if (t.visibility > 0.01f && idleMs >= 800)
                return true;
        }
        return false;
    }

    void tickFade() @safe nothrow
    {
        if (style != ScrollbarStyle.macOsOverlay)
            return;
        const now = MonoTime.currTime;
        foreach (ref t; _tracks)
        {
            if (t.dragging || t.hoverWeight > 0.5f)
            {
                t.visibility = 1.0f;
                t.lastActivity = now;
                continue;
            }
            const idleMs = (now - t.lastActivity).total!"msecs";
            if (idleMs > 900)
                t.visibility = max(0.0f, 1.0f - cast(float)(idleMs - 900) / 300.0f);
        }
    }

    /// Advance sticky/held middle-click autoscroll using elapsed wall clock; shifts children in place.
    bool tickAutoScroll(ref NodeStore store, float dtOverrideMs = -1) @safe nothrow
    {
        if (!_auto.active)
            return false;
        if (!_auto.scrollNode.valid || _auto.scrollNode.index >= store.length
            || store[_auto.scrollNode].kind != NodeKind.ScrollView)
        {
            cancelAutoScroll();
            return false;
        }

        const now = MonoTime.currTime;
        float dtSec = dtOverrideMs > 0
            ? (dtOverrideMs / 1000.0f)
            : (cast(float)(now - _auto.lastTick).total!"usecs" / 1_000_000.0f);
        _auto.lastTick = now;
        dtSec = clamp(dtSec, 0.001f, 0.05f);

        enum float deadzone = 12.0f;
        const float dy = _auto.curY - _auto.originY;
        const float absDy = fabs(dy);
        if (absDy <= deadzone)
        {
            _auto.subpixelRem = 0;
            return false;
        }

        const float eff = absDy - deadzone;
        const float speed = min(3200.0f, eff * 5.0f + eff * eff * 0.065f);
        const float signedDelta = (dy > 0 ? 1.0f : -1.0f) * speed * dtSec + _auto.subpixelRem;
        const float maxS = maxScrollYFor(store, _auto.scrollNode);
        const float oldS = store[_auto.scrollNode].scrollY;
        const float target = clamp(oldS + signedDelta, 0.0f, maxS);
        const float applied = target - oldS;
        _auto.subpixelRem = (target == 0.0f || target == maxS) ? 0.0f : (signedDelta - applied);

        if (fabs(applied) < 0.01f)
            return false;

        applyScrollY(store, _auto.scrollNode, target);
        notifyScrollActivity(_auto.originX, _auto.originY);
        return true;
    }

    /// Update tracked `ScrollView` rects and paint scrollbars + autoscroll origin reticle into `list`.
    void paint(ref NodeStore store, ref DisplayList list, const ref ThemeColors c,
        float mouseX, float mouseY) @trusted
    {
        _scratchTracks.length = 0;
        _scratchTracks.assumeSafeAppend();
        const now = MonoTime.currTime;
        foreach (i, ref n; store.nodes)
        {
            if (n.kind != NodeKind.ScrollView || n.h < 24 || n.w < 24)
                continue;
            const nid = NodeId(cast(uint) i);
            const maxS = maxScrollYFor(store, nid);
            if (maxS <= 1.0f)
                continue;

            ScrollbarTrackState ts;
            ts.scrollNode = nid;
            ts.x = n.x;
            ts.y = n.y;
            ts.w = n.w;
            ts.h = n.h;
            ts.maxScroll = maxS;
            ts.lastActivity = now;
            foreach (ref old; _tracks)
            {
                if (old.scrollNode.index == nid.index)
                {
                    ts.dragging = old.dragging;
                    ts.dragStartMouseY = old.dragStartMouseY;
                    ts.dragStartScrollY = old.dragStartScrollY;
                    ts.lastActivity = old.lastActivity;
                    ts.visibility = old.visibility;
                    break;
                }
            }

            const rightEdge = ts.x + ts.w - edgeInset;
            const dist = (mouseX >= 0 && mouseY >= ts.y && mouseY <= ts.y + ts.h)
                ? (rightEdge - mouseX)
                : 999.0f;
            if (ts.dragging || (mouseX <= ts.x + ts.w && dist <= proximityZone && dist >= -edgeInset))
            {
                ts.hoverWeight = clamp(1.0f - max(0.0f, dist) / proximityZone, 0.25f, 1.0f);
                if (style == ScrollbarStyle.macOsOverlay)
                {
                    ts.visibility = 1.0f;
                    ts.lastActivity = now;
                }
            }
            else
            {
                ts.hoverWeight = 0.0f;
            }
            _scratchTracks ~= ts;
        }
        auto tmp = _tracks;
        _tracks = _scratchTracks;
        _scratchTracks = tmp;
        tickFade();

        foreach (ref t; _tracks)
        {
            ref Node sv = store[t.scrollNode];
            const float scrollRatio = clamp(sv.scrollY / t.maxScroll, 0.0f, 1.0f);
            const float viewRatio = clamp(t.h / (t.h + t.maxScroll), 0.08f, 1.0f);
            const float trackY = t.y + 4;
            const float trackH = max(16.0f, t.h - 8);
            const float thumbH = max(24.0f, trackH * viewRatio);
            const float thumbY = trackY + (trackH - thumbH) * scrollRatio;

            if (style == ScrollbarStyle.proximityExpand)
            {
                const float barW = 4.0f + 5.0f * t.hoverWeight;
                const float barX = t.x + t.w - edgeInset - barW;
                if (t.hoverWeight > 0.1f)
                {
                    list.fillRoundedRect(barX - 1, trackY, barW + 2, trackH, (barW + 2) * 0.5f,
                        ColorRgba(c.mutedBackground.r, c.mutedBackground.g, c.mutedBackground.b, 160));
                }
                const ubyte alpha = t.dragging ? 235 : cast(ubyte)(130 + 90 * t.hoverWeight);
                auto col = ColorRgba(c.tertiaryLabel.r, c.tertiaryLabel.g, c.tertiaryLabel.b, alpha);
                list.fillRoundedRect(barX, thumbY, barW, thumbH, barW * 0.5f, col);
            }
            else
            {
                if (t.visibility <= 0.01f)
                    continue;
                const float barW = t.hoverWeight > 0.2f ? 9.0f : 7.0f;
                const float barX = t.x + t.w - edgeInset - barW;
                const ubyte bgA = cast(ubyte)(55 * t.visibility * t.hoverWeight);
                if (bgA > 4)
                    list.fillRoundedRect(barX - 2, trackY, barW + 4, trackH, (barW + 4) * 0.5f,
                        ColorRgba(c.mutedBackground.r, c.mutedBackground.g, c.mutedBackground.b, bgA));
                const ubyte alpha = cast(ubyte)((t.dragging ? 225 : 175) * t.visibility);
                auto col = ColorRgba(c.secondaryLabel.r, c.secondaryLabel.g, c.secondaryLabel.b, alpha);
                list.fillRoundedRect(barX, thumbY, barW, thumbH, barW * 0.5f, col);
            }
        }

        if (_auto.active)
            paintAutoScrollReticle(list, c);
    }

    private void paintAutoScrollReticle(ref DisplayList list, const ref ThemeColors c) const @safe nothrow
    {
        const cx = _auto.originX;
        const cy = _auto.originY;
        enum float rad = 13.0f;

        auto bg = ColorRgba(c.popoverBackground.r, c.popoverBackground.g, c.popoverBackground.b, 238);
        list.fillCircle(cx, cy, rad, bg);
        list.strokeCircle(cx, cy, rad, 1.25f, c.controlBorder);
        list.fillCircle(cx, cy, 2.2f, c.label);

        const float dy = _auto.curY - cy;
        const upCol = dy < -12.0f ? c.accent : c.secondaryLabel;
        const dnCol = dy > 12.0f ? c.accent : c.secondaryLabel;

        // Up chevron
        list.pathBegin();
        list.pathMoveTo(cx - 3.6f, cy - 5.0f);
        list.pathLineTo(cx, cy - 8.6f);
        list.pathLineTo(cx + 3.6f, cy - 5.0f);
        list.pathStroke(1.6f, upCol, true);

        // Down chevron
        list.pathBegin();
        list.pathMoveTo(cx - 3.6f, cy + 5.0f);
        list.pathLineTo(cx, cy + 8.6f);
        list.pathLineTo(cx + 3.6f, cy + 5.0f);
        list.pathStroke(1.6f, dnCol, true);
    }

    /// Handle pointer down/move/up on scrollbar hit zone and middle-click autoscroll. Returns true if consumed.
    bool handlePointer(ref NodeStore store, PointerEvent ev) @safe nothrow
    {
        // Active middle-click autoscroll interception
        if (_auto.active)
        {
            if (ev.phase == PointerPhase.Move)
            {
                _auto.curX = ev.x;
                _auto.curY = ev.y;
                if (ev.pressed && (ev.button == PointerButton.Middle))
                {
                    const dx = ev.x - _auto.originX;
                    const dy = ev.y - _auto.originY;
                    if (dx * dx + dy * dy > 100.0f) // >10px hold-drag
                        _auto.heldDrag = true;
                }
                return true;
            }
            if (ev.phase == PointerPhase.Up && ev.button == PointerButton.Middle)
            {
                if (_auto.heldDrag)
                    cancelAutoScroll();
                return true;
            }
            if (ev.phase == PointerPhase.Down || ev.phase == PointerPhase.Cancel)
            {
                cancelAutoScroll();
                return true;
            }
            return true;
        }

        // Start middle-click autoscroll on scrollable content area
        if (ev.phase == PointerPhase.Down && ev.button == PointerButton.Middle)
        {
            NodeId target = findMiddleScrollView(store, ev.x, ev.y);
            if (target.valid)
            {
                cancelSmoothScroll(target);
                _auto.active = true;
                _auto.scrollNode = target;
                _auto.originX = _auto.curX = ev.x;
                _auto.originY = _auto.curY = ev.y;
                _auto.subpixelRem = 0;
                _auto.heldDrag = false;
                _auto.lastTick = MonoTime.currTime;
                return true;
            }
            return false;
        }

        if (ev.phase == PointerPhase.Move && _dragIdx >= 0 && _dragIdx < cast(int) _tracks.length)
        {
            ref t = _tracks[_dragIdx];
            if (!t.scrollNode.valid || t.scrollNode.index >= store.length)
                return false;
            const trackH = max(16.0f, t.h - 8);
            const viewRatio = clamp(t.h / (t.h + t.maxScroll), 0.08f, 1.0f);
            const thumbH = max(24.0f, trackH * viewRatio);
            const travel = max(1.0f, trackH - thumbH);
            const dy = ev.y - t.dragStartMouseY;
            const nextScroll = clamp(t.dragStartScrollY + (dy / travel) * t.maxScroll, 0.0f, t.maxScroll);
            applyScrollY(store, t.scrollNode, nextScroll);
            t.lastActivity = MonoTime.currTime;
            t.visibility = 1.0f;
            return true;
        }
        if ((ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel) && _dragIdx >= 0)
        {
            if (_dragIdx < cast(int) _tracks.length)
                _tracks[_dragIdx].dragging = false;
            _dragIdx = -1;
            return true;
        }
        if (ev.phase == PointerPhase.Down && ev.button == PointerButton.Left)
        {
            foreach (idx, ref t; _tracks)
            {
                const hitLeft = t.x + t.w - edgeInset - 14.0f;
                const hitRight = t.x + t.w - edgeInset + 2.0f;
                if (ev.x >= hitLeft && ev.x <= hitRight && ev.y >= t.y && ev.y <= t.y + t.h)
                {
                    if (!t.scrollNode.valid || t.scrollNode.index >= store.length)
                        continue;
                    cancelSmoothScroll(t.scrollNode);
                    ref Node sv = store[t.scrollNode];
                    const trackY = t.y + 4;
                    const trackH = max(16.0f, t.h - 8);
                    const viewRatio = clamp(t.h / (t.h + t.maxScroll), 0.08f, 1.0f);
                    const thumbH = max(24.0f, trackH * viewRatio);
                    const scrollRatio = clamp(sv.scrollY / t.maxScroll, 0.0f, 1.0f);
                    const thumbY = trackY + (trackH - thumbH) * scrollRatio;
                    if (ev.y < thumbY || ev.y > thumbY + thumbH)
                    {
                        // Jump to clicked track position & shift children live
                        const frac = clamp((ev.y - trackY - thumbH * 0.5f) / max(1.0f, trackH - thumbH), 0.0f, 1.0f);
                        applyScrollY(store, t.scrollNode, frac * t.maxScroll);
                    }
                    t.dragging = true;
                    t.dragStartMouseY = ev.y;
                    t.dragStartScrollY = store[t.scrollNode].scrollY;
                    t.lastActivity = MonoTime.currTime;
                    t.visibility = 1.0f;
                    _dragIdx = cast(int) idx;
                    return true;
                }
            }
        }
        return false;
    }

    CursorShape cursorAt(float x, float y) const @safe @nogc pure nothrow
    {
        if (_auto.active)
        {
            const float dy = _auto.curY - _auto.originY;
            if (dy < -12.0f)
                return CursorShape.ScrollN;
            if (dy > 12.0f)
                return CursorShape.ScrollS;
            return CursorShape.ScrollNS;
        }
        if (_dragIdx >= 0)
            return CursorShape.Pointer;
        foreach (ref t; _tracks)
        {
            const hitLeft = t.x + t.w - edgeInset - 14.0f;
            const hitRight = t.x + t.w - edgeInset + 2.0f;
            if (x >= hitLeft && x <= hitRight && y >= t.y && y <= t.y + t.h)
                return CursorShape.Pointer;
        }
        return CursorShape.Default;
    }

private:
    static void applyScrollY(ref NodeStore store, NodeId svId, float nextScrollY) @safe @nogc nothrow
    {
        if (!svId.valid || svId.index >= store.length)
            return;
        const float oldS = store[svId].scrollY;
        const float delta = nextScrollY - oldS;
        store[svId].scrollY = nextScrollY;
        if (fabs(delta) < 1e-4f)
            return;
        for (auto c = store[svId].firstChild; c.valid; c = store[c].nextSibling)
            shiftSubtree(store, c, 0, -delta);
    }

    static NodeId findMiddleScrollView(ref NodeStore store, float x, float y) @safe @nogc nothrow
    {
        NodeId best;
        foreach (i, ref n; store.nodes)
        {
            if (n.kind != NodeKind.ScrollView || !n.middleClickScroll)
                continue;
            if (x >= n.x && x <= n.x + n.w && y >= n.y && y <= n.y + n.h)
            {
                const id = NodeId(cast(uint) i);
                if (maxScrollYFor(store, id) > 1.0f)
                    best = id;
            }
        }
        return best;
    }
}

unittest
{
    import dew.layout : layoutTree;

    UiBuilder ui;
    beginUi(ui);
    scope (exit)
        endUi();

    Widget[] rows;
    foreach (i; 0 .. 20)
        rows ~= Container().height(30).width(Length.percent(100));
    auto content = VStack(rows).width(Length.percent(100));
    auto sv = ScrollView(content).width(300).height(200).clipContent(true).middleClickScroll(true);
    layoutTree(ui.store, sv.id, 300, 200);

    const float initialContentY = ui.store[content.id].y;
    ScrollbarController sc;
    DisplayList list;
    auto theme = Theme.light().tokens.colors;
    sc.paint(ui.store, list, theme, 100, 100);

    // 1. Live thumb drag shifts scrollY AND child content Y immediately on Move (before Up)
    assert(sc.handlePointer(ui.store, mouseDown(300 - sc.edgeInset - 3, 20)));
    assert(sc.isDragging());
    assert(sc.handlePointer(ui.store, mouseMove(300 - sc.edgeInset - 3, 90, true)));
    assert(ui.store[sv.id].scrollY > 0);
    assert(ui.store[content.id].y == initialContentY - ui.store[sv.id].scrollY);
    assert(sc.handlePointer(ui.store, mouseUp(300 - sc.edgeInset - 3, 90)));
    assert(!sc.isDragging());

    // Reset scroll
    ui.store[sv.id].scrollY = 0;
    layoutTree(ui.store, sv.id, 300, 200);
    const float yBeforeAuto = ui.store[content.id].y;

    // 2. Quick middle-click activates sticky autoscroll, moves reticle/cursor, ticks live, cancels on click
    assert(sc.handlePointer(ui.store, mouseDown(150, 100, PointerButton.Middle)));
    assert(sc.isAutoScrolling());
    assert(sc.handlePointer(ui.store, mouseUp(150, 100, PointerButton.Middle)));
    assert(sc.isAutoScrolling());
    assert(sc.cursorAt(150, 100) == CursorShape.ScrollNS);

    assert(sc.handlePointer(ui.store, mouseMove(150, 180, false)));
    assert(sc.cursorAt(150, 180) == CursorShape.ScrollS);
    assert(sc.tickAutoScroll(ui.store, 16.0f));
    assert(ui.store[sv.id].scrollY > 0);
    assert(ui.store[content.id].y == yBeforeAuto - ui.store[sv.id].scrollY);

    list.clear();
    sc.paint(ui.store, list, theme, 150, 180);
    bool drewReticle;
    foreach (ref cmd; list.cmds)
        if (cmd.op == DrawOp.FillCircle && cmd.x == 150 && cmd.y == 100 && cmd.param >= 12)
            drewReticle = true;
    assert(drewReticle);

    // Click exits sticky autoscroll
    assert(sc.handlePointer(ui.store, mouseDown(150, 180, PointerButton.Left)));
    assert(!sc.isAutoScrolling());

    // 3. Middle-click hold-drag >10px exits automatically on middle-up
    assert(sc.handlePointer(ui.store, mouseDown(150, 100, PointerButton.Middle)));
    assert(sc.handlePointer(ui.store, mouseMove(150, 140, true, PointerButton.Middle)));
    assert(sc.handlePointer(ui.store, mouseUp(150, 140, PointerButton.Middle)));
    assert(!sc.isAutoScrolling());

    // 4. Smooth 0.1s linear wheel scroll progression, accumulation, and drag cancellation
    ui.store[sv.id].scrollY = 0;
    layoutTree(ui.store, sv.id, 300, 200);
    assert(sc.smoothWheelScroll(ui.store, 150, 100, 100.0f, 100.0f));
    assert(sc.hasSmoothScroll());
    assert(sc.tickSmoothScroll(ui.store, 50.0f));
    assert(fabs(ui.store[sv.id].scrollY - 50.0f) < 0.5f);
    assert(sc.hasSmoothScroll());
    assert(sc.smoothWheelScroll(ui.store, 150, 100, 50.0f, 100.0f)); // accumulates to 150
    assert(sc.tickSmoothScroll(ui.store, 50.0f));
    assert(fabs(ui.store[sv.id].scrollY - 100.0f) < 0.5f);
    assert(sc.tickSmoothScroll(ui.store, 50.0f));
    assert(fabs(ui.store[sv.id].scrollY - 150.0f) < 0.5f);
    assert(!sc.hasSmoothScroll());
    assert(sc.smoothWheelScroll(ui.store, 150, 100, 50.0f, 100.0f));
    assert(sc.hasSmoothScroll());
    sc.cancelSmoothScroll(sv.id);
    assert(!sc.hasSmoothScroll());
}
