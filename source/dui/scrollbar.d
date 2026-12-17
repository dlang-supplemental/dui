/// Two-mode scrollbar component: proximity-expanding & macOS-style auto-hide overlay.
module dui.scrollbar;

import core.time : MonoTime;
import dew;
import dui.overlay : maxScrollYFor;
import dui.theme;
import std.algorithm : clamp, max, min;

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

/// Manages hit-testing, proximity expansion, macOS auto-hide visibility, and thumb dragging
/// for every `NodeKind.ScrollView` in the tree without forcing tree rebuilds.
struct ScrollbarController
{
    ScrollbarStyle style = ScrollbarStyle.proximityExpand;
    /// Safe inset from right window edge so users never accidentally grab window resize borders.
    float edgeInset = 6.0f;
    float proximityZone = 22.0f;

    private ScrollbarTrackState[] _tracks;
    private int _dragIdx = -1;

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

    /// Update tracked `ScrollView` rects and paint scrollbars into `list`.
    void paint(ref NodeStore store, ref DisplayList list, const ref ThemeColors c,
        float mouseX, float mouseY) @safe
    {
        // Rebuild track metadata preserving drag/activity state by NodeId index
        ScrollbarTrackState[] next;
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
            next ~= ts;
        }
        _tracks = next;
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
    }

    /// Handle pointer down/move/up on scrollbar hit zone. Returns true if consumed.
    bool handlePointer(ref NodeStore store, PointerEvent ev) @safe nothrow
    {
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
            store[t.scrollNode].scrollY = clamp(t.dragStartScrollY + (dy / travel) * t.maxScroll, 0.0f, t.maxScroll);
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
        if (ev.phase == PointerPhase.Down)
        {
            foreach (idx, ref t; _tracks)
            {
                const hitLeft = t.x + t.w - edgeInset - 14.0f;
                const hitRight = t.x + t.w - edgeInset + 2.0f;
                if (ev.x >= hitLeft && ev.x <= hitRight && ev.y >= t.y && ev.y <= t.y + t.h)
                {
                    if (!t.scrollNode.valid || t.scrollNode.index >= store.length)
                        continue;
                    ref Node sv = store[t.scrollNode];
                    const trackY = t.y + 4;
                    const trackH = max(16.0f, t.h - 8);
                    const viewRatio = clamp(t.h / (t.h + t.maxScroll), 0.08f, 1.0f);
                    const thumbH = max(24.0f, trackH * viewRatio);
                    const scrollRatio = clamp(sv.scrollY / t.maxScroll, 0.0f, 1.0f);
                    const thumbY = trackY + (trackH - thumbH) * scrollRatio;
                    if (ev.y < thumbY || ev.y > thumbY + thumbH)
                    {
                        // Jump to clicked track position
                        const frac = clamp((ev.y - trackY - thumbH * 0.5f) / max(1.0f, trackH - thumbH), 0.0f, 1.0f);
                        sv.scrollY = frac * t.maxScroll;
                    }
                    t.dragging = true;
                    t.dragStartMouseY = ev.y;
                    t.dragStartScrollY = sv.scrollY;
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
}
