/// Thin app host that owns dew.App + a root rebuild callback.
module dui.app;

import dew;
import dew.layout;
import dew.inspect;
import dui.anim;
import dui.layout.disclosure : componentAnims, revealAnimating;
import dui.overlays.manager;
import dui.overlays.tooltip;
import dui.layout.scroll;
import dui.state;
import dui.theme;
import dui.theme_paint;

alias RootBuilder = Widget delegate(ref UiBuilder ui) @safe;
alias OverlayBuilder = Widget delegate(ref UiBuilder ui, float w, float h) @safe;

/// Opinionated host: rebuild root when any bound `State` dirties.
struct DuiApp
{
    App dew;
    RootBuilder buildRoot;
    OverlayBuilder buildOverlay;
    bool needsRebuild = true;
    private bool skipNextLayout;
    private float _lastPaintedScaleX = -1f;
    private float _lastPaintedScaleY = -1f;
    /// When true, `frame` paints with `theme.current` instead of dew defaults.
    bool themedPaint = true;
    ThemeController theme;
    ThemePaintHints paintHints;
    AnimationRegistry anims;
    OverlayManager overlays;
    TooltipController tooltips;
    ScrollbarController scrollbars;
    NodeId hoveredNode;
    NodeId pressedNode;
    float lastPointerX = -1;
    float lastPointerY = -1;
    /// Toggle live box-model + overflow inspector overlay (e.g. via F12).
    bool inspectorEnabled;
    LayoutIssue[] lastAuditIssues;

    void init(RootBuilder builder, RenderBackend backend = null) @safe
    {
        buildRoot = builder;
        if (!theme.initialized)
            theme.reset(ThemeMode.light);
        anims.reducedMotion = systemPrefersReducedMotion();
        dew.windowBackground = theme.current.colors.windowBackground;
        if (backend !is null)
            dew.backend = backend;
        beginUi(dew.ui);
        rebuild();
    }

    /// Bind a `State` so assignments set `needsRebuild`.
    void bind(T)(ref State!T state) @safe
    {
        state.bindRebuild(() { requestRebuild(); });
    }

    /// Attach a `@nogc` frame arena to the underlying `dew.App` `UiBuilder`.
    void useFrameArena(Arena* arena) @safe @nogc nothrow
    {
        dew.useArena(arena);
    }

    void rebuild() @safe
    {
        scrollbars.retainAnchoredScrolls(dew.ui.store);
        scrollbars.cancelSmoothScroll();
        paintHints.clear();
        hoveredNode = NodeId.init;
        pressedNode = NodeId.init;
        dew.ui.beginFrame();
        beginUi(dew.ui);
        beginPaintHints(paintHints);
        scope (exit)
            endPaintHints();
        if (buildRoot !is null)
            dew.setRoot(buildRoot(dew.ui));
        dew.restoreFocus();
        tooltips.needsAnchorSync = true;
        needsRebuild = false;
        skipNextLayout = false;
    }

    private bool hasActiveCaretAnimation() const @safe nothrow
    {
        if (!dew.focused.valid || dew.focused.index >= dew.ui.store.length)
            return false;
        if (dew.ui.store.nodes[dew.focused.index].kind != NodeKind.TextField)
            return false;
        const h = paintHints.lookup(dew.focused);
        const eff = h.hasCaretStyle ? h.caretStyle : theme.current.caret;
        return eff.blink || eff.shimmer;
    }

    bool hasActiveAnimations() const @safe
    {
        return theme.animating || anims.hasActive()
            || scrollbars.hasActiveAnimations() || scrollbars.isAutoScrolling()
            || scrollbars.hasPendingScrollTo()
            || tooltips.hasActiveTimer()
            || paintHints.hasLiveAnimations
            || hasActiveCaretAnimation() || revealAnimating();
    }

    /// Snap all active theme/spring/motion animations immediately to their destinations.
    void snapAnimations() @safe
    {
        if (theme.animating)
            theme.reset(theme.mode);
        anims.snapAll();
    }

    bool tickAnimations() @safe
    {
        bool changed = false;
        if (theme.animating)
        {
            theme.tickWallClock();
            changed = true;
        }
        if (anims.tick())
            changed = true;
        if (componentAnims.tick())
        {
            // Reveal animations change layout heights, so rebuild the tree.
            requestRebuild();
            changed = true;
        }
        if (tooltips.tick())
            changed = true;
        if (scrollbars.hasActiveAnimations())
        {
            scrollbars.tickFade();
            changed = true;
        }
        if (scrollbars.tickSmoothScroll(dew.ui.store))
        {
            if (!needsRebuild)
                markLayoutValid();
            changed = true;
        }
        if (scrollbars.hasPendingScrollTo())
            changed = true;
        if (scrollbars.tickAutoScroll(dew.ui.store))
        {
            if (!needsRebuild)
                markLayoutValid();
            changed = true;
        }
        if (hasActiveCaretAnimation())
            changed = true;
        if (paintHints.hasLiveAnimations)
            changed = true;
        return changed;
    }

    /// Advance theme color animation then layout/paint. Pass `dtMs` each frame when animating.
    void frame(float dtMs = 0) @safe
    {
        if (dtMs > 0)
            theme.tick(dtMs);
        else if (theme.animating)
            theme.tickWallClock();
        anims.tick();
        tooltips.tick(dtMs);
        if (needsRebuild)
            rebuild();
        if (themedPaint)
            themedFrame();
        else
            dew.frame();
    }

    private void themedFrame() @safe
    {
        import std.math : fabs;
        if (dew.scaleSource !is null)
            dew.contentScale = dew.scaleSource.contentScale();
        const eff = dew.effectiveScale;
        if (_lastPaintedScaleX > 0 && (fabs(eff.x - _lastPaintedScaleX) > 1e-4f || fabs(eff.y - _lastPaintedScaleY) > 1e-4f))
            skipNextLayout = false;
        _lastPaintedScaleX = eff.x;
        _lastPaintedScaleY = eff.y;
        if (!skipNextLayout)
            layoutTree(dew.ui.store, dew.root, dew.width, dew.height);
        skipNextLayout = false;
        scrollbars.restoreAnchoredScrolls(dew.ui.store, dew.root);
        scrollbars.resolvePendingScrollTo(dew.ui.store, dew.root);
        if (tooltips.needsAnchorSync)
            tooltips.syncAfterLayout(dew.ui.store, dew.root, paintHints, lastPointerX, lastPointerY);
        dew.windowBackground = theme.current.colors.windowBackground;
        dew.list.clear();
        dew.list.renderPolicy = dew.renderPolicy;
        dew.list.clearColor = theme.current.colors.windowBackground;
        dew.list.hasClearColor = true;
        auto interaction = PaintInteractionState(dew.focused, hoveredNode, pressedNode, dew.focusVisible);
        paintThemedTree(dew.ui.store, dew.root, dew.list, theme.current, paintHints, interaction);
        scrollbars.paint(dew.ui.store, dew.list, theme.current.colors, lastPointerX, lastPointerY);
        if (overlays.isOpen() && buildOverlay !is null)
            overlays.renderOverlay(buildOverlay, dew.width, dew.height, dew.list, theme.current, interaction);
        tooltips.paint(dew.list, theme.current, dew.width, dew.height);
        if (inspectorEnabled)
        {
            lastAuditIssues = auditLayout(dew.ui.store, dew.root, dew.list);
            paintInspectorOverlay(dew.ui.store, dew.root, dew.list, hoveredNode, lastAuditIssues);
        }
        dew.list.applyContentScale(dew.effectiveScale);
        if (dew.backend !is null)
            dew.backend.present(dew.list, cast(uint) dew.physicalWidth, cast(uint) dew.physicalHeight);
    }

    /// Dispatch pointer; handlers may dirty state — next `frame` rebuilds.
    bool pointer(PointerEvent ev) @safe
    {
        lastPointerX = ev.x;
        lastPointerY = ev.y;
        if (overlays.isOpen() && overlays.handlePointer(dew.pointers, ev))
        {
            tooltips.dismiss();
            return true;
        }
        if (scrollbars.handlePointer(dew.ui.store, ev))
        {
            tooltips.dismiss();
            if (!needsRebuild)
                markLayoutValid();
            return true;
        }
        auto hitId = hitTestInteractive(dew.ui.store, dew.root, ev.x, ev.y);
        if (ev.phase == PointerPhase.Move)
        {
            hoveredNode = hitId;
            tooltips.onPointerMove(dew.ui.store, dew.root, paintHints, ev.x, ev.y);
        }
        else if (ev.phase == PointerPhase.Down)
        {
            tooltips.dismiss();
            hoveredNode = hitId;
            if (ev.kind != PointerKind.Mouse || ev.button == PointerButton.Left
                || ev.button == PointerButton.Contact)
                pressedNode = hitId;
        }
        else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
        {
            if (ev.phase == PointerPhase.Cancel)
                tooltips.dismiss();
            pressedNode = NodeId.init;
            hoveredNode = ev.phase == PointerPhase.Up ? hitId : NodeId.init;
        }
        return dew.pointer(ev);
    }

    bool key(KeyEvent ev) @safe
    {
        tooltips.dismiss();
        if (scrollbars.isAutoScrolling() && ev.phase == KeyPhase.Down && ev.key == "Escape")
        {
            scrollbars.cancelAutoScroll();
            return true;
        }
        if (overlays.isOpen() && overlays.handleKey(dew.pointers, ev))
            return true;
        return dew.key(ev);
    }

    bool textInput(TextInputEvent ev) @safe
    {
        if (overlays.isOpen() && overlays.handleTextInput(dew.pointers, ev))
            return true;
        return dew.textInput(ev);
    }

    bool wheel(WheelEvent ev) @safe
    {
        tooltips.dismiss();
        lastPointerX = ev.x;
        lastPointerY = ev.y;
        if (scrollbars.isAutoScrolling())
            scrollbars.cancelAutoScroll();
        if (overlays.isOpen() && overlays.handleWheel(ev))
            return true;
        if (dew.wheel(ev))
            return true;
        if (!ev.ctrl)
        {
            const float deltaY = -ev.dy * scrollbars.wheelStepPx;
            const bool scrolled = scrollbars.smoothWheelEnabled
                ? scrollbars.smoothWheelScroll(dew.ui.store, ev.x, ev.y, deltaY, scrollbars.smoothWheelDurationMs)
                : wheelScroll(dew.ui.store, ev.x, ev.y, deltaY);
            if (scrolled)
            {
                scrollbars.notifyScrollActivity(ev.x, ev.y);
                if (!needsRebuild)
                    markLayoutValid();
                return true;
            }
        }
        return false;
    }

    /// Dispatch a right-click / keyboard context menu request at root logical coordinates `(x, y)`.
    bool contextMenu(float x, float y) @safe
    {
        tooltips.dismiss();
        lastPointerX = x;
        lastPointerY = y;
        if (overlays.isOpen())
        {
            const inOv = overlays.bounds.valid
                && x >= overlays.bounds.x && x <= overlays.bounds.x + overlays.bounds.w
                && y >= overlays.bounds.y && y <= overlays.bounds.y + overlays.bounds.h;
            if (inOv)
                return true;
            overlays.close();
        }
        return dew.pointers.dispatchContextMenu(dew.ui.store, dew.root, x, y);
    }

    CursorShape hoveredCursor(float x, float y) @safe
    {
        const sbCur = scrollbars.cursorAt(x, y);
        if (sbCur != CursorShape.Default)
            return sbCur;
        return dew.pointers.hoveredCursor(dew.ui.store, dew.root, x, y);
    }

    /// Dispatch then rebuild+paint if dirty (handy for tests / single-shot hosts).
    bool pointerAndFrame(PointerEvent ev) @safe
    {
        const hit = pointer(ev);
        frame();
        return hit;
    }

    /// Synthetic tap: Down + Up at the same point (buttons click on Up).
    bool tap(float x, float y, uint id = 1) @safe
    {
        const a = pointerAndFrame(touchDown(x, y, id));
        const b = pointerAndFrame(touchUp(x, y, id));
        return a || b;
    }

    void resize(float w, float h) @safe
    {
        dew.resize(w, h);
        needsRebuild = true;
        skipNextLayout = false;
    }

    void requestRebuild() @safe @nogc nothrow
    {
        needsRebuild = true;
        skipNextLayout = false;
    }

    /// Skip the redundant `layoutTree` pass on the next `frame()` when host already laid out.
    void markLayoutValid() @safe @nogc nothrow
    {
        skipNextLayout = true;
    }
}

private NodeId hitTestInteractive(ref NodeStore store, NodeId id, float px, float py) @safe @nogc nothrow
{
    if (!id.valid)
        return NodeId.init;
    ref Node n = store[id];
    float lx = px, ly = py;
    n.transform.inversePoint(lx, ly, n.x, n.y, n.w, n.h);
    const inside = lx >= n.x && ly >= n.y && lx <= n.x + n.w && ly <= n.y + n.h;
    if (!inside && n.clipContent)
        return NodeId.init;

    NodeId found;
    for (auto ch = n.firstChild; ch.valid; ch = store[ch].nextSibling)
    {
        auto sub = hitTestInteractive(store, ch, lx, ly);
        if (sub.valid)
            found = sub;
    }
    if (found.valid)
        return found;

    if (inside && (n.kind == NodeKind.Button || n.kind == NodeKind.TextField
            || n.kind == NodeKind.CheckBox || n.onClick !is null || n.onPointer !is null))
        return id;
    return NodeId.init;
}

unittest
{
    import std.format : format;

    State!int clicks = State!int(0);
    DuiApp app;
    app.bind(clicks);

    app.init((ref UiBuilder ui) {
        auto label = format("n=%s", clicks.value);
        return VStack(
            Text(label).fontSize(14),
            Button("Go").touchFriendly().onClick(() { clicks = clicks.value + 1; })
        ).spacing(8).padding(12);
    }, new SoftwareBackend(320, 240));

    app.dew.resize(320, 240);
    app.frame();

    float bx, by, bw, bh;
    bool found;
    foreach (ref n; app.dew.ui.store.nodes)
        if (n.kind == NodeKind.Button)
        {
            bx = n.x;
            by = n.y;
            bw = n.w;
            bh = n.h;
            found = true;
            break;
        }
    assert(found);
    assert(bw > 0 && bh > 0);

    assert(app.tap(bx + bw * 0.5f, by + bh * 0.5f));
    assert(clicks.value == 1);
    assert(!app.needsRebuild);

    // Second tap
    found = false;
    foreach (ref n; app.dew.ui.store.nodes)
        if (n.kind == NodeKind.Button)
        {
            bx = n.x;
            by = n.y;
            bw = n.w;
            bh = n.h;
            found = true;
            break;
        }
    assert(found);
    assert(app.tap(bx + bw * 0.5f, by + bh * 0.5f));
    assert(clicks.value == 2);
}

unittest
{
    DuiApp app;
    app.init((ref UiBuilder ui) {
        return Button("Hi").touchFriendly();
    }, new SoftwareBackend(200, 80));

    app.dew.resize(200, 80);
    app.frame();
    bool sawPrimary;
    foreach (ref cmd; app.dew.list.cmds)
    {
        if (cmd.op == DrawOp.FillRoundedRect && cmd.color.r == app.theme.current.colors.accent.r)
            sawPrimary = true;
    }
    assert(sawPrimary);
}

unittest
{
    DuiApp app;
    app.init((ref UiBuilder ui) {
        return TextField("abc").width(120).height(28);
    }, new SoftwareBackend(200, 80));
    app.dew.resize(200, 80);
    app.frame();
    assert(!app.hasActiveAnimations());
    app.dew.focus(app.dew.root);
    assert(app.hasActiveAnimations());
}

unittest
{
    DuiApp app;
    auto tintedDark = applyChromaAccent(Theme.dark().tokens,
        ChromaAccent(true, ColorRgba.rgb(224, 36, 154), ChromaTarget.chromeOutline, 0.85f));
    app.theme.setTokens(tintedDark, ThemeMode.dark, 0f);
    app.init((ref UiBuilder ui) {
        return Text("Tinted").fontSize(13);
    }, new SoftwareBackend(160, 60));

    assert(app.theme.mode == ThemeMode.dark);
    assert(app.theme.current.chroma.enabled);
    assert(app.theme.current.chroma.chroma == ColorRgba.rgb(224, 36, 154));
    assert(app.dew.windowBackground == tintedDark.colors.windowBackground);
}
