/// Reusable settings deep-linking: jump, scroll-to-anchor, and highlight pulse.
module dui.navigation.deep_link;

import dew;
import dew.layout : shiftSubtree;
import dui.theme_paint : SurfaceRole, hintSurface;
import std.math : fabs, isFinite;

/// Tracks an active setting deep-link target and transient highlight timer.
struct DeepLinkController
{
    string targetId;
    float highlightMs = 0;
    bool pendingScroll;

    /// Jump to `id`, invoke `openContainer` (e.g. switch to Settings page), and schedule scroll + highlight.
    void jumpTo(string id, void delegate() @safe openContainer, float durationMs = 2400f) @safe
    {
        targetId = id;
        highlightMs = durationMs > 0 ? durationMs : 2400f;
        pendingScroll = true;
        if (openContainer !is null)
            openContainer();
    }

    bool animating() const @safe @nogc pure nothrow
    {
        return targetId.length > 0 && highlightMs > 0;
    }

    bool isHighlighted(const(char)[] id) const @safe @nogc pure nothrow
    {
        return animating() && targetId == id;
    }

    /// Advance highlight countdown. Returns true while still highlighted.
    bool tick(float dtMs) @safe @nogc nothrow
    {
        if (!animating())
            return false;
        highlightMs -= dtMs;
        if (highlightMs <= 0)
        {
            highlightMs = 0;
            targetId = null;
            return false;
        }
        return true;
    }
}

/// Wrap `content` in an anchor surface that pulses with `SurfaceRole.highlightTarget` when targeted.
Widget settingAnchor(ref DeepLinkController dl, string id, Widget content) @safe
{
    auto box = VStack(content)
        .padding(dl.isHighlighted(id) ? 6f : 0f)
        .width(Length.percent(100))
        .alignItems(AlignItems.Stretch)
        .anchorId(id);
    return dl.isHighlighted(id) ? hintSurface(box, SurfaceRole.highlightTarget, true) : box;
}

/// Find the laid-out node matching `targetId` inside `scrollViewId` and compute the `scrollY`
/// offset needed to bring it near the top (`topMargin`). Returns true when `scrollY` changed.
bool resolveDeepLinkScroll(ref NodeStore store, NodeId scrollViewId, const(char)[] targetId,
    ref float scrollY, float topMargin = 20f) @safe nothrow
{
    if (!targetId.length || !scrollViewId.valid || scrollViewId.index >= store.length)
        return false;
    NodeId found;
    foreach (i, ref n; store.nodes)
    {
        if (n.anchorId == targetId)
        {
            found = NodeId(cast(uint) i);
            break;
        }
    }
    if (!found.valid)
        return false;

    ref Node sv = store[scrollViewId];
    ref Node target = store[found];
    // Convert current painted y (which already subtracted sv.scrollY) back to unscrolled content y.
    const unscrolledTargetY = (target.y + sv.scrollY) - sv.y;
    float desired = unscrolledTargetY - topMargin;
    if (desired < 0)
        desired = 0;

    float contentBottom = sv.y + sv.padY;
    for (auto c = sv.firstChild; c.valid; c = store[c].nextSibling)
    {
        const b = store[c].y + store[c].h + store[c].marginBottom + sv.scrollY + sv.overscrollY;
        if (isFinite(b) && b > contentBottom)
            contentBottom = b;
    }
    const extent = (contentBottom - sv.y) + sv.padY;
    const maxOff = (sv.h > 0 && isFinite(extent) && extent > sv.h) ? (extent - sv.h) : 0f;
    if (!isFinite(desired))
        desired = 0f;
    if (desired > maxOff)
        desired = maxOff;

    if (desired == scrollY)
        return false;
    const float oldS = sv.scrollY;
    const float delta = desired - oldS;
    scrollY = desired;
    sv.scrollY = desired;
    if (fabs(delta) > 1e-4f)
    {
        for (auto c = sv.firstChild; c.valid; c = store[c].nextSibling)
            shiftSubtree(store, c, 0, -delta);
    }
    return true;
}

unittest
{
    import dew.layout : layoutTree;

    DeepLinkController dl;
    bool opened;
    dl.jumpTo("workspace.code_root", () { opened = true; }, 1000f);
    assert(opened);
    assert(dl.isHighlighted("workspace.code_root"));
    assert(!dl.isHighlighted("other"));

    DuiAppDummy:
    {
        UiBuilder b;
        beginUi(b);
        scope (exit)
            endUi();
        auto sv = ScrollView(
            VStack(
                Container().height(300),
                settingAnchor(dl, "workspace.code_root", Text("Code root"))
            ).spacing(10).width(Length.percent(100))
        ).width(400).height(150);
        layoutTree(b.store, sv.id, 400, 150);

        float sy = 0;
        assert(resolveDeepLinkScroll(b.store, sv.id, "workspace.code_root", sy));
        assert(sy > 150f);
    }

    assert(dl.tick(500f));
    assert(!dl.tick(600f));
    assert(!dl.animating());
}
