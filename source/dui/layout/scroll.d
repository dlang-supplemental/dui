/// Two-mode scrollbar component, live thumb drag, and browser-style middle-click autoscroll.
module dui.layout.scroll;

import core.time : MonoTime;
import dew;
import dew.layout : shiftSubtree;
import dui.theme;
import dui.theme_paint : SurfaceRole, hintPostPaint, hintSurface;
import dui.state : State;
import dui.anim : easeInOutSigmoid;
import dew.probe : findNodeByAnchor;
import std.algorithm : clamp, max, min;
import std.math : copysign, exp, fabs, isFinite;
import std.string : strip, toLower;

/// Overscroll bounceback physics model (opt-in; off by default on desktop).
enum OverscrollModel : ubyte
{
    none,
    appleRubberBand,
    androidStretch,
}

string overscrollModelName(OverscrollModel m) @safe pure nothrow
{
    final switch (m)
    {
    case OverscrollModel.none:
        return "none";
    case OverscrollModel.appleRubberBand:
        return "apple-rubber-band";
    case OverscrollModel.androidStretch:
        return "android-stretch";
    }
}

private string asciiLowerSb(string s) @safe pure nothrow
{
    char[] buf;
    buf.length = s.length;
    foreach (i, char c; s)
        buf[i] = (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
    return buf.idup;
}

OverscrollModel parseOverscrollModel(string s) @safe pure nothrow
{
    const l = asciiLowerSb(s.strip);
    if (l == "apple-rubber-band" || l == "apple" || l == "ios" || l == "rubber-band")
        return OverscrollModel.appleRubberBand;
    if (l == "android-stretch" || l == "android" || l == "stretch")
        return OverscrollModel.androidStretch;
    if (l == "none" || l == "off")
        return OverscrollModel.none;
    return OverscrollModel.appleRubberBand;
}

/// Apple UIKit UIScrollView rubber-band resistance curve.
float appleRubberBand(float rawOver, float dim) @safe @nogc pure nothrow
{
    const float d = max(40.0f, dim);
    const float disp = (rawOver * 0.55f * d) / (d + 0.55f * fabs(rawOver));
    const float cap = d * 0.35f;
    return clamp(disp, -cap, cap);
}

/// Android EdgeEffect / stretch overscroll displacement curve.
float androidStretchPull(float rawOver, float dim) @safe @nogc pure nothrow
{
    const float d = max(40.0f, dim);
    const float mag = d * 0.14f * (1.0f - exp(-fabs(rawOver) / (d * 0.6f)));
    return copysign(mag, rawOver);
}

/// Active elastic overscroll bounceback state for one `ScrollView`.
struct OverscrollState
{
    bool active;
    NodeId scrollNode;
    float rawPull = 0;      // unbounded virtual pull past edge
    float displayOffset = 0; // visual displacement (px; positive = pulled down past top)
    float velocity = 0;     // px/sec spring velocity
    float holdMs = 0;       // brief hold after wheel impulse before spring snap-back
    OverscrollModel model = OverscrollModel.appleRubberBand;
    MonoTime lastTick;
}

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
    float smoothedVelY = 0;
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
    /// Use the sigmoid S-curve instead of linear interpolation (programmatic scroll-to).
    bool sigmoid = false;
    /// Anchor id of the scrolled `ScrollView` (stable across rebuilds), empty if it has none.
    string scrollAnchor;
    /// Suspended by a rebuild; resumed by restoreAnchoredScrolls.
    bool suspended;
}

/// Manages hit-testing, proximity expansion, macOS auto-hide visibility, live thumb dragging,
/// browser-style middle-click autoscroll, and optional smooth linear wheel transitions.
struct ScrollbarController
{
    ScrollbarStyle style = ScrollbarStyle.proximityExpand;
    /// Safe inset from right window edge so users never accidentally grab window resize borders.
    float edgeInset = 6.0f;
    float proximityZone = 22.0f;
    /// Pixels scrolled per mouse-wheel notch (desktop comfortable default).
    float wheelStepPx = 108.0f;
    /// When true, wheel ticks interpolate linearly over `smoothWheelDurationMs` instead of jumping.
    bool smoothWheelEnabled = false;
    float smoothWheelDurationMs = 100.0f;
    /// Opt-in elastic overscroll bounceback (off by default on desktop).
    bool overscrollBounceEnabled = false;
    OverscrollModel overscrollModel = OverscrollModel.appleRubberBand;

    private ScrollbarTrackState[] _tracks;
    private ScrollbarTrackState[] _scratchTracks;
    private SmoothScrollAnim[] _smoothScrolls;
    private OverscrollState[] _overscrolls;
    private int _dragIdx = -1;
    private AutoScrollState _auto;
    private bool _needsAnchoredRestore;

    bool hasOverscroll() const @safe @nogc pure nothrow
    {
        foreach (ref o; _overscrolls)
            if (o.active)
                return true;
        return false;
    }

    OverscrollModel effectiveOverscrollModel(const ref Node n) const @safe @nogc pure nothrow
    {
        final switch (n.overscrollPolicy)
        {
        case OverscrollPolicy.inheritDefault:
            return overscrollBounceEnabled ? overscrollModel : OverscrollModel.none;
        case OverscrollPolicy.none:
            return OverscrollModel.none;
        case OverscrollPolicy.appleRubberBand:
            return OverscrollModel.appleRubberBand;
        case OverscrollPolicy.androidStretch:
            return OverscrollModel.androidStretch;
        }
    }

    /// Feed excess boundary scroll delta (`> 0` past bottom, `< 0` past top) into bounceback physics.
    void addOverscrollImpulse(ref NodeStore store, NodeId svId, float excessDeltaY,
        OverscrollModel model) @safe nothrow
    {
        if (model == OverscrollModel.none || !svId.valid || svId.index >= store.length)
            return;
        if (fabs(excessDeltaY) < 0.01f)
            return;
        const float dim = max(80.0f, store[svId].h);
        const now = MonoTime.currTime;
        size_t slotIdx = size_t.max;
        foreach (idx, ref o; _overscrolls)
        {
            if (o.active && o.scrollNode.index == svId.index)
            {
                slotIdx = idx;
                break;
            }
        }
        if (slotIdx == size_t.max)
        {
            foreach (idx, ref o; _overscrolls)
            {
                if (!o.active)
                {
                    o = OverscrollState.init;
                    o.active = true;
                    o.scrollNode = svId;
                    o.lastTick = now;
                    slotIdx = idx;
                    break;
                }
            }
        }
        if (slotIdx == size_t.max)
        {
            slotIdx = _overscrolls.length;
            _overscrolls ~= OverscrollState(true, svId, 0, 0, 0, 0, model, now);
        }
        ref slot = _overscrolls[slotIdx];
        slot.model = model;
        slot.rawPull = clamp(slot.rawPull + excessDeltaY, -dim * 1.5f, dim * 1.5f);
        slot.holdMs = 32.0f;
        slot.velocity = 0;
        slot.lastTick = now;
        const float nextDisp = model == OverscrollModel.androidStretch
            ? androidStretchPull(slot.rawPull, dim)
            : appleRubberBand(slot.rawPull, dim);
        applyOverscrollY(store, svId, nextDisp);
        slot.displayOffset = nextDisp;
    }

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
            {
                if (a.active && a.sigmoid && a.scrollAnchor.length && !onlyNode.valid)
                    a.suspended = true;
                a.active = false;
            }
        }
        foreach (ref o; _overscrolls)
        {
            if (!onlyNode.valid || o.scrollNode.index == onlyNode.index)
                o.active = false;
        }
    }

    /// Start or accumulate a linear smooth wheel scroll on the innermost `ScrollView` under `(x, y)`.
    bool smoothWheelScroll(ref NodeStore store, float x, float y, float deltaY,
        float durationMs = 100.0f) @safe nothrow
    {
        const NodeId best = findScrollViewAt(store, x, y);
        if (!best.valid)
            return false;
        const float maxS = maxScrollYFor(store, best);
        const auto osModel = effectiveOverscrollModel(store[best]);
        if (maxS <= 0.01f)
        {
            if (osModel != OverscrollModel.none)
            {
                addOverscrollImpulse(store, best, deltaY, osModel);
                return true;
            }
            return false;
        }
        const float curY = store[best].scrollY;
        const float baseDur = durationMs > 1.0f ? durationMs : 100.0f;
        const float stepRef = max(24.0f, wheelStepPx);
        const now = MonoTime.currTime;
        foreach (ref a; _smoothScrolls)
        {
            if (a.active && a.scrollNode.index == best.index)
            {
                const float rawNext = a.targetScrollY + deltaY;
                const float nextTarget = clamp(rawNext, 0.0f, maxS);
                const float excess = rawNext - nextTarget;
                if (fabs(nextTarget - a.targetScrollY) < 0.01f)
                {
                    // Boundary already reached: do NOT reset elapsedMs (avoids diminishing Zeno slowdown).
                    if (fabs(excess) > 0.01f && osModel != OverscrollModel.none)
                    {
                        addOverscrollImpulse(store, best, excess, osModel);
                        return true;
                    }
                    return false;
                }
                const float dist = fabs(nextTarget - curY);
                a.startScrollY = curY;
                a.targetScrollY = nextTarget;
                a.elapsedMs = 0.0f;
                // Scale duration proportionally when remaining travel < 1 step so speed never drops near edges.
                a.durationMs = dist < stepRef ? baseDur * clamp(dist / stepRef, 0.25f, 1.0f) : baseDur;
                a.lastTick = now;
                if (fabs(excess) > 0.01f && osModel != OverscrollModel.none)
                    addOverscrollImpulse(store, best, excess, osModel);
                return true;
            }
        }
        const float rawTarget = curY + deltaY;
        const float target = clamp(rawTarget, 0.0f, maxS);
        const float excess = rawTarget - target;
        if (fabs(target - curY) < 0.01f)
        {
            if (fabs(excess) > 0.01f && osModel != OverscrollModel.none)
            {
                addOverscrollImpulse(store, best, excess, osModel);
                return true;
            }
            return false;
        }
        const float dist = fabs(target - curY);
        const float scaledDur = dist < stepRef ? baseDur * clamp(dist / stepRef, 0.25f, 1.0f) : baseDur;
        foreach (ref a; _smoothScrolls)
        {
            if (!a.active)
            {
                a = SmoothScrollAnim(true, best, curY, target, 0.0f, scaledDur, now);
                if (fabs(excess) > 0.01f && osModel != OverscrollModel.none)
                    addOverscrollImpulse(store, best, excess, osModel);
                return true;
            }
        }
        _smoothScrolls ~= SmoothScrollAnim(true, best, curY, target, 0.0f, scaledDur, now);
        if (fabs(excess) > 0.01f && osModel != OverscrollModel.none)
            addOverscrollImpulse(store, best, excess, osModel);
        return true;
    }

    /// Advance all active linear smooth-scroll animations and elastic overscroll bounceback springs.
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
            const float eased = a.sigmoid ? easeInOutSigmoid(t) : t;
            const float maxS = maxScrollYFor(store, a.scrollNode);
            a.targetScrollY = isFinite(a.targetScrollY) ? clamp(a.targetScrollY, 0.0f, maxS) : 0.0f;
            const float rawY = a.startScrollY + (a.targetScrollY - a.startScrollY) * eased;
            const float nextY = isFinite(rawY) ? clamp(rawY, 0.0f, maxS) : 0.0f;
            applyScrollY(store, a.scrollNode, nextY);
            anyMoved = true;
            if (t >= 1.0f)
            {
                a.active = false;
                if (a.sigmoid && a.scrollAnchor.length)
                    _retainedScroll.remove(a.scrollAnchor);
            }
            else if (a.sigmoid && a.scrollAnchor.length)
                _retainedScroll[a.scrollAnchor] = nextY;
        }

        // Advance critically damped overscroll bounceback springs.
        foreach (ref o; _overscrolls)
        {
            if (!o.active)
                continue;
            if (!o.scrollNode.valid || o.scrollNode.index >= store.length
                || store[o.scrollNode].kind != NodeKind.ScrollView)
            {
                o.active = false;
                continue;
            }
            float dtMs = dtOverrideMs > 0
                ? dtOverrideMs
                : (cast(float)(now - o.lastTick).total!"usecs" / 1000.0f);
            o.lastTick = now;
            dtMs = clamp(dtMs, 0.0f, 40.0f);
            if (o.holdMs > 0.0f)
            {
                o.holdMs -= dtMs;
                anyMoved = true;
                continue;
            }
            const float dt = dtMs / 1000.0f;
            const float omega = o.model == OverscrollModel.androidStretch ? 22.0f : 18.0f;
            const float x = o.displayOffset;
            const float v = o.velocity;
            // Critically damped harmonic oscillator (zeta = 1.0): zero overshoot wobble, snappy settle.
            const float acc = -(omega * omega) * x - 2.0f * omega * v;
            const float nextV = v + acc * dt;
            const float nextX = x + nextV * dt;
            if (fabs(nextX) < 0.25f && fabs(nextV) < 4.0f)
            {
                applyOverscrollY(store, o.scrollNode, 0.0f);
                o.displayOffset = 0;
                o.rawPull = 0;
                o.velocity = 0;
                o.active = false;
                anyMoved = true;
            }
            else
            {
                o.displayOffset = nextX;
                o.velocity = nextV;
                o.rawPull = nextX;
                applyOverscrollY(store, o.scrollNode, nextX);
                anyMoved = true;
            }
        }
        return anyMoved;
    }


    private string _pendingAnchor;
    private float _pendingDurationMs = 450f;
    private float _pendingMargin = 8f;
    /// Scroll offsets kept by `ScrollView` anchor id so programmatic smooth scrolls survive rebuilds.
    private float[string] _retainedScroll;

    /// Smoothly scroll the `ScrollView` that contains the node with `anchorId` so that node
    /// sits near the top of the viewport. Uses the sigmoid S-curve. Safe to call from click
    /// handlers: the request is resolved after the next layout, and survives rebuilds.
    void scrollToAnchor(string anchorId, float durationMs = 450f, float topMarginPx = 8f) @safe
    {
        if (!anchorId.length)
            return;
        _pendingAnchor = anchorId;
        _pendingDurationMs = durationMs > 1f ? durationMs : 450f;
        _pendingMargin = topMarginPx;
    }

    bool hasPendingScrollTo() const @safe @nogc pure nothrow
    {
        return _pendingAnchor.length > 0;
    }

    /// Resolve a pending `scrollToAnchor` request (call after layout). Returns true if a scroll started.
    bool resolvePendingScrollTo(ref NodeStore store, NodeId root) @safe
    {
        if (!_pendingAnchor.length)
            return false;
        const anchor = _pendingAnchor;
        _pendingAnchor = null;
        auto target = findNodeByAnchor(store, root, anchor);
        if (!target.valid)
            return false;
        NodeId sv;
        for (auto p = store[target].parent; p.valid && p.index < store.length; p = store[p].parent)
        {
            if (store[p].kind == NodeKind.ScrollView)
            {
                sv = p;
                break;
            }
        }
        if (!sv.valid)
            return false;
        const float maxS = maxScrollYFor(store, sv);
        const float curY = store[sv].scrollY;
        // Content-space offset of the target below the viewport top.
        const float delta = store[target].y - store[sv].y - _pendingMargin;
        const float dest = clamp(curY + delta, 0f, maxS);
        string svAnchor = store[sv].anchorId.length ? store[sv].anchorId.idup : "";
        const now = MonoTime.currTime;
        foreach (ref a; _smoothScrolls)
        {
            if (a.active && a.scrollNode.index == sv.index)
            {
                a.startScrollY = curY;
                a.targetScrollY = dest;
                a.elapsedMs = 0;
                a.durationMs = _pendingDurationMs;
                a.lastTick = now;
                a.sigmoid = true;
                a.scrollAnchor = svAnchor;
                return true;
            }
        }
        SmoothScrollAnim a;
        a.active = true;
        a.scrollNode = sv;
        a.startScrollY = curY;
        a.targetScrollY = dest;
        a.durationMs = _pendingDurationMs;
        a.lastTick = now;
        a.sigmoid = true;
        a.scrollAnchor = svAnchor;
        _smoothScrolls ~= a;
        return true;
    }

    /// Before a rebuild: remember offsets of ALL anchored scroll views (both active sigmoid
    /// scrolls and user-scrolled containers) so rebuilds never reset scroll positions to 0.
    void retainAnchoredScrolls(ref NodeStore store) @trusted
    {
        _needsAnchoredRestore = true;
        foreach (i, ref n; store.nodes)
        {
            if (n.kind == NodeKind.ScrollView && n.anchorId.length)
            {
                if (n.scrollY > 0.01f)
                    _retainedScroll[n.anchorId.idup] = n.scrollY;
                else
                    _retainedScroll.remove(n.anchorId.idup);
            }
        }
        foreach (ref a; _smoothScrolls)
        {
            if (a.sigmoid && a.scrollAnchor.length && a.scrollNode.valid && a.scrollNode.index < store.length)
                _retainedScroll[a.scrollAnchor] = store[a.scrollNode].scrollY;
        }
    }

    /// After a rebuild and layout: restore retained offsets, and rebind active sigmoid scrolls
    /// to the rebuilt scroll view nodes (rebuilds otherwise cancel smooth scrolls).
    void restoreAnchoredScrolls(ref NodeStore store, NodeId root) @trusted
    {
        if (!_needsAnchoredRestore)
            return;
        _needsAnchoredRestore = false;
        foreach (anchor, y; _retainedScroll)
        {
            auto sv = findNodeByAnchor(store, root, anchor);
            if (sv.valid && store[sv].kind == NodeKind.ScrollView)
            {
                const maxS = maxScrollYFor(store, sv);
                const clamped = clamp(y, 0f, maxS);
                applyScrollY(store, sv, clamped);
                if (clamped != y && y > maxS)
                    _retainedScroll[anchor] = clamped;
            }
        }
        foreach (ref a; _smoothScrolls)
        {
            if (!a.suspended || !a.sigmoid || !a.scrollAnchor.length)
                continue;
            a.suspended = false;
            auto sv = findNodeByAnchor(store, root, a.scrollAnchor);
            if (sv.valid)
            {
                a.scrollNode = sv;
                a.active = true;
            }
        }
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
        if (_auto.active || hasSmoothScroll() || hasOverscroll())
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
        dtSec = clamp(dtSec, 0.001f, 0.033f);

        enum float deadzone = 15.0f;
        enum float tauSec = 0.045f; // EMA low-pass filter time constant for silky browser-grade acceleration
        const float dy = _auto.curY - _auto.originY;
        const float absDy = fabs(dy);
        float targetVel = 0.0f;
        if (absDy > deadzone)
        {
            const float eff = absDy - deadzone;
            const float speed = min(3600.0f, eff * 2.2f + eff * eff * 0.045f);
            targetVel = (dy > 0 ? 1.0f : -1.0f) * speed;
        }
        const float alpha = 1.0f - exp(-dtSec / tauSec);
        _auto.smoothedVelY += (targetVel - _auto.smoothedVelY) * alpha;
        if (absDy <= deadzone && fabs(_auto.smoothedVelY) < 2.0f)
        {
            _auto.smoothedVelY = 0.0f;
            _auto.subpixelRem = 0.0f;
            return false;
        }

        const float signedDelta = _auto.smoothedVelY * dtSec + _auto.subpixelRem;
        const float maxS = maxScrollYFor(store, _auto.scrollNode);
        const float oldS = store[_auto.scrollNode].scrollY;
        const float target = clamp(oldS + signedDelta, 0.0f, maxS);
        const float applied = target - oldS;
        _auto.subpixelRem = (target == 0.0f || target == maxS) ? 0.0f : (signedDelta - applied);

        if (fabs(applied) < 0.005f)
            return fabs(_auto.smoothedVelY) >= 2.0f;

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
            if (n.kind != NodeKind.ScrollView || n.h < 24 || n.w < 24 || n.hideScrollbar)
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
                _auto.smoothedVelY = 0;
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
            if (dy < -15.0f)
                return CursorShape.ScrollN;
            if (dy > 15.0f)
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
        const float maxS = maxScrollYFor(store, svId);
        const float target = isFinite(nextScrollY) ? clamp(nextScrollY, 0.0f, maxS) : 0.0f;
        const float oldS = store[svId].scrollY;
        const float delta = target - oldS;
        store[svId].scrollY = target;
        if (fabs(delta) < 1e-4f)
            return;
        for (auto c = store[svId].firstChild; c.valid; c = store[c].nextSibling)
            shiftSubtree(store, c, 0, -delta);
    }

    static void applyOverscrollY(ref NodeStore store, NodeId svId, float nextOverscrollY) @safe @nogc nothrow
    {
        if (!svId.valid || svId.index >= store.length)
            return;
        const float oldO = store[svId].overscrollY;
        const float delta = nextOverscrollY - oldO;
        store[svId].overscrollY = nextOverscrollY;
        if (fabs(delta) < 1e-4f)
            return;
        for (auto c = store[svId].firstChild; c.valid; c = store[c].nextSibling)
            shiftSubtree(store, c, 0, -delta);
    }

    static NodeId findMiddleScrollView(ref NodeStore store, float x, float y) @safe @nogc nothrow
    {
        return findScrollViewAt(store, x, y, true);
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
    sc.wheelStepPx = 100.0f;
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

    // 5. Boundary ticks do NOT reset elapsedMs / diminish speed; proportional duration near end
    sc.wheelStepPx = 108.0f;
    ui.store[sv.id].scrollY = 380; // only 20px left to maxScroll (~400)
    layoutTree(ui.store, sv.id, 300, 200);
    const maxS = maxScrollYFor(ui.store, sv.id);
    assert(sc.smoothWheelScroll(ui.store, 150, 100, 108.0f, 100.0f));
    // Extra clamped wheel tick returns false when overscroll is disabled (default).
    assert(!sc.smoothWheelScroll(ui.store, 150, 100, 108.0f, 100.0f));
    assert(sc.tickSmoothScroll(ui.store, 30.0f));
    assert(fabs(ui.store[sv.id].scrollY - maxS) < 0.5f);
    assert(!sc.hasSmoothScroll());

    // 6. Opt-in Apple rubber-band & Android stretch overscroll bounceback settle to exact 0
    assert(!sc.overscrollBounceEnabled); // off by default
    sc.overscrollBounceEnabled = true;
    sc.overscrollModel = OverscrollModel.appleRubberBand;
    assert(sc.smoothWheelScroll(ui.store, 150, 100, 120.0f, 100.0f));
    assert(sc.hasOverscroll());
    assert(ui.store[sv.id].overscrollY > 0.0f);
    foreach (_; 0 .. 40)
        sc.tickSmoothScroll(ui.store, 16.0f);
    assert(!sc.hasOverscroll());
    assert(fabs(ui.store[sv.id].overscrollY) < 0.01f);

    sc.overscrollModel = OverscrollModel.androidStretch;
    assert(sc.smoothWheelScroll(ui.store, 150, 100, 120.0f, 100.0f));
    assert(sc.hasOverscroll());
    assert(ui.store[sv.id].overscrollY > 0.0f);
    foreach (_; 0 .. 40)
        sc.tickSmoothScroll(ui.store, 16.0f);
    assert(!sc.hasOverscroll());
    assert(fabs(ui.store[sv.id].overscrollY) < 0.01f);
}


unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;
    import dui.display.text : Label;
    import dui.state : State;
    import core.thread : Thread;
    import core.time : msecs;

    DuiApp app;
    app.init((ref UiBuilder ui) {
        Widget[] kids;
        foreach (i; 0 .. 6)
            kids ~= Label("Section top").height(60);
        kids ~= Label("Evidence").anchorId("evidence").height(60);
        foreach (i; 0 .. 10)
            kids ~= Label("More").height(60);
        return ScrollView(kids).anchorId("page-scroll").width(300).height(200)
            .spacing(0);
    }, new SoftwareBackend(320, 220));
    app.dew.resize(320, 220);
    app.frame();

    app.scrollbars.scrollToAnchor("evidence", 200f);
    assert(app.hasActiveAnimations());
    app.frame(); // resolves after layout and starts the sigmoid scroll
    float prev = 0;
    float[] samples;
    foreach (i; 0 .. 40)
    {
        Thread.sleep(12.msecs);
        app.tickAnimations();
        app.frame();
        float y = 0;
        foreach (ref n; app.dew.ui.store.nodes)
            if (n.kind == NodeKind.ScrollView)
                y = n.scrollY;
        samples ~= y;
        if (!app.scrollbars.hasSmoothScroll())
            break;
    }
    const finalY = samples[$ - 1];
    assert(finalY > 300f, "should have scrolled down to the evidence section");
    // S-curve: early progress is slower than the middle.
    assert(samples.length >= 6);
    const early = samples[1] - samples[0];
    const middle = samples[samples.length / 2] - samples[samples.length / 2 - 1];
    assert(middle >= early);
    foreach (i; 1 .. samples.length)
        assert(samples[i] >= samples[i - 1] - 0.01f);
}

private NodeId findScrollViewAt(ref NodeStore store, float x, float y,
    bool middleClickOnly = false) @safe @nogc nothrow
{
    NodeId bestScrollable;
    float bestScrollableArea = float.max;
    NodeId bestAny;
    float bestAnyArea = float.max;
    foreach (i, ref n; store.nodes)
    {
        if (n.kind != NodeKind.ScrollView || n.w <= 0 || n.h <= 0)
            continue;
        if (middleClickOnly && !n.middleClickScroll)
            continue;
        if (x < n.x || x > n.x + n.w || y < n.y || y > n.y + n.h)
            continue;
        const id = NodeId(cast(uint) i);
        const float area = n.w * n.h;
        if (area < bestAnyArea)
        {
            bestAnyArea = area;
            bestAny = id;
        }
        const float minScroll = middleClickOnly ? 1.0f : 0.01f;
        if (maxScrollYFor(store, id) > minScroll && area < bestScrollableArea)
        {
            bestScrollableArea = area;
            bestScrollable = id;
        }
    }
    if (bestScrollable.valid)
        return bestScrollable;
    return middleClickOnly ? NodeId.init : bestAny;
}

/// Shared scroll helper (in-place mutation of `ScrollView.scrollY` without triggering tree rebuild!).
bool wheelScroll(ref NodeStore store, float x, float y, float deltaY) @safe @nogc nothrow
{
    const NodeId best = findScrollViewAt(store, x, y);
    if (!best.valid)
        return false;
    const maxS = maxScrollYFor(store, best);
    const oldS = store[best].scrollY;
    const float rawNext = isFinite(oldS + deltaY) ? (oldS + deltaY) : 0.0f;
    const float next = clamp(rawNext, 0.0f, maxS);
    if (fabs(next - oldS) < 1e-4f)
        return false;
    store[best].scrollY = next;
    const float delta = next - oldS;
    for (auto c = store[best].firstChild; c.valid; c = store[c].nextSibling)
        shiftSubtree(store, c, 0, -delta);
    return true;
}

/// Clamp every `ScrollView.scrollY` in `store` to `[0, maxScrollYFor]` and keep children aligned.
void clampScrollViews(ref NodeStore store) @safe @nogc nothrow
{
    foreach (i, ref n; store.nodes)
    {
        if (n.kind != NodeKind.ScrollView)
            continue;
        const id = NodeId(cast(uint) i);
        const float maxS = maxScrollYFor(store, id);
        if (!isFinite(n.scrollY))
        {
            n.scrollY = 0.0f;
            continue;
        }
        const float clamped = clamp(n.scrollY, 0.0f, maxS);
        const float delta = clamped - n.scrollY;
        if (fabs(delta) <= 1e-4f)
            continue;
        n.scrollY = clamped;
        for (auto c = n.firstChild; c.valid; c = store[c].nextSibling)
            shiftSubtree(store, c, 0, -delta);
    }
}

/// Fade scrolled content into the surface above a bottom occlusion, such as a sidebar chin.
/// The fade belongs to the scroll viewport. `insetPx` is the height of the overlay covering
/// the bottom of the viewport, so the band sits just above that cover.
Widget scrollEdgeFadeBottom(Widget scroll, float insetPx, float bandPx = 28f) @trusted
{
    auto box = new float;
    *box = insetPx;
    return scrollEdgeFadeBottom(scroll, box, bandPx);
}

/// Same fade, reading the occlusion inset at paint time so it can follow a laid-out chin.
Widget scrollEdgeFadeBottom(Widget scroll, float* insetPx, float bandPx = 28f) @trusted
{
    const band = bandPx > 1f ? bandPx : 1f;
    auto insetPtr = insetPx;
    return hintPostPaint(scroll, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @trusted {
        if (w <= 0f || h <= 0f)
            return;
        const inset = (insetPtr !is null && *insetPtr > 0f) ? *insetPtr : 0f;
        const fadeBottom = y + h - inset;
        const bh = min(band, max(0f, fadeBottom - y));
        if (bh < 1f)
            return;
        auto solid = tokens.colors.sidebarBackground;
        auto clear = ColorRgba(solid.r, solid.g, solid.b, 0);
        list.fillGradientRoundedRect(x, fadeBottom - bh, w, bh, 0f, clear, solid, 180f);
    });
}

/// Fade scrolled content into the surface just above a laid-out cover, such as a sidebar chin.
/// The band is painted in the scroll viewport and does not take hits. The cover's top edge
/// is read at paint time, after layout, so the fade meets the cover instead of a height guess.
Widget scrollEdgeFadeAbove(Widget scroll, NodeId cover, float bandPx = 28f) @trusted
{
    const band = bandPx > 1f ? bandPx : 1f;
    auto store = scroll.store;
    auto coverId = cover;
    return hintPostPaint(scroll, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @trusted {
        if (store is null || !coverId.valid || w <= 0f || h <= 0f)
            return;
        if (coverId.index >= (*store).length)
            return;
        const coverTop = (*store)[coverId].y;
        const scrollBottom = y + h;
        if (coverTop >= scrollBottom - 0.5f || coverTop <= y)
            return;
        const bh = min(band, max(0f, coverTop - y));
        if (bh < 1f)
            return;
        auto solid = tokens.colors.sidebarBackground;
        auto clear = ColorRgba(solid.r, solid.g, solid.b, 0);
        list.fillGradientRoundedRect(x, coverTop - bh, w, bh, 0f, clear, solid, 180f);
    });
}

float maxScrollYFor(ref NodeStore store, NodeId svId) @safe @nogc nothrow
{
    if (!svId.valid || svId.index >= store.length)
        return 0;
    ref Node sv = store[svId];
    if (sv.h <= 0 || !isFinite(sv.h))
        return 0;
    float contentBottom = sv.y + sv.padY;
    for (auto c = sv.firstChild; c.valid; c = store[c].nextSibling)
    {
        const b = store[c].y + store[c].h + store[c].marginBottom + sv.scrollY + sv.overscrollY;
        if (isFinite(b) && b > contentBottom)
            contentBottom = b;
    }
    const contentH = contentBottom - sv.y + sv.padY;
    if (!isFinite(contentH))
        return 0;
    const availH = sv.h;
    return contentH > availH ? (contentH - availH) : 0;
}

/// Themed scroll panel bound to `State!float scrollY`.
Widget ScrollPanel(ref State!float scrollY, float viewportHeight, Widget[] kids...) @safe
{
    auto sv = ScrollView(kids)
        .width(Length.percent(100))
        .height(viewportHeight)
        .scrollOffset(0, scrollY.value)
        .spacing(6)
        .padding(8)
        .alignItems(AlignItems.Stretch);
    return hintSurface(sv, SurfaceRole.none);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;

    NodeId findFirstScrollView(ref NodeStore store) @safe
    {
        foreach (i, ref n; store.nodes)
            if (n.kind == NodeKind.ScrollView)
                return NodeId(cast(uint) i);
        return NodeId.init;
    }

    // 1. Repeated mouse-wheel scrolling past the end stays clamped (instant and smooth modes).
    foreach (smooth; [false, true])
    {
        DuiApp app;
        app.scrollbars.smoothWheelEnabled = smooth;
        app.scrollbars.wheelStepPx = 108f;
        app.init((ref UiBuilder ui) {
            Widget[] rows;
            foreach (_; 0 .. 20)
                rows ~= Container().height(30).width(Length.percent(100));
            return ScrollView(VStack(rows).spacing(0).width(Length.percent(100)))
                .width(300).height(200).clipContent(true);
        }, new SoftwareBackend(320, 220));
        app.dew.resize(320, 220);
        app.frame();

        const svId = findFirstScrollView(app.dew.ui.store);
        assert(svId.valid);
        const float maxS = maxScrollYFor(app.dew.ui.store, svId);
        assert(maxS > 350f && maxS < 450f);

        foreach (_; 0 .. 50)
        {
            app.wheel(wheelEvent(150, 100, 0, -1f));
            if (smooth)
            {
                foreach (__; 0 .. 10)
                {
                    if (app.scrollbars.tickSmoothScroll(app.dew.ui.store, 20f))
                        app.markLayoutValid();
                }
            }
            app.frame();
            const float sy = app.dew.ui.store[svId].scrollY;
            assert(isFinite(sy) && sy >= -0.01f && sy <= maxS + 0.5f);
        }
        assert(fabs(app.dew.ui.store[svId].scrollY - maxS) < 0.5f);

        foreach (_; 0 .. 50)
        {
            app.wheel(wheelEvent(150, 100, 0, 1f));
            if (smooth)
            {
                foreach (__; 0 .. 10)
                {
                    if (app.scrollbars.tickSmoothScroll(app.dew.ui.store, 20f))
                        app.markLayoutValid();
                }
            }
            app.frame();
            const float sy = app.dew.ui.store[svId].scrollY;
            assert(isFinite(sy) && sy >= -0.01f && sy <= maxS + 0.5f);
        }
        assert(fabs(app.dew.ui.store[svId].scrollY) < 0.5f);
    }

    // 2. Oversized .scrollOffset(0, 99999f) (e.g. ScrollPanel) clamps on frame() and aligns last child bottom.
    {
        State!float scrollY = State!float(99999f);
        DuiApp app;
        app.bind(scrollY);
        app.init((ref UiBuilder ui) {
            Widget[] rows;
            foreach (_; 0 .. 10)
                rows ~= Container().height(40).width(Length.percent(100));
            return ScrollPanel(scrollY, 200f, VStack(rows).spacing(0).width(Length.percent(100)));
        }, new SoftwareBackend(300, 220));
        app.dew.resize(300, 220);
        app.frame();

        const svId = findFirstScrollView(app.dew.ui.store);
        assert(svId.valid);
        ref Node sv = app.dew.ui.store[svId];
        const float maxS = maxScrollYFor(app.dew.ui.store, svId);
        assert(fabs(sv.scrollY - maxS) < 0.5f);
        const child = sv.firstChild;
        assert(child.valid);
        const float childBottom = app.dew.ui.store[child].y + app.dew.ui.store[child].h;
        assert(fabs(childBottom - (sv.y + sv.h - sv.padY)) < 0.5f);
    }

    // 3. Viewport growth / content shrink clamps retained scrollY to the new smaller maxScroll.
    {
        State!int rowCount = State!int(20);
        DuiApp app;
        app.bind(rowCount);
        app.scrollbars.smoothWheelEnabled = false;
        app.scrollbars.wheelStepPx = 100f;
        app.init((ref UiBuilder ui) {
            Widget[] rows;
            foreach (_; 0 .. rowCount.value)
                rows ~= Container().height(30).width(Length.percent(100));
            return ScrollView(VStack(rows).spacing(0).width(Length.percent(100)))
                .anchorId("shrink-test").width(300).height(200).clipContent(true);
        }, new SoftwareBackend(300, 200));
        app.dew.resize(300, 200);
        app.frame();

        foreach (_; 0 .. 10)
            app.wheel(wheelEvent(150, 100, 0, -1f));
        app.frame();
        assert(fabs(app.dew.ui.store[findFirstScrollView(app.dew.ui.store)].scrollY - 400f) < 0.5f);

        rowCount = 10; // content height = 300, viewport = 200 -> maxS = 100
        app.frame();
        const svShrink = findFirstScrollView(app.dew.ui.store);
        assert(fabs(app.dew.ui.store[svShrink].scrollY - 100f) < 0.5f);

        rowCount = 4; // content height = 120, viewport = 200 -> maxS = 0
        app.frame();
        const svFit = findFirstScrollView(app.dew.ui.store);
        assert(fabs(app.dew.ui.store[svFit].scrollY) < 0.5f);
    }

    // 4. Anchored ScrollView restores once on rebuild and then advances freely on subsequent wheel events.
    {
        DuiApp app;
        app.scrollbars.smoothWheelEnabled = false;
        app.scrollbars.wheelStepPx = 100f;
        app.init((ref UiBuilder ui) {
            Widget[] rows;
            foreach (_; 0 .. 20)
                rows ~= Container().height(30).width(Length.percent(100));
            return ScrollView(VStack(rows).spacing(0).width(Length.percent(100)))
                .anchorId("anchored-advance").width(300).height(200).clipContent(true);
        }, new SoftwareBackend(300, 200));
        app.dew.resize(300, 200);
        app.frame();

        assert(app.wheel(wheelEvent(150, 100, 0, -1f)));
        app.frame();
        assert(fabs(app.dew.ui.store[findFirstScrollView(app.dew.ui.store)].scrollY - 100f) < 0.5f);

        app.requestRebuild();
        app.frame();
        assert(fabs(app.dew.ui.store[findFirstScrollView(app.dew.ui.store)].scrollY - 100f) < 0.5f);

        assert(app.wheel(wheelEvent(150, 100, 0, -1f)));
        app.frame();
        assert(fabs(app.dew.ui.store[findFirstScrollView(app.dew.ui.store)].scrollY - 200f) < 0.5f);
    }

    // 5. Nested ScrollView hit-testing prefers innermost scrollable view and falls back to outer when inner fits.
    {
        UiBuilder ui;
        beginUi(ui);
        scope (exit)
            endUi();

        Widget[] innerRows;
        foreach (_; 0 .. 10)
            innerRows ~= Container().height(30).width(Length.percent(100));
        auto innerScrollable = ScrollView(VStack(innerRows).spacing(0).width(Length.percent(100)))
            .width(200).height(100).clipContent(true);

        auto innerFits = ScrollView(Container().height(40).width(Length.percent(100)))
            .width(200).height(100).clipContent(true);

        auto outer = ScrollView(
            VStack(
                innerScrollable,
                innerFits,
                Container().height(400).width(Length.percent(100))
            ).spacing(0).width(Length.percent(100))
        ).width(300).height(250).clipContent(true);

        import dew.layout : layoutTree;
        layoutTree(ui.store, outer.id, 300, 250);

        // Over innerScrollable -> scrolls inner, not outer.
        assert(wheelScroll(ui.store, 50, 50, 50f));
        assert(fabs(ui.store[innerScrollable.id].scrollY - 50f) < 0.5f);
        assert(fabs(ui.store[outer.id].scrollY) < 0.5f);

        // Over innerFits (non-scrollable) -> passes through to outer.
        assert(wheelScroll(ui.store, 50, 150, 50f));
        assert(fabs(ui.store[innerFits.id].scrollY) < 0.5f);
        assert(fabs(ui.store[outer.id].scrollY - 50f) < 0.5f);
    }
}
