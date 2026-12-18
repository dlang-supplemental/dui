/// Z-ordered floating overlay layer for dropdowns, popovers, and resizable menus.
module dui.overlay;

import dew;
import dew.layout : shiftSubtree;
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

    bool handleWheel(WheelEvent ev) @safe
    {
        if (!isOpen() || !bounds.valid)
            return false;
        const inside = ev.x >= bounds.x && ev.x <= bounds.x + bounds.w
            && ev.y >= bounds.y && ev.y <= bounds.y + bounds.h;
        if (!inside)
            return false;
        return wheelScroll(overlayBuilder.store, ev.x, ev.y, -ev.dy * 36.0f);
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

/// Shared scroll helper (in-place mutation of `ScrollView.scrollY` without triggering tree rebuild!).
bool wheelScroll(ref NodeStore store, float x, float y, float deltaY) @safe @nogc nothrow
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
    const maxS = maxScrollYFor(store, best);
    const oldS = store[best].scrollY;
    float next = oldS + deltaY;
    if (next < 0) next = 0;
    if (next > maxS) next = maxS;
    if (next == oldS)
        return false;
    store[best].scrollY = next;
    const float delta = next - oldS;
    for (auto c = store[best].firstChild; c.valid; c = store[c].nextSibling)
        shiftSubtree(store, c, 0, -delta);
    return true;
}

float maxScrollYFor(ref NodeStore store, NodeId svId) @safe @nogc nothrow
{
    if (!svId.valid)
        return 0;
    ref Node sv = store[svId];
    float contentBottom = sv.y + sv.padY;
    for (auto c = sv.firstChild; c.valid; c = store[c].nextSibling)
    {
        const b = store[c].y + store[c].h + sv.scrollY;
        if (b > contentBottom)
            contentBottom = b;
    }
    const contentH = contentBottom - sv.y + sv.padY;
    const availH = sv.h;
    return contentH > availH ? (contentH - availH) : 0;
}
