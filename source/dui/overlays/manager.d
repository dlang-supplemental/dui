/// Z-ordered floating overlay layer for dropdowns, popovers, and resizable menus.
module dui.overlays.manager;

import dew;
import dui.layout.scroll : wheelScroll;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max, min;

struct OverlayRect
{
    float x = 0, y = 0, w = 240, h = 220;
    bool valid;
}

/// Manages one active floating popover / dropdown / modal above the base tree.
struct OverlayManager
{
    string activeId;
    float anchorX = 100, anchorY = 100, anchorW = 100, anchorH = 32;
    float width = 260;
    float height = 280;
    float minWidth = 180;
    float minHeight = 140;
    float activeMinWidth = 180;
    float activeMinHeight = 140;
    float maxWidth = 640;
    float maxHeight = 560;
    bool resizable;
    bool openRightOfAnchor;
    bool cursorAnchored;
    float scrollY = 0;

    UiBuilder overlayBuilder;
    NodeId overlayRoot;
    ThemePaintHints overlayHints;
    OverlayRect bounds;
    NodeId overlayHovered;
    NodeId overlayPressed;

    void delegate(float w, float h) @safe onResized;
    void delegate() @safe onDismiss;

    private bool resizing;
    private float dragStartX, dragStartY, dragStartW, dragStartH;

    bool isOpen() const @safe @nogc pure nothrow
    {
        return activeId.length > 0;
    }

    bool isResizing() const @safe @nogc pure nothrow
    {
        return resizing;
    }

    void close() @safe
    {
        if (!activeId.length)
            return;
        activeId = null;
        overlayRoot = NodeId.init;
        overlayHovered = NodeId.init;
        overlayPressed = NodeId.init;
        overlayBuilder.store.clear();
        overlayHints.clear();
        resizing = false;
        bounds = OverlayRect.init;
        if (onDismiss !is null)
            onDismiss();
    }

    void open(string id, float ax, float ay, float aw, float ah,
        float w = 260, float h = 280, bool allowResize = false, bool rightOfAnchor = false,
        float minW = -1, float minH = -1) @safe
    {
        activeId = id;
        anchorX = ax;
        anchorY = ay;
        anchorW = aw;
        anchorH = ah;
        width = w;
        height = h;
        activeMinWidth = minW > 0 ? minW : minWidth;
        activeMinHeight = minH > 0 ? minH : minHeight;
        resizable = allowResize;
        openRightOfAnchor = rightOfAnchor;
        cursorAnchored = false;
        scrollY = 0;
        resizing = false;
    }

    /// Open a compact dropdown menu directly below an anchor box (clamping/flipping to viewport).
    void openMenuBelowAnchor(string id, float ax, float ay, float aw, float ah,
        float w, float h, float minW = 120, float minH = 32) @safe
    {
        open(id, ax, ay, aw, ah, w, h, false, false, minW, minH);
    }

    /// Open a context menu directly at cursor `(x, y)` with viewport edge flipping.
    void openAtPoint(string id, float x, float y, float w, float h,
        float minW = 120, float minH = 32) @safe
    {
        open(id, x, y, 0, 0, w, h, false, false, minW, minH);
        cursorAnchored = true;
    }

    /// Build, lay out, clamp to viewport, and paint the overlay into `list`.
    void renderOverlay(Widget delegate(ref UiBuilder ui, float w, float h) @safe contentBuilder,
        float viewportW, float viewportH, ref DisplayList list,
        const ref ThemeTokens tokens, PaintInteractionState interaction) @safe
    {
        if (!isOpen() || contentBuilder is null)
            return;

        float pw = clampVal(width, activeMinWidth, min(maxWidth, max(activeMinWidth, viewportW - 24)));
        float ph = clampVal(height, activeMinHeight, min(maxHeight, max(activeMinHeight, viewportH - 24)));

        float px, py;
        if (cursorAnchored)
        {
            px = anchorX;
            py = anchorY;
            if (px + pw > viewportW - 8)
                px = max(8.0f, anchorX - pw);
            if (py + ph > viewportH - 8)
                py = max(8.0f, anchorY - ph);
        }
        else
        {
            px = openRightOfAnchor ? (anchorX + anchorW + 8) : anchorX;
            py = openRightOfAnchor ? anchorY : (anchorY + anchorH + 6);
            if (px + pw > viewportW - 10)
                px = max(10.0f, viewportW - pw - 10);
            if (py + ph > viewportH - 10)
            {
                const aboveY = anchorY - ph - 6;
                py = aboveY >= 10 ? aboveY : max(10.0f, viewportH - ph - 10);
            }
        }
        bounds = OverlayRect(px, py, pw, ph, true);

        overlayBuilder.beginFrame();
        overlayHints.clear();
        beginUi(overlayBuilder);
        beginPaintHints(overlayHints);
        scope (exit)
            endPaintHints();

        auto content = contentBuilder(overlayBuilder, pw, ph);
        auto shell = hintSurface(
            Container(content)
                .width(pw)
                .height(ph)
                .padding(6)
                .clipContent(true),
            SurfaceRole.popover, true);
        overlayRoot = shell.id;

        import dew.layout : layoutTree;
        layoutTree(overlayBuilder.store, overlayRoot, pw, ph);
        // Shift overlay subtree to (px, py)
        shiftSubtree(overlayBuilder.store, overlayRoot, px, py);

        // Soft drop-shadow behind floating surface
        list.fillRoundedRect(px + 2, py + 4, pw, ph, tokens.metrics.radiusGroup + 1,
            ColorRgba(0, 0, 0, 48));
        auto ovInteraction = PaintInteractionState(interaction.focused, overlayHovered, overlayPressed);
        paintThemedTree(overlayBuilder.store, overlayRoot, list, tokens, overlayHints, ovInteraction);

        if (resizable)
        {
            // Subtle bottom-right resize grip
            const gx = px + pw - 12;
            const gy = py + ph - 12;
            list.line(gx + 2, gy + 9, gx + 9, gy + 2, 1.3f, tokens.colors.tertiaryLabel);
            list.line(gx + 6, gy + 9, gx + 9, gy + 6, 1.3f, tokens.colors.tertiaryLabel);
        }
    }

    bool handlePointer(ref PointerRouter router, PointerEvent ev) @safe
    {
        if (!isOpen() || !bounds.valid)
            return false;

        if (resizing)
        {
            if (ev.phase == PointerPhase.Move)
            {
                width = clampVal(dragStartW + (ev.x - dragStartX), minWidth, maxWidth);
                height = clampVal(dragStartH + (ev.y - dragStartY), minHeight, maxHeight);
                if (onResized !is null)
                    onResized(width, height);
                return true;
            }
            if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
            {
                resizing = false;
                if (onResized !is null)
                    onResized(width, height);
                return true;
            }
        }

        const inResizeGrip = resizable
            && ev.x >= bounds.x + bounds.w - 16 && ev.x <= bounds.x + bounds.w
            && ev.y >= bounds.y + bounds.h - 16 && ev.y <= bounds.y + bounds.h;
        if (ev.phase == PointerPhase.Down && inResizeGrip)
        {
            resizing = true;
            dragStartX = ev.x;
            dragStartY = ev.y;
            dragStartW = width;
            dragStartH = height;
            return true;
        }

        const inside = ev.x >= bounds.x && ev.x <= bounds.x + bounds.w
            && ev.y >= bounds.y && ev.y <= bounds.y + bounds.h;
        if (!inside)
        {
            if (ev.phase == PointerPhase.Down)
            {
                close();
                return ev.button != PointerButton.Right;
            }
            return false;
        }

        if (overlayRoot.valid)
        {
            auto hit = hitInteractive(overlayBuilder.store, overlayRoot, ev.x, ev.y, ev);
            if (ev.phase == PointerPhase.Move)
                overlayHovered = hit;
            else if (ev.phase == PointerPhase.Down)
            {
                overlayHovered = hit;
                overlayPressed = hit;
            }
            else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
            {
                overlayPressed = NodeId.init;
                overlayHovered = ev.phase == PointerPhase.Up ? hit : NodeId.init;
            }
            router.dispatch(overlayBuilder.store, overlayRoot, ev);
            return true;
        }
        return true;
    }

    bool handleKey(ref PointerRouter router, KeyEvent ev) @safe
    {
        if (!isOpen())
            return false;
        if (ev.phase == KeyPhase.Down && ev.key == "Escape")
        {
            close();
            return true;
        }
        if (overlayRoot.valid)
            return router.dispatchKey(overlayBuilder.store, overlayRoot, ev);
        return true;
    }

    bool handleTextInput(ref PointerRouter router, TextInputEvent ev) @safe
    {
        if (!isOpen() || !overlayRoot.valid)
            return false;
        return router.dispatchTextInput(overlayBuilder.store, overlayRoot, ev);
    }

    bool handleWheel(WheelEvent ev, float wheelStepPx = 108.0f) @safe
    {
        if (!isOpen() || !bounds.valid)
            return false;
        const inside = ev.x >= bounds.x && ev.x <= bounds.x + bounds.w
            && ev.y >= bounds.y && ev.y <= bounds.y + bounds.h;
        if (!inside)
            return false;
        return wheelScroll(overlayBuilder.store, ev.x, ev.y, -ev.dy * wheelStepPx);
    }

private:
    static void shiftSubtree(ref NodeStore store, NodeId id, float dx, float dy) @safe @nogc nothrow
    {
        if (!id.valid)
            return;
        store[id].x += dx;
        store[id].y += dy;
        for (auto c = store[id].firstChild; c.valid; c = store[c].nextSibling)
            shiftSubtree(store, c, dx, dy);
    }

    static float clampVal(float v, float lo, float hi) @safe @nogc pure nothrow
    {
        if (hi < lo) return lo;
        return v < lo ? lo : (v > hi ? hi : v);
    }
}

/// Manages hover-dwell anchored flyout overlays (e.g. collapsed icon-rail labels and scrollable
/// section/tab-group menus). Waits `dwellMs` (default 500ms) before fading in over `fadeInMs`
/// (140ms), stays interactive across the icon-to-flyout bridge, and fades out fast on leave/defocus.
struct HoverFlyoutController
{
    import core.time : MonoTime;

    float dwellMs = 500f;
    float fadeInMs = 140f;
    float fadeOutMs = 50f;
    float bridgePx = 14f;

    string pendingId;
    bool pendingIsGroup;
    string pendingLabel;
    float anchorX, anchorY, anchorW, anchorH;

    string activeId;
    bool activeIsGroup;
    string activeLabel;
    float opacity = 0f;
    private bool _fadingOut;
    private bool _hasHoverTime;
    private MonoTime _hoverStart;
    private MonoTime _animStart;
    private float _animFromOpacity = 0f;

    UiBuilder flyoutBuilder;
    NodeId flyoutRoot;
    ThemePaintHints flyoutHints;
    OverlayRect bounds;
    NodeId flyoutHovered;
    NodeId flyoutPressed;

    bool isVisible() const @safe @nogc pure nothrow
    {
        return activeId.length > 0 && opacity > 0.01f;
    }

    bool hasActiveTimer() const @safe @nogc pure nothrow
    {
        return (pendingId.length > 0 && activeId != pendingId)
            || (activeId.length > 0 && (_fadingOut || opacity < 0.999f));
    }

    void dismissImmediate() @safe
    {
        pendingId = null;
        pendingLabel = null;
        activeId = null;
        activeLabel = null;
        opacity = 0f;
        _fadingOut = false;
        _hasHoverTime = false;
        flyoutRoot = NodeId.init;
        flyoutHovered = NodeId.init;
        flyoutPressed = NodeId.init;
        flyoutBuilder.store.clear();
        flyoutHints.clear();
        bounds = OverlayRect.init;
    }

    void beginFadeOut() @safe nothrow
    {
        pendingId = null;
        pendingLabel = null;
        _hasHoverTime = false;
        if (!activeId.length || _fadingOut)
            return;
        _fadingOut = true;
        _animFromOpacity = opacity;
        _animStart = MonoTime.currTime;
    }

    bool pointInAnchorOrBridgeOrFlyout(float x, float y) const @safe @nogc pure nothrow
    {
        if (x >= anchorX && x <= anchorX + anchorW && y >= anchorY && y <= anchorY + anchorH)
            return true;
        if (!bounds.valid)
            return false;
        if (x >= bounds.x && x <= bounds.x + bounds.w && y >= bounds.y && y <= bounds.y + bounds.h)
            return true;
        // Bridge between trigger icon right edge and flyout left edge.
        const bx0 = anchorX + anchorW;
        const bx1 = bounds.x + 2f;
        const by0 = anchorY < bounds.y ? anchorY : bounds.y;
        const by1 = (anchorY + anchorH) > (bounds.y + bounds.h) ? (anchorY + anchorH) : (bounds.y + bounds.h);
        if (bx1 >= bx0 - 2f && x >= bx0 - 2f && x <= bx1 + bridgePx && y >= by0 && y <= by1)
            return true;
        return false;
    }

    void onPointerMove(ref NodeStore store, NodeId root, const ref ThemePaintHints hints,
        float x, float y) @safe
    {
        // Keep open if pointer is on the active flyout or the bridge to it.
        if (activeId.length && !_fadingOut && bounds.valid && pointInAnchorOrBridgeOrFlyout(x, y))
        {
            if (flyoutRoot.valid && x >= bounds.x && x <= bounds.x + bounds.w
                && y >= bounds.y && y <= bounds.y + bounds.h)
            {
                flyoutHovered = hitInteractive(flyoutBuilder.store, flyoutRoot, x, y, mouseMove(x, y, false));
            }
            return;
        }

        // Hit-test for any node carrying `hoverFlyoutId`.
        NodeId found;
        findFlyoutNode(store, root, hints, x, y, found);
        if (found.valid)
        {
            const h = hints.lookup(found);
            const n = store[found];
            if (activeId == h.hoverFlyoutId && !_fadingOut)
                return;
            if (pendingId != h.hoverFlyoutId)
            {
                if (activeId.length && activeId != h.hoverFlyoutId)
                    dismissImmediate();
                pendingId = h.hoverFlyoutId;
                pendingIsGroup = h.hoverFlyoutIsGroup;
                pendingLabel = h.hoverFlyoutLabel;
                anchorX = n.x;
                anchorY = n.y;
                anchorW = n.w;
                anchorH = n.h;
                _hoverStart = MonoTime.currTime;
                _hasHoverTime = true;
            }
            return;
        }

        // Pointer left trigger, bridge, and flyout.
        pendingId = null;
        pendingLabel = null;
        _hasHoverTime = false;
        if (activeId.length && !_fadingOut)
            beginFadeOut();
    }

    bool tick(float dtOverrideMs = -1f) @safe
    {
        import std.algorithm : clamp;
        const now = MonoTime.currTime;
        bool changed = false;

        if (pendingId.length && activeId != pendingId && _hasHoverTime)
        {
            const elapsed = dtOverrideMs > 0f
                ? dtOverrideMs
                : (cast(float)(now - _hoverStart).total!"usecs" / 1000.0f);
            if (elapsed >= dwellMs)
            {
                activeId = pendingId;
                activeIsGroup = pendingIsGroup;
                activeLabel = pendingLabel;
                pendingId = null;
                _hasHoverTime = false;
                _fadingOut = false;
                opacity = 0.05f;
                _animFromOpacity = 0.0f;
                _animStart = now;
                changed = true;
            }
        }

        if (activeId.length)
        {
            if (_fadingOut)
            {
                const elapsed = dtOverrideMs > 0f
                    ? dtOverrideMs
                    : (cast(float)(now - _animStart).total!"usecs" / 1000.0f);
                const t = fadeOutMs > 1f ? clamp(elapsed / fadeOutMs, 0f, 1f) : 1f;
                opacity = _animFromOpacity * (1f - t);
                changed = true;
                if (t >= 1f)
                    dismissImmediate();
            }
            else if (opacity < 0.999f)
            {
                const elapsed = dtOverrideMs > 0f
                    ? dtOverrideMs
                    : (cast(float)(now - _animStart).total!"usecs" / 1000.0f);
                const t = fadeInMs > 1f ? clamp(elapsed / fadeInMs, 0f, 1f) : 1f;
                opacity = _animFromOpacity + (1f - _animFromOpacity) * t;
                changed = true;
            }
        }
        return changed;
    }

    void render(Widget delegate(ref UiBuilder ui, float w, float h) @safe contentBuilder,
        float viewportW, float viewportH, ref DisplayList list,
        const ref ThemeTokens tokens, PaintInteractionState interaction) @safe
    {
        if (!isVisible() || contentBuilder is null)
            return;

        float maxW = activeIsGroup ? 248f : 220f;
        float maxH = activeIsGroup ? min(320f, max(120f, viewportH - 24f)) : 40f;
        float pw = activeIsGroup ? maxW : min(maxW, max(90f, viewportW - 24f));
        float ph = activeIsGroup ? maxH : 34f;

        if (!activeIsGroup)
        {
            import dew.layout : measureText;
            const tw = measureText(activeLabel, tokens.metrics.fontBody, false, tokens.metrics.fontFamily);
            pw = min(maxW, max(64f, tw + 24f));
        }

        float px = anchorX + anchorW + 6f;
        float py = activeIsGroup ? anchorY : (anchorY + (anchorH - ph) * 0.5f);
        if (px + pw > viewportW - 8f)
            px = max(8f, anchorX - pw - 6f);
        if (py + ph > viewportH - 8f)
            py = max(8f, viewportH - ph - 8f);
        if (py < 8f)
            py = 8f;
        bounds = OverlayRect(px, py, pw, ph, true);

        flyoutBuilder.beginFrame();
        flyoutHints.clear();
        beginUi(flyoutBuilder);
        beginPaintHints(flyoutHints);
        scope (exit)
            endPaintHints();

        auto content = contentBuilder(flyoutBuilder, pw, ph);
        auto shell = hintSurface(
            Container(content)
                .width(pw)
                .height(activeIsGroup ? Length.px(ph) : Length.px(ph))
                .padding(activeIsGroup ? 6 : 0)
                .clipContent(true),
            SurfaceRole.popover, true, 8f);
        flyoutRoot = shell.id;

        import dew.layout : layoutTree;
        layoutTree(flyoutBuilder.store, flyoutRoot, pw, ph);
        OverlayManager.shiftSubtree(flyoutBuilder.store, flyoutRoot, px, py);

        const bool useOp = opacity < 0.999f;
        if (useOp)
            list.pushOpacity(opacity);
        scope (exit)
            if (useOp)
                list.popOpacity();

        list.fillRoundedRect(px + 2, py + 4, pw, ph, 8f, ColorRgba(0, 0, 0, 44));
        auto ovInteraction = PaintInteractionState(interaction.focused, flyoutHovered, flyoutPressed);
        paintThemedTree(flyoutBuilder.store, flyoutRoot, list, tokens, flyoutHints, ovInteraction);
    }

    bool handlePointer(ref PointerRouter router, PointerEvent ev) @safe
    {
        if (!isVisible() || !bounds.valid)
            return false;
        const inside = ev.x >= bounds.x && ev.x <= bounds.x + bounds.w
            && ev.y >= bounds.y && ev.y <= bounds.y + bounds.h;
        if (!inside)
        {
            if (ev.phase == PointerPhase.Down)
                dismissImmediate();
            return false;
        }
        if (flyoutRoot.valid)
        {
            auto hit = hitInteractive(flyoutBuilder.store, flyoutRoot, ev.x, ev.y, ev);
            if (ev.phase == PointerPhase.Move)
                flyoutHovered = hit;
            else if (ev.phase == PointerPhase.Down)
            {
                flyoutHovered = hit;
                flyoutPressed = hit;
            }
            else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
            {
                flyoutPressed = NodeId.init;
                flyoutHovered = ev.phase == PointerPhase.Up ? hit : NodeId.init;
            }
            router.dispatch(flyoutBuilder.store, flyoutRoot, ev);
            return true;
        }
        return false;
    }

    bool handleWheel(WheelEvent ev, float wheelStepPx = 108.0f) @safe
    {
        if (!isVisible() || !bounds.valid || !activeIsGroup)
            return false;
        const inside = ev.x >= bounds.x && ev.x <= bounds.x + bounds.w
            && ev.y >= bounds.y && ev.y <= bounds.y + bounds.h;
        if (!inside)
            return false;
        return wheelScroll(flyoutBuilder.store, ev.x, ev.y, -ev.dy * wheelStepPx);
    }

private:
    static void findFlyoutNode(ref NodeStore store, NodeId id, const ref ThemePaintHints hints,
        float px, float py, ref NodeId found) @safe @nogc nothrow
    {
        if (!id.valid)
            return;
        ref Node n = store[id];
        const inside = px >= n.x && py >= n.y && px <= n.x + n.w && py <= n.y + n.h;
        if (!inside && n.clipContent)
            return;
        if (inside && hints.lookup(id).hoverFlyoutId.length)
            found = id;
        for (auto ch = n.firstChild; ch.valid; ch = store[ch].nextSibling)
            findFlyoutNode(store, ch, hints, px, py, found);
    }
}

unittest
{
    import dui.display.text : Label;
    UiBuilder ui;
    ThemePaintHints hints;
    beginUi(ui);
    beginPaintHints(hints);
    auto icon = hintHoverFlyout(Container().width(38).height(38), "group:harnesses", true, "Harnesses");
    endPaintHints();
    endUi();
    import dew.layout : layoutTree;
    layoutTree(ui.store, icon.id, 38, 38);

    HoverFlyoutController ctrl;
    ctrl.onPointerMove(ui.store, icon.id, hints, 16, 16);
    assert(!ctrl.isVisible());
    assert(ctrl.hasActiveTimer());
    // Before 500ms dwell threshold -> still closed
    ctrl.tick(400f);
    assert(!ctrl.isVisible());
    // Past 500ms dwell threshold -> visible and fading in
    ctrl.tick(520f);
    assert(ctrl.isVisible());
    // Leave trigger -> fast fade out then closed
    ctrl.onPointerMove(ui.store, icon.id, hints, 400, 400);
    ctrl.tick(80f);
    assert(!ctrl.isVisible());
}
