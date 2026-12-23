/// Floating hover tooltip controller rendered above the base tree and overlays.
module dui.overlays.tooltip;

import core.time : MonoTime;
import dew;
import dew.layout : measureText;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max, min;
import std.math : ceil;

/// Manages hover dwell timing, warm handoff between adjacent controls, viewport clamping,
/// fade-in opacity, and painting of the active floating tooltip.
struct TooltipController
{
    bool enabled = true;
    float showDelayMs = 400.0f;
    float warmWindowMs = 250.0f;
    float fadeInMs = 100.0f;
    bool forceVisible = false;

    NodeId pendingNode;
    string activeText;
    float anchorX = 0;
    float anchorY = 0;
    float anchorW = 0;
    float anchorH = 0;
    bool visible;
    float opacity = 0.0f;
    bool needsAnchorSync;

    private MonoTime hoverStart;
    private MonoTime fadeStart;
    private MonoTime lastDismissTime;
    private bool hasHoverStart;
    private bool hasWarmDismiss;
    private float simElapsedMs = 0f;
    private float simFadeMs = 0f;
    private bool useSimClock;

    /// Deepest-first hit test matching any node with a non-empty `tooltipText` hint.
    static NodeId hitTestTooltip(ref NodeStore store, NodeId id, const ref ThemePaintHints hints,
        float px, float py) @safe @nogc nothrow
    {
        if (!id.valid || id.index >= store.length)
            return NodeId.init;
        ref Node n = store[id];
        float lx = px, ly = py;
        n.transform.inversePoint(lx, ly, n.x, n.y, n.w, n.h);
        const inside = lx >= n.x && ly >= n.y && lx <= n.x + n.w && ly <= n.y + n.h;
        if (!inside && (n.clipContent || n.kind == NodeKind.ScrollView))
            return NodeId.init;

        NodeId found;
        for (auto ch = n.firstChild; ch.valid; ch = store[ch].nextSibling)
        {
            auto sub = hitTestTooltip(store, ch, hints, lx, ly);
            if (sub.valid)
                found = sub;
        }
        if (found.valid)
            return found;

        if (inside && hints.lookup(id).tooltipText.length > 0)
            return id;
        return NodeId.init;
    }

    /// Update hover tooltip state on pointer move in root logical coordinates.
    void onPointerMove(ref NodeStore store, NodeId root, const ref ThemePaintHints hints,
        float px, float py) @safe
    {
        if (!enabled)
        {
            dismiss();
            return;
        }
        const hit = hitTestTooltip(store, root, hints, px, py);
        if (!hit.valid)
        {
            if (visible)
            {
                lastDismissTime = MonoTime.currTime;
                hasWarmDismiss = true;
            }
            pendingNode = NodeId.init;
            activeText = null;
            visible = false;
            opacity = 0.0f;
            hasHoverStart = false;
            simElapsedMs = 0f;
            simFadeMs = 0f;
            useSimClock = false;
            return;
        }

        const n = store[hit];
        const tip = hints.lookup(hit).tooltipText;
        anchorX = n.x;
        anchorY = n.y;
        anchorW = n.w;
        anchorH = n.h;

        if (hit == pendingNode && tip == activeText)
            return;

        const now = MonoTime.currTime;
        const bool warm = visible
            || (hasWarmDismiss && (now - lastDismissTime).total!"msecs" <= cast(long) warmWindowMs);

        pendingNode = hit;
        activeText = tip;
        if (warm || forceVisible || showDelayMs <= 0f)
        {
            visible = true;
            opacity = 1.0f;
            hasHoverStart = false;
            hasWarmDismiss = false;
            simElapsedMs = showDelayMs;
            simFadeMs = fadeInMs;
            useSimClock = false;
        }
        else
        {
            visible = false;
            opacity = 0.0f;
            hoverStart = now;
            hasHoverStart = true;
            simElapsedMs = 0f;
            simFadeMs = 0f;
            useSimClock = false;
        }
    }

    /// Immediately clear tooltip without setting a warm handoff window.
    void dismiss() @safe nothrow
    {
        pendingNode = NodeId.init;
        activeText = null;
        visible = false;
        opacity = 0.0f;
        hasHoverStart = false;
        hasWarmDismiss = false;
        simElapsedMs = 0f;
        simFadeMs = 0f;
        useSimClock = false;
    }

    /// Re-sync the hovered node ID and anchor rect after a tree rebuild + layout pass.
    void syncAfterLayout(ref NodeStore store, NodeId root, const ref ThemePaintHints hints,
        float lastX, float lastY) @safe
    {
        needsAnchorSync = false;
        if (!enabled || !activeText.length)
            return;
        const hit = hitTestTooltip(store, root, hints, lastX, lastY);
        if (!hit.valid)
        {
            dismiss();
            return;
        }
        const n = store[hit];
        const tip = hints.lookup(hit).tooltipText;
        pendingNode = hit;
        activeText = tip;
        anchorX = n.x;
        anchorY = n.y;
        anchorW = n.w;
        anchorH = n.h;
    }

    bool hasActiveTimer() const @safe nothrow
    {
        return enabled && activeText.length > 0 && (!visible || opacity < 1.0f);
    }

    /// Advance dwell/fade timers. Pass `dtMs > 0` for deterministic tests, or `0` for wall clock.
    bool tick(float dtMs = 0f) @safe nothrow
    {
        if (!enabled || !activeText.length)
            return false;

        if (forceVisible)
        {
            const changed = !visible || opacity < 1.0f;
            visible = true;
            opacity = 1.0f;
            return changed;
        }

        if (visible && opacity >= 1.0f)
            return false;

        bool changed = false;
        if (dtMs > 0f)
        {
            useSimClock = true;
            if (!visible)
            {
                simElapsedMs += dtMs;
                if (simElapsedMs >= showDelayMs)
                {
                    const overflow = simElapsedMs - showDelayMs;
                    visible = true;
                    changed = true;
                    if (fadeInMs <= 0f)
                    {
                        opacity = 1.0f;
                        simFadeMs = 0f;
                    }
                    else
                    {
                        simFadeMs = overflow;
                        const next = min(1.0f, simFadeMs / fadeInMs);
                        if (next != opacity)
                            opacity = next;
                    }
                }
            }
            else if (opacity < 1.0f)
            {
                simFadeMs += dtMs;
                const next = fadeInMs <= 0f ? 1.0f : min(1.0f, simFadeMs / fadeInMs);
                if (next != opacity)
                {
                    opacity = next;
                    changed = true;
                }
            }
            return changed;
        }

        if (useSimClock || !hasHoverStart)
            return false;

        const now = MonoTime.currTime;
        if (!visible)
        {
            const elapsedMs = cast(float)(now - hoverStart).total!"msecs";
            if (elapsedMs >= showDelayMs)
            {
                visible = true;
                fadeStart = now;
                opacity = fadeInMs <= 0f ? 1.0f : 0.0f;
                changed = true;
            }
        }
        if (visible && opacity < 1.0f)
        {
            const fms = cast(float)(now - fadeStart).total!"msecs";
            const next = fadeInMs <= 0f ? 1.0f : min(1.0f, fms / fadeInMs);
            if (next != opacity)
            {
                opacity = next;
                changed = true;
            }
        }
        return changed;
    }

    /// Compute the clamped tooltip rectangle for testing and painting.
    void computeRect(float viewportW, float viewportH, out float px, out float py,
        out float tipW, out float tipH) const @safe @nogc nothrow
    {
        enum float fontSize = 12f;
        enum float padX = 8f;
        enum float padY = 5f;
        enum float margin = 8f;
        enum float gap = 6f;

        const tw = measureText(activeText, fontSize, false);
        tipW = ceil(tw) + padX * 2f + 2f;
        tipH = fontSize * 1.3f + padY * 2f;

        if (anchorY < 72f || anchorY - tipH - gap < margin)
            py = anchorY + anchorH + gap;
        else
            py = anchorY - tipH - gap;

        const maxY = max(margin, viewportH - tipH - margin);
        py = min(max(py, margin), maxY);

        px = anchorX + (anchorW - tipW) * 0.5f;
        const maxX = max(margin, viewportW - tipW - margin);
        px = min(max(px, margin), maxX);
    }

    /// Paint the floating tooltip into `list` above all widgets and overlays.
    void paint(ref DisplayList list, const ref ThemeTokens tokens, float viewportW, float viewportH) @safe
    {
        if (!enabled || (!visible && !forceVisible) || !activeText.length || opacity <= 0.01f)
            return;

        const float alpha = forceVisible ? 1.0f : min(1.0f, max(0.0f, opacity));
        float px, py, tipW, tipH;
        computeRect(viewportW, viewportH, px, py, tipW, tipH);

        const float r = tokens.metrics.radiusControl;
        auto scaleAlpha = (ColorRgba col) @safe @nogc pure nothrow {
            col.a = cast(ubyte)(col.a * alpha);
            return col;
        };

        // Subtle drop shadow
        list.fillRoundedRect(px + 1f, py + 2f, tipW, tipH, r, ColorRgba(0, 0, 0, cast(ubyte)(56 * alpha)));
        // Surface + crisp 1px border
        list.fillRoundedRect(px, py, tipW, tipH, r, scaleAlpha(tokens.colors.popoverBackground));
        list.strokeRect(px, py, tipW, tipH, scaleAlpha(tokens.colors.cardBorder), 1f, r);

        // Centered label text
        enum float fontSize = 12f;
        const tw = measureText(activeText, fontSize, false);
        const tx = px + (tipW - tw) * 0.5f;
        const ty = py + tipH * 0.5f + fontSize * 0.34f;
        list.textRun(tx, ty, fontSize, false, activeText, scaleAlpha(tokens.colors.label));
    }
}


import dui.display.text : Label;
import dui.theme : LabelStyle;
/// Attach a floating hover tooltip to `trigger` (managed by `DuiApp.tooltips`).
Widget Tooltip(Widget trigger, const(char)[] tipText) @safe
{
    return hintTooltip(trigger, tipText);
}

/// Inline tooltip wrapper (renders tip pill below trigger when `visible`).
Widget Tooltip(Widget trigger, const(char)[] tipText, bool visible) @safe
{
    if (!visible)
        return trigger;
    auto pill = hintSurface(
        HStack(hintSurface(Label(tipText, LabelStyle.caption), SurfaceRole.tooltip))
            .padding(4)
            .alignItems(AlignItems.Center),
        SurfaceRole.tooltip, false, 4);
    return VStack(trigger, pill).spacing(4);
}


unittest
{
    import dui.app;
    import dui.controls.button : ThemeToggleButton, VectorIconButton;
import dui.display.text : Label;
import dui.layout.chrome : WindowTitleBar;
    import dui.icons_lucide;

    DuiApp app;
    app.init((ref UiBuilder ui) {
        return WindowTitleBar(
            WindowChromeMode.native_,
            [Label("Demo", LabelStyle.title3)],
            [
                VectorIconButton(lucideRefreshCw(), null, ButtonVariant.plain, false, 30f, 16f,
                    SurfaceRole.listRow, "Refresh live Registry PATH"),
                ThemeToggleButton(true, null),
            ]
        );
    }, new SoftwareBackend(800, 400));

    app.dew.resize(800, 400);
    app.frame();

    // Rightmost button is ThemeToggleButton; second-rightmost is Refresh.
    NodeId refreshId, themeId;
    size_t tipCount;
    foreach (i, ref n; app.dew.ui.store.nodes)
    {
        const tip = app.paintHints.lookup(NodeId(cast(uint) i)).tooltipText;
        if (tip == "Refresh live Registry PATH")
            refreshId = NodeId(cast(uint) i);
        else if (tip == "Switch to light theme")
            themeId = NodeId(cast(uint) i);
        if (tip.length)
            tipCount++;
    }
    assert(tipCount == 2);
    assert(refreshId.valid && themeId.valid);

    const rn = app.dew.ui.store[refreshId];
    const tn = app.dew.ui.store[themeId];

    // 1. Hover delay before activation
    app.pointer(mouseMove(rn.x + rn.w * 0.5f, rn.y + rn.h * 0.5f));
    assert(!app.tooltips.visible);
    assert(app.hasActiveAnimations());
    app.frame(200f);
    assert(!app.tooltips.visible);
    app.frame(320f);
    assert(app.tooltips.visible && app.tooltips.opacity >= 0.99f);
    assert(app.tooltips.activeText == "Refresh live Registry PATH");

    // Check right-edge viewport clamping & below-topbar placement
    float px, py, tipW, tipH;
    app.tooltips.computeRect(800, 400, px, py, tipW, tipH);
    assert(px >= 8.0f && px + tipW <= 792.0f);
    assert(py >= rn.y + rn.h);

    // 2. Warm handoff to adjacent ThemeToggleButton appears immediately
    app.pointer(mouseMove(tn.x + tn.w * 0.5f, tn.y + tn.h * 0.5f));
    assert(app.tooltips.visible);
    assert(app.tooltips.activeText == "Switch to light theme");
    app.tooltips.computeRect(800, 400, px, py, tipW, tipH);
    assert(px >= 8.0f && px + tipW <= 792.0f);

    // 3. Immediate dismissal on click and PointerPhase.Cancel
    app.pointer(mouseDown(tn.x + tn.w * 0.5f, tn.y + tn.h * 0.5f));
    assert(!app.tooltips.visible && app.tooltips.activeText.length == 0);

    app.pointer(mouseMove(rn.x + rn.w * 0.5f, rn.y + rn.h * 0.5f));
    app.frame(500f);
    assert(app.tooltips.visible);
    PointerEvent cancelEv;
    cancelEv.phase = PointerPhase.Cancel;
    cancelEv.x = -10;
    cancelEv.y = -10;
    app.pointer(cancelEv);
    assert(!app.tooltips.visible && app.tooltips.activeText.length == 0);
}
