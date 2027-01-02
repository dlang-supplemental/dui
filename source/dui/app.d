/// Thin app host that owns dew.App + a root rebuild callback.
module dui.app;

import dew;
import dew.layout;
import dew.inspect;
import dew.screenshot : encodeRgbaToPng, ScreenshotBackend;
import dui.anim;
import dui.ink;
import dui.layout.disclosure : componentAnims, revealAnimating;
import dui.overlays.manager;
import dui.overlays.tooltip;
import dui.overlays.spotlight;
import dui.layout.scroll;
import dui.layout.split : isSplitResizing;
import dui.load_flight_recorder;
import dui.load_metrics;
import dui.state;
import dui.text_edit : TextEditState;
import dui.theme;
import dui.theme_paint;
import dui.window.parent_theme;
import dui.window.attention_child : attentionParentDimOverlay;
import dui.window.spotlight_overlay : desktopSpotlightOverlayActive, endDesktopSpotlightOverlay,
    syncDesktopSpotlightOverlay;
import dew.isolate.renderer : publishRendererFrame;
import dew.isolate.launch : isolateRendererActive;

alias RootBuilder = Widget delegate(ref UiBuilder ui) @safe;
alias OverlayBuilder = Widget delegate(ref UiBuilder ui, float w, float h) @safe;

/// Faint oval radial tint glow drawn along the top edge of the window (stretches horizontally
/// with window width, vertical center above `y = 0`, fixed vertical blend height independent of window height).
struct TopTintGlowConfig
{
    bool enabled = false;
    /// Fixed vertical blend distance in logical px (does NOT grow on window height resize).
    float blendHeightPx = 175f;
    /// How far above the window top edge (`y = 0`) the oval center sits, as a fraction of `blendHeightPx`.
    float vCenterOffsetRatio = 0.40f;
    /// Peak subtle opacity at `(width/2, 0)` for dark and light modes.
    float darkAlpha = 0.17f;
    float lightAlpha = 0.18f;
    bool hasCustomColor;
    ColorRgba color;

    private ubyte[] _cachedPixels;
    private uint _cachedKey;
    private bool _cacheValid;
    private float _cachedRatio = -1f;

    const(ubyte)[] pixelsFor(const ref ThemeTokens tokens, ThemeMode mode) @trusted nothrow
    {
        import std.algorithm : clamp;
        import std.math : sqrt;

        ColorRgba base = hasCustomColor
            ? color
            : (tokens.chroma.enabled ? tokens.chroma.chroma : tokens.colors.accent);
        const float peakA = clamp(mode == ThemeMode.dark ? darkAlpha : lightAlpha, 0f, 0.5f);
        const ubyte aByte = cast(ubyte)(peakA * 255f + 0.5f);
        const uint key = (cast(uint) base.r << 24) | (cast(uint) base.g << 16)
            | (cast(uint) base.b << 8) | aByte;
        const float ratio = max(0f, vCenterOffsetRatio);
        if (_cacheValid && _cachedKey == key && _cachedRatio == ratio && _cachedPixels.length == 128 * 64 * 4)
            return _cachedPixels;

        enum int gw = 128;
        enum int gh = 64;
        if (_cachedPixels.length != gw * gh * 4)
            _cachedPixels.length = gw * gh * 4;
        const float denom = 1.0f + ratio;
        size_t p = 0;
        foreach (int y; 0 .. gh)
        {
            const float v = (cast(float) y + 0.5f) / cast(float) gh;
            const float dy = (v + ratio) / denom;
            foreach (int x; 0 .. gw)
            {
                const float u = (cast(float) x + 0.5f) / cast(float) gw;
                const float dx = (u - 0.5f) * 2.0f;
                const float dist = sqrt(dx * dx + dy * dy);
                float t = 1.0f - dist;
                if (t < 0f) t = 0f;
                else if (t > 1f) t = 1f;
                const float smooth = t * t * (3.0f - 2.0f * t);
                const ubyte pxA = cast(ubyte)(smooth * aByte + 0.5f);
                _cachedPixels[p++] = base.r;
                _cachedPixels[p++] = base.g;
                _cachedPixels[p++] = base.b;
                _cachedPixels[p++] = pxA;
            }
        }
        _cachedKey = key;
        _cachedRatio = ratio;
        _cacheValid = true;
        return _cachedPixels;
    }

    private static float max(float a, float b) @safe @nogc pure nothrow
    {
        return a > b ? a : b;
    }
}

/// Opinionated host: rebuild root when any bound `State` dirties.
struct DuiApp
{
    App dew;
    RootBuilder buildRoot;
    OverlayBuilder buildOverlay;
    OverlayBuilder buildHoverFlyout;
    bool needsRebuild = true;
    /// When false (default), `resize` only updates the viewport. Set true when
    /// `buildRoot` branches on window width or height.
    bool rebuildOnResize = false;
    private bool skipNextLayout;
    private float _lastPaintedScaleX = -1f;
    private float _lastPaintedScaleY = -1f;
    private float _lastLaidOutW = -1f;
    private float _lastLaidOutH = -1f;
    /// When true, `frame` paints with `theme.current` instead of dew defaults.
    bool themedPaint = true;
    ThemeController theme;
    ThemePaintHints paintHints;
    AnimationRegistry anims;
    OverlayManager overlays;
    HoverFlyoutController hoverFlyouts;
    TooltipController tooltips;
    SpotlightTourController spotlight;
    /// Native host window, used by the desktop spotlight overlay.
    void* hostHwnd;
    ScrollbarController scrollbars;
    TopTintGlowConfig topTintGlow;
    InkController ink;
    NodeId hoveredNode;
    NodeId pressedNode;
    float lastPointerX = -1;
    float lastPointerY = -1;
    /// When true, this app copies live tokens from the parent theme mapping.
    bool followsParentTheme;
    string parentThemeMapping;
    ulong lastParentThemeRevision;
    /// Optional hook after a helper copies parent tokens (for example, re-applying a backdrop).
    void delegate() @safe onParentThemeApplied;
    /// Toggle live box-model + overflow inspector overlay (e.g. via F12).
    bool inspectorEnabled;
    LayoutIssue[] lastAuditIssues;
    /// Runtime load-time registry backing delayed loaders, telemetry, and auto-inserted warnings.
    LoadRegistry loadRegistry;
    /// Optional explicit data-zone bounds (`hasDataZoneRect == true`) so automatic loading
    /// overlays center inside the non-static data zone rather than the whole window.
    bool hasDataZoneRect;
    float dataZoneX, dataZoneY, dataZoneW, dataZoneH;
    /// Callback invoked when a user clicks the report URL in an auto-inserted loading overlay.
    void delegate(string url) @safe onOpenLoadReportUrl;
    /// Optional per-process mmap flight recorder; when attached, `themedFrame()` pulses its UI heartbeat.
    LiveFlightRecorder* liveRecorder;
    /// Optional callback invoked with an encoded PNG of the app's own framebuffer strictly
    /// *after* the loading overlay disappears (quarantined locally pending user approval).
    void delegate(string zoneId, ubyte[] pngBytes, uint w, uint h) @safe onPostLoadScreenshot;
    private string _pendingShotZone;
    private uint _pendingShotFrames;
    private float _autoReportX, _autoReportY, _autoReportW, _autoReportH;
    private bool _lastCaretVisible = true;
    private NodeId _lastCaretNode;

    /// Arm a one-shot post-load screenshot capture that waits until all automatic loading
    /// overlays clear and `delayCleanFrames` clean frames have rendered.
    void armPostLoadScreenshot(string zoneId, uint delayCleanFrames = 1) @safe @nogc nothrow
    {
        _pendingShotZone = zoneId;
        _pendingShotFrames = delayCleanFrames > 0 ? delayCleanFrames : 1;
    }
    private string _autoReportUrl;

    /// Set the non-static data-zone rectangle used to center automatic contextual loading overlays.
    void setDataZoneRect(float x, float y, float w, float h) @safe @nogc nothrow
    {
        hasDataZoneRect = (w > 1f && h > 1f);
        dataZoneX = x;
        dataZoneY = y;
        dataZoneW = w;
        dataZoneH = h;
    }

    void clearDataZoneRect() @safe @nogc nothrow
    {
        hasDataZoneRect = false;
    }

    /// Helper windows call this before `init` so they follow the parent mapping.
    void followParentTheme(string mappingName = null) @safe
    {
        followsParentTheme = true;
        parentThemeMapping = mappingName;
        setActiveThemePublishEnabled(false);
        attachParentTheme(mappingName);
    }

    void init(RootBuilder builder, RenderBackend backend = null) @safe
    {
        buildRoot = builder;
        if (followsParentTheme)
        {
            setActiveThemePublishEnabled(false);
            attachParentTheme(parentThemeMapping);
            syncParentTheme(true);
        }
        else
        {
            setActiveThemePublishEnabled(true);
            if (!theme.initialized)
                theme.reset(ThemeMode.light);
            const activeTok = theme.targetTokens();
            registerActiveTheme(activeTok, theme.mode);
            publishOwnedParentTheme();
        }
        if (!theme.initialized)
            theme.reset(ThemeMode.light);
        anims.reducedMotion = systemPrefersReducedMotion();
        dew.windowBackground = theme.current.colors.windowBackground;
        if (backend !is null)
            dew.backend = backend;
        beginUi(dew.ui);
        rebuild();
    }

    private ThemeTokens _lastPublishedTokens;
    private ThemeMode _lastPublishedMode;
    private bool _publishedParentTheme;

    private void publishOwnedParentTheme() @safe
    {
        if (followsParentTheme)
            return;
        const tok = theme.current;
        if (_publishedParentTheme && !theme.animating
            && _lastPublishedMode == theme.mode && _lastPublishedTokens == tok)
            return;
        publishParentTheme(tok, theme.mode);
        const publishedTarget = theme.targetTokens();
        registerActiveTheme(publishedTarget, theme.mode);
        _lastPublishedTokens = tok;
        _lastPublishedMode = theme.mode;
        _publishedParentTheme = true;
    }

    /// Copy live parent tokens into this helper app. Returns true when the theme changed.
    bool syncParentTheme(bool force = false) @safe
    {
        if (!followsParentTheme)
            return false;
        ThemeTokens tok;
        ThemeMode mode;
        ulong rev;
        if (!readParentTheme(tok, mode, rev))
        {
            if (!theme.initialized)
            {
                ThemeTokens snap;
                ThemeMode snapMode;
                if (tryGetActiveTheme(snap, snapMode))
                    theme.setTokens(snap, snapMode, 0f);
            }
            return false;
        }
        if (!force && rev == lastParentThemeRevision && theme.initialized)
            return false;
        lastParentThemeRevision = rev;
        theme.setTokens(tok, mode, 0f);
        dew.windowBackground = theme.current.colors.windowBackground;
        if (onParentThemeApplied !is null)
            onParentThemeApplied();
        requestRebuild();
        return true;
    }

    private void restorePointerHover() @safe
    {
        if (lastPointerX < 0f || lastPointerY < 0f)
            return;
        if (overlays.isOpen() && overlays.contains(lastPointerX, lastPointerY))
        {
            hoveredNode = overlays.overlayHovered;
            return;
        }
        if (hoverFlyouts.isVisible() && hoverFlyouts.bounds.valid
            && lastPointerX >= hoverFlyouts.bounds.x
            && lastPointerX <= hoverFlyouts.bounds.x + hoverFlyouts.bounds.w
            && lastPointerY >= hoverFlyouts.bounds.y
            && lastPointerY <= hoverFlyouts.bounds.y + hoverFlyouts.bounds.h)
        {
            hoveredNode = hoverFlyouts.flyoutHovered;
            return;
        }
        hoveredNode = hitTestInteractive(dew.ui.store, dew.root, lastPointerX, lastPointerY);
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

    private bool caretNeedsShimmer() const @safe nothrow
    {
        if (!dew.focused.valid || dew.focused.index >= dew.ui.store.length)
            return false;
        if (dew.ui.store.nodes[dew.focused.index].kind != NodeKind.TextField)
            return false;
        const h = paintHints.lookup(dew.focused);
        const eff = h.hasCaretStyle ? h.caretStyle : theme.current.caret;
        return eff.shimmer;
    }

    private bool currentCaretVisible() const @trusted nothrow
    {
        if (!dew.focused.valid || dew.focused.index >= dew.ui.store.length)
            return true;
        if (dew.ui.store.nodes[dew.focused.index].kind != NodeKind.TextField)
            return true;
        const h = paintHints.lookup(dew.focused);
        if (h.editStatePtr == 0)
            return true;
        const eff = h.hasCaretStyle ? h.caretStyle : theme.current.caret;
        auto es = cast(const TextEditState) cast(const void*) h.editStatePtr;
        return es !is null ? es.caretVisible(eff.blink, eff.blinkHoldMs, eff.blinkPeriodMs) : true;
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

    /// True only when a high-frequency (60+ Hz VBlank) animation needs pacing.
    /// Plain blink-only text carets use a low-frequency timer and flip-check instead.
    bool needsVBlankPacer() const @safe
    {
        return theme.animating || anims.hasActive()
            || ink.hasActive()
            || scrollbars.hasActiveAnimations() || scrollbars.isAutoScrolling()
            || scrollbars.hasPendingScrollTo()
            || paintHints.hasLiveAnimations
            || caretNeedsShimmer() || revealAnimating();
    }

    bool hasActiveAnimations() const @safe
    {
        return theme.animating || anims.hasActive()
            || ink.hasActive()
            || scrollbars.hasActiveAnimations() || scrollbars.isAutoScrolling()
            || scrollbars.hasPendingScrollTo()
            || tooltips.hasActiveTimer()
            || hoverFlyouts.hasActiveTimer()
            || paintHints.hasLiveAnimations
            || hasActiveCaretAnimation() || revealAnimating();
    }

    /// True while dragging any split-pane divider or resizable overlay.
    bool isResizing() const @safe @nogc nothrow
    {
        return overlays.isResizing() || isSplitResizing();
    }

    /// Snap all active theme/spring/motion animations immediately to their destinations.
    void snapAnimations() @safe
    {
        if (theme.animating)
            theme.reset(theme.mode);
        anims.snapAll();
        ink.snapAll();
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
        {
            requestRebuild();
            changed = true;
        }
        ink.reducedMotion = anims.reducedMotion;
        if (ink.tick())
            changed = true;
        if (componentAnims.tick())
        {
            // Reveal animations change layout heights, so rebuild the tree.
            requestRebuild();
            changed = true;
        }
        if (tooltips.tick())
            changed = true;
        if (hoverFlyouts.tick())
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
        if (caretNeedsShimmer())
        {
            if (!needsRebuild)
                markLayoutValid();
            changed = true;
        }
        else if (hasActiveCaretAnimation())
        {
            const vis = currentCaretVisible();
            if (vis != _lastCaretVisible || dew.focused != _lastCaretNode)
            {
                _lastCaretVisible = vis;
                _lastCaretNode = dew.focused;
                if (!needsRebuild)
                    markLayoutValid();
                changed = true;
            }
        }
        else
        {
            _lastCaretNode = NodeId.init;
        }
        if (paintHints.hasLiveAnimations)
        {
            if (!needsRebuild)
                markLayoutValid();
            changed = true;
        }
        return changed;
    }

    /// Advance theme color animation then layout/paint. Pass `dtMs` each frame when animating.
    void frame(float dtMs = 0) @safe
    {
        if (followsParentTheme)
            syncParentTheme();
        if (dtMs > 0)
            theme.tick(dtMs);
        else if (theme.animating)
            theme.tickWallClock();
        if (!followsParentTheme)
            publishOwnedParentTheme();
        if (anims.tick())
        {
            // Page fades, sliding indicators, and other build-time animation reads
            // bake the current value into the widget tree. Rebuild so the next paint
            // sees the advanced progress instead of freezing on the first frame.
            requestRebuild();
        }
        if (ink.hasActive())
            ink.tick(dtMs > 0 ? dtMs : -1f);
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
        if (liveRecorder !is null && liveRecorder.isOpen)
            liveRecorder.pulseUiHeartbeat();
        if (dew.scaleSource !is null)
            dew.contentScale = dew.scaleSource.contentScale();
        const eff = dew.effectiveScale;
        if (_lastPaintedScaleX > 0 && (fabs(eff.x - _lastPaintedScaleX) > 1e-4f || fabs(eff.y - _lastPaintedScaleY) > 1e-4f))
            skipNextLayout = false;
        if (_lastLaidOutW != dew.width || _lastLaidOutH != dew.height)
            skipNextLayout = false;
        _lastPaintedScaleX = eff.x;
        _lastPaintedScaleY = eff.y;
        if (!skipNextLayout)
        {
            layoutTree(dew.ui.store, dew.root, dew.width, dew.height);
            _lastLaidOutW = dew.width;
            _lastLaidOutH = dew.height;
        }
        skipNextLayout = false;
        restorePointerHover();
        scrollbars.restoreAnchoredScrolls(dew.ui.store, dew.root);
        clampScrollViews(dew.ui.store);
        scrollbars.resolvePendingScrollTo(dew.ui.store, dew.root);
        if (tooltips.needsAnchorSync)
            tooltips.syncAfterLayout(dew.ui.store, dew.root, paintHints, lastPointerX, lastPointerY);
        if (spotlight.isActive())
        {
            const step = spotlight.current();
            if (step.anchorId.length && step.anchorId != spotlight.revealedAnchor)
            {
                spotlight.revealedAnchor = step.anchorId;
                scrollbars.scrollToAnchor(step.anchorId, 180f, 12f);
            }
            if (scrollbars.hasPendingScrollTo())
                scrollbars.resolvePendingScrollTo(dew.ui.store, dew.root);
            spotlight.syncAfterLayout(dew.ui.store, dew.root);
            spotlight.layoutCallout(dew.width, dew.height);
        }
        dew.windowBackground = theme.current.colors.windowBackground;
        dew.list.clear();
        dew.list.renderPolicy = dew.renderPolicy;
        dew.list.clearColor = theme.current.colors.windowBackground;
        dew.list.hasClearColor = true;
        if (hasActiveCaretAnimation())
        {
            _lastCaretNode = dew.focused;
            _lastCaretVisible = currentCaretVisible();
        }
        else
        {
            _lastCaretNode = NodeId.init;
        }
        auto interaction = PaintInteractionState(dew.focused, hoveredNode, pressedNode, dew.focusVisible, &ink);
        paintThemedTree(dew.ui.store, dew.root, dew.list, theme.current, paintHints, interaction);
        if (topTintGlow.enabled && dew.width > 1f && topTintGlow.blendHeightPx > 1f)
        {
            static if (__traits(compiles, dew.list.fillRadialRect(0f, 0f, 1f, 1f, 0f, 0f, 1f, ColorRgba.init, ColorRgba.init, 1f)))
            {
                import std.algorithm : clamp;
                ColorRgba base = topTintGlow.hasCustomColor
                    ? topTintGlow.color
                    : (theme.current.chroma.enabled ? theme.current.chroma.chroma : theme.current.colors.accent);
                const float peakA = clamp(theme.mode == ThemeMode.dark ? topTintGlow.darkAlpha : topTintGlow.lightAlpha, 0f, 0.5f);
                const ubyte aByte = cast(ubyte)(peakA * 255f + 0.5f);
                const float ratio = topTintGlow.vCenterOffsetRatio > 0f ? topTintGlow.vCenterOffsetRatio : 0f;
                const float gradR = dew.width * 0.5f;
                const float cy = -topTintGlow.blendHeightPx * ratio;
                const float ry = topTintGlow.blendHeightPx * (1.0f + ratio);
                const float scaleY = gradR > 1e-3f ? (ry / gradR) : 1.0f;
                dew.list.fillRadialRect(0f, 0f, dew.width, topTintGlow.blendHeightPx,
                    dew.width * 0.5f, cy, gradR,
                    ColorRgba(base.r, base.g, base.b, aByte),
                    ColorRgba(base.r, base.g, base.b, 0),
                    scaleY);
            }
            else
            {
                const glowPx = topTintGlow.pixelsFor(theme.current, theme.mode);
                dew.list.imageBlit(0f, 0f, dew.width, topTintGlow.blendHeightPx,
                    128, 64, glowPx, 1.0f, ImageFit.stretch);
            }
        }
        scrollbars.paint(dew.ui.store, dew.list, theme.current.colors, lastPointerX, lastPointerY);
        if (hoverFlyouts.isVisible() && buildHoverFlyout !is null)
            hoverFlyouts.render(buildHoverFlyout, dew.width, dew.height, dew.list, theme.current, interaction, dew.renderPolicy);
        if (overlays.isOpen() && buildOverlay !is null)
            overlays.renderOverlay(buildOverlay, dew.width, dew.height, dew.list, theme.current, interaction);
        paintAutoLoadOverlay();
        paintAttentionParentOverlays();
        paintSpotlight();
        tooltips.paint(dew.list, theme.current, dew.width, dew.height);
        if (inspectorEnabled)
        {
            lastAuditIssues = auditLayout(dew.ui.store, dew.root, dew.list);
            paintInspectorOverlay(dew.ui.store, dew.root, dew.list, hoveredNode, lastAuditIssues);
        }
        dew.list.applyContentScale(dew.effectiveScale);
        if (dew.backend !is null)
            dew.backend.present(dew.list, cast(uint) dew.physicalWidth, cast(uint) dew.physicalHeight);
        publishIsolateFrameIfRenderer();

        if (_pendingShotFrames > 0 && onPostLoadScreenshot !is null
            && !loadRegistry.hasActiveAutoOverlay())
        {
            _pendingShotFrames--;
            if (_pendingShotFrames == 0)
            {
                const shotZone = _pendingShotZone;
                _pendingShotZone = null;
                if (auto sb = cast(ScreenshotBackend) dew.backend)
                {
                    ubyte[] rgba;
                    uint sw, sh;
                    if (sb.captureRgba(rgba, sw, sh) && rgba.length)
                    {
                        auto png = encodeRgbaToPng(rgba, sw, sh);
                        if (png.length)
                            onPostLoadScreenshot(shotZone, png, sw, sh);
                    }
                }
            }
        }
    }

    private void publishIsolateFrameIfRenderer() @safe
    {
        if (!isolateRendererActive() || dew.backend is null)
            return;
        if (auto sb = cast(ScreenshotBackend) dew.backend)
        {
            ubyte[] rgba;
            uint w, h;
            if (sb.captureRgba(rgba, w, h) && rgba.length)
                publishRendererFrame(rgba, w, h);
        }
    }

    private void paintSpotlight() @safe
    {
        if (!spotlight.isActive())
        {
            if (desktopSpotlightOverlayActive())
                endDesktopSpotlightOverlay();
            return;
        }
        const bool desktop = spotlight.scope_ == SpotlightScope.desktop && hostHwnd !is null;
        if (desktop)
        {
            auto dim = theme.current.colors.backdrop;
            if (dim.a < 140)
                dim.a = 150;
            syncDesktopSpotlightOverlay(hostHwnd, true, spotlight.targetValid,
                spotlight.targetX, spotlight.targetY, spotlight.targetW, spotlight.targetH,
                dim, theme.current.colors.warning);
        }
        else if (desktopSpotlightOverlayActive())
            endDesktopSpotlightOverlay();
        spotlight.paint(dew.list, theme.current, dew.width, dew.height, !desktop);
    }

    private void paintAttentionParentOverlays() @safe
    {
        // Helper windows follow the parent theme and must stay undimmed.
        if (followsParentTheme || dew.width < 8f || dew.height < 8f)
            return;
        if (!attentionParentDimOverlay())
            return;
        dew.list.fillRect(0f, 0f, dew.width, dew.height, theme.current.colors.backdrop);
    }

    private void paintAutoLoadOverlay() @safe
    {
        _autoReportUrl = null;
        _autoReportW = 0f;
        _autoReportH = 0f;
        auto traces = loadRegistry.activeVisibleTraces(true);
        if (!traces.length)
            return;

        // Pick the first unaddressed active slow trace to surface centered over the data zone.
        const snap = traces[0];
        const steps = selectVisibleLoadSteps(snap.steps, loadRegistry.policy.maxVisibleSteps);
        const zx = hasDataZoneRect ? dataZoneX : 0f;
        const zy = hasDataZoneRect ? dataZoneY : 0f;
        const zw = hasDataZoneRect ? dataZoneW : dew.width;
        const zh = hasDataZoneRect ? dataZoneH : dew.height;
        if (zw < 160f || zh < 100f)
            return;

        const float cardW = zw - 32f < 480f ? (zw - 32f) : 480f;
        const size_t lineCount = steps.length ? steps.length : 1;
        const bool showWarn = snap.decision.showAutoWarning;
        const float warnH = showWarn ? (snap.decision.reportUrl.length ? 86f : 68f) : 0f;
        const float cardH = 62f + cast(float) lineCount * 22f + (showWarn ? warnH + 12f : 0f);
        const float cx = zx + (zw - cardW) * 0.5f;
        const float cy = zy + (zh - cardH) * 0.5f;
        const c = theme.current.colors;
        const m = theme.current.metrics;

        // Subtle scrim keeps static chrome recognizable while signaling the zone is loading.
        dew.list.fillRect(zx, zy, zw, zh, ColorRgba(c.windowBackground.r, c.windowBackground.g, c.windowBackground.b, 165));
        dew.list.fillRoundedRect(cx + 2f, cy + 4f, cardW, cardH, 10f, ColorRgba(0, 0, 0, 38));
        dew.list.fillRoundedRect(cx, cy, cardW, cardH, 10f, c.cardBackground);
        dew.list.strokeRoundedRect(cx, cy, cardW, cardH, 10f, c.cardBorder, 1f);

        // Title + elapsed time
        const title = snap.title.length ? snap.title : "Loading data…";
        dew.list.textRun(cx + 16f, cy + 14f, m.fontTitle3, true, title, c.label, m.fontFamily);
        const elapsedTxt = formatLoadElapsed(snap.elapsedMs);
        dew.list.textRun(cx + cardW - 64f, cy + 17f, m.fontCaption, true, elapsedTxt,
            showWarn ? c.destructive : c.secondaryLabel, m.fontFamily);

        // Muted step well
        const float wellY = cy + 44f;
        const float wellH = 10f + cast(float) lineCount * 22f;
        dew.list.fillRoundedRect(cx + 14f, wellY, cardW - 28f, wellH, 6f, c.mutedBackground);

        if (steps.length)
        {
            foreach (i, ref st; steps)
            {
                const float sy = wellY + 7f + cast(float) i * 22f;
                string glyph = "·";
                ColorRgba col = c.tertiaryLabel;
                bool isBold = false;
                if (st.state == LoadStepState.done) { glyph = "✓"; col = c.success; }
                else if (st.state == LoadStepState.active) { glyph = "›"; col = c.accent; isBold = true; }
                else if (st.state == LoadStepState.failed) { glyph = "✕"; col = c.destructive; isBold = true; }
                dew.list.textRun(cx + 24f, sy, m.fontBody, true, glyph, col, m.fontFamily);
                dew.list.textRun(cx + 42f, sy, m.fontCallout, isBold, st.label,
                    isBold ? c.label : c.secondaryLabel, m.fontFamily);
                if (st.elapsedMs > 0)
                    dew.list.textRun(cx + cardW - 68f, sy + 2f, m.fontCaption, false,
                        formatLoadElapsed(st.elapsedMs), c.tertiaryLabel, m.fontFamily);
            }
        }
        else
        {
            dew.list.textRun(cx + 24f, wellY + 7f, m.fontBody, true, "›", c.accent, m.fontFamily);
            dew.list.textRun(cx + 42f, wellY + 7f, m.fontCallout, true, "Gathering data…", c.label, m.fontFamily);
        }

        if (showWarn)
        {
            const float wy = wellY + wellH + 10f;
            dew.list.fillRoundedRect(cx + 14f, wy, cardW - 28f, warnH, 8f, c.alertWarningBg);
            dew.list.strokeRoundedRect(cx + 14f, wy, cardW - 28f, warnH, 8f, c.warning, 1f);
            dew.list.textRun(cx + 24f, wy + 8f, m.fontHeadline, true,
                snap.decision.warningHeading.length ? snap.decision.warningHeading : "Performance notice — automatic loading screen",
                c.label, m.fontFamily);
            dew.list.textRun(cx + 24f, wy + 28f, m.fontCaption, false,
                "Repeated slow loads detected; DUI inserted this screen so it does not look frozen.",
                c.secondaryLabel, m.fontFamily);
            if (snap.decision.reportUrl.length)
            {
                const float ly = wy + 48f;
                const float lw = cardW - 48f;
                dew.list.textRun(cx + 24f, ly, m.fontCaption, true,
                    "Report to developer: " ~ snap.decision.reportUrl, c.link, m.fontFamily);
                _autoReportX = cx + 24f;
                _autoReportY = ly - 2f;
                _autoReportW = lw;
                _autoReportH = 20f;
                _autoReportUrl = snap.decision.reportUrl;
            }
            else
            {
                dew.list.textRun(cx + 24f, wy + 48f, m.fontCaption, false,
                    "Repository link unavailable (VCS metadata disabled or not configured).",
                    c.tertiaryLabel, m.fontFamily);
            }
        }
    }

    /// Dispatch pointer; handlers may dirty state — next `frame` rebuilds.
    bool pointer(PointerEvent ev) @safe
    {
        lastPointerX = ev.x;
        lastPointerY = ev.y;
        if (ev.phase == PointerPhase.Up && _autoReportUrl.length
            && ev.x >= _autoReportX && ev.x <= _autoReportX + _autoReportW
            && ev.y >= _autoReportY && ev.y <= _autoReportY + _autoReportH)
        {
            if (onOpenLoadReportUrl !is null)
                onOpenLoadReportUrl(_autoReportUrl);
            return true;
        }
        if (spotlight.isActive() && spotlight.handlePointer(ev))
        {
            tooltips.dismiss();
            hoverFlyouts.dismissImmediate();
            if (!spotlight.isActive())
                endDesktopSpotlightOverlay();
            return true;
        }
        if (overlays.isOpen() && overlays.handlePointer(dew.pointers, ev))
        {
            tooltips.dismiss();
            hoverFlyouts.dismissImmediate();
            return true;
        }
        if (hoverFlyouts.isVisible() && hoverFlyouts.handlePointer(dew.pointers, ev))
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
        ink.reducedMotion = anims.reducedMotion;
        ulong hitKey = 0;
        if (hitId.valid && hitId.index < dew.ui.store.length)
        {
            const ref hn = dew.ui.store[hitId];
            hitKey = inkKeyForNode(hn.x, hn.y, hn.w, hn.h);
        }
        if (ev.phase == PointerPhase.Move)
        {
            hoveredNode = hitId;
            ink.updatePointerHover(hitKey, theme.current.interaction.hoverFadeMs);
            tooltips.onPointerMove(dew.ui.store, dew.root, paintHints, ev.x, ev.y);
            hoverFlyouts.onPointerMove(dew.ui.store, dew.root, paintHints, ev.x, ev.y);
        }
        else if (ev.phase == PointerPhase.Down)
        {
            tooltips.dismiss();
            hoverFlyouts.dismissImmediate();
            hoveredNode = hitId;
            if (ev.kind != PointerKind.Mouse || ev.button == PointerButton.Left
                || ev.button == PointerButton.Contact)
            {
                pressedNode = hitId;
                if (hitId.valid && hitKey != 0)
                {
                    const ref hn = dew.ui.store[hitId];
                    ink.spawnRipple(hitKey, ev.x - hn.x, ev.y - hn.y, hn.w, hn.h,
                        theme.current.interaction);
                }
            }
        }
        else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
        {
            if (ev.phase == PointerPhase.Cancel)
            {
                tooltips.dismiss();
                hoverFlyouts.dismissImmediate();
                ink.cancelAllActive();
            }
            else
            {
                ink.confirmAllActive();
            }
            pressedNode = NodeId.init;
            hoveredNode = ev.phase == PointerPhase.Up ? hitId : NodeId.init;
            ink.updatePointerHover(ev.phase == PointerPhase.Up ? hitKey : 0,
                theme.current.interaction.hoverFadeMs);
        }
        const bool consumed = dew.pointer(ev);
        if (ev.phase == PointerPhase.Move && isSplitResizing())
            requestRebuild();
        return consumed;
    }

    bool key(KeyEvent ev) @safe
    {
        tooltips.dismiss();
        if (spotlight.isActive() && spotlight.handleKey(ev))
        {
            if (!spotlight.isActive())
                endDesktopSpotlightOverlay();
            return true;
        }
        if (scrollbars.isAutoScrolling() && ev.phase == KeyPhase.Down && ev.key == "Escape")
        {
            scrollbars.cancelAutoScroll();
            return true;
        }
        if (overlays.isOpen() && overlays.handleKey(dew.pointers, ev))
            return true;
        if (hoverFlyouts.isVisible() && ev.phase == KeyPhase.Down && ev.key == "Escape")
        {
            hoverFlyouts.dismissImmediate();
            return true;
        }
        return dew.key(ev);
    }

    bool textInput(TextInputEvent ev) @safe
    {
        if (spotlight.isActive())
            return true;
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
        if (spotlight.isActive())
            return true;
        if (overlays.isOpen() && overlays.handleWheel(ev, scrollbars.wheelStepPx))
            return true;
        if (hoverFlyouts.isVisible() && hoverFlyouts.handleWheel(ev, scrollbars.wheelStepPx))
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

    private static bool isWindowCaptionRoleAt(ref NodeStore store, NodeId id, float x, float y) @safe
    {
        if (!id.valid || id.index >= store.length)
            return false;
        ref Node n = store[id];
        float lx = x, ly = y;
        n.transform.inversePoint(lx, ly, n.x, n.y, n.w, n.h);
        if (lx < n.x || lx >= n.x + n.w || ly < n.y || ly >= n.y + n.h)
            return false;
        if (n.hitRole == HitTestRole.minimizeButton || n.hitRole == HitTestRole.maximizeButton
            || n.hitRole == HitTestRole.closeButton)
            return true;
        for (auto c = n.firstChild; c.valid; c = store[c].nextSibling)
        {
            if (isWindowCaptionRoleAt(store, c, lx, ly))
                return true;
        }
        return false;
    }

    CursorShape hoveredCursor(float x, float y) @safe
    {
        const sbCur = scrollbars.cursorAt(x, y);
        if (sbCur != CursorShape.Default)
            return sbCur;
        if (overlays.isOpen() && overlays.contains(x, y) && overlays.overlayRoot.valid)
            return dew.pointers.hoveredCursor(overlays.overlayBuilder.store, overlays.overlayRoot, x, y);
        if (hoverFlyouts.isVisible() && hoverFlyouts.flyoutRoot.valid
            && x >= hoverFlyouts.bounds.x && x <= hoverFlyouts.bounds.x + hoverFlyouts.bounds.w
            && y >= hoverFlyouts.bounds.y && y <= hoverFlyouts.bounds.y + hoverFlyouts.bounds.h)
            return dew.pointers.hoveredCursor(hoverFlyouts.flyoutBuilder.store, hoverFlyouts.flyoutRoot, x, y);
        if (isWindowCaptionRoleAt(dew.ui.store, dew.root, x, y))
            return CursorShape.Default;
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
        skipNextLayout = false;
        if (rebuildOnResize)
            needsRebuild = true;
    }

    /// Keep the next paint from skipping layout after a host framebuffer resize.
    void noteLiveResize() @safe @nogc nothrow
    {
        skipNextLayout = false;
        if (rebuildOnResize)
            needsRebuild = true;
    }

    void clearHover() @safe
    {
        hoveredNode = NodeId.init;
        pressedNode = NodeId.init;
        lastPointerX = -1;
        lastPointerY = -1;
        ink.updatePointerHover(0, 0f);
        ink.cancelAllActive();
        tooltips.dismiss();
        hoverFlyouts.dismissImmediate();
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

private NodeId hitTestInteractive(ref NodeStore store, NodeId id, float px, float py) @safe
{
    if (!id.valid)
        return NodeId.init;
    auto hit = hitInteractive(store, id, px, py, mouseMove(px, py, false));
    if (!hit.valid)
        return NodeId.init;
    const ref n = store[hit];
    if (n.kind == NodeKind.Button || n.kind == NodeKind.TextField
            || n.kind == NodeKind.CheckBox || n.onClick !is null || n.onPointer !is null
            || n.hitRole == HitTestRole.minimizeButton
            || n.hitRole == HitTestRole.maximizeButton
            || n.hitRole == HitTestRole.closeButton
            || n.focusable)
        return hit;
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
    const expected = primaryControlPaint(app.theme.current.colors).bg;
    bool sawPrimary;
    foreach (ref cmd; app.dew.list.cmds)
    {
        if (cmd.op == DrawOp.FillRoundedRect && cmd.color == expected)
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

unittest
{
    DuiApp app;
    app.topTintGlow.enabled = true;
    app.topTintGlow.blendHeightPx = 175f;
    app.init((ref UiBuilder ui) => Container().width(Length.percent(100)).height(Length.percent(100)),
        new SoftwareBackend(800, 600));
    app.dew.resize(800, 600);
    app.frame();

    bool foundGlow;
    static if (__traits(compiles, app.dew.list.fillRadialRect(0f, 0f, 1f, 1f, 0f, 0f, 1f, ColorRgba.init, ColorRgba.init, 1f)))
    {
        foreach (ref cmd; app.dew.list.cmds)
        {
            if (cmd.op == DrawOp.FillRect && cmd.isRadial)
            {
                assert(cmd.x == 0f && cmd.y == 0f);
                assert(cmd.w == 800f);
                assert(cmd.h == 175f);
                foundGlow = true;
            }
        }
        assert(foundGlow);

        // Resizing window stretches glow width, keeps vertical blend height fixed!
        app.dew.resize(1200, 960);
        app.frame();
        foundGlow = false;
        foreach (ref cmd; app.dew.list.cmds)
        {
            if (cmd.op == DrawOp.FillRect && cmd.isRadial)
            {
                assert(cmd.w == 1200f);
                assert(cmd.h == 175f);
                foundGlow = true;
            }
        }
        assert(foundGlow);
    }
    else
    {
        foreach (ref cmd; app.dew.list.cmds)
        {
            if (cmd.op == DrawOp.ImageBlit)
            {
                assert(cmd.x == 0f && cmd.y == 0f);
                assert(cmd.w == 800f);
                assert(cmd.h == 175f);
                foundGlow = true;
            }
        }
        assert(foundGlow);

        app.dew.resize(1200, 960);
        app.frame();
        foundGlow = false;
        foreach (ref cmd; app.dew.list.cmds)
        {
            if (cmd.op == DrawOp.ImageBlit)
            {
                assert(cmd.w == 1200f);
                assert(cmd.h == 175f);
                foundGlow = true;
            }
        }
        assert(foundGlow);
    }
}

unittest
{
    import dui.controls.button : StyledButton;

    DuiApp app;
    app.init((ref UiBuilder ui) @trusted {
        auto closeLike = StyledButton("X", ButtonVariant.plain, () @safe {})
            .width(46).height(32).hitTestRole(HitTestRole.closeButton);
        auto normalBtn = StyledButton("OK", ButtonVariant.accent, () @safe {})
            .width(80).height(32);
        return HStack(closeLike, normalBtn).spacing(8).width(200).height(40);
    }, new SoftwareBackend(200, 40));
    app.dew.resize(200, 40);
    app.frame();

    const root = app.dew.ui.store[app.dew.root];
    const closeNode = app.dew.ui.store[root.firstChild];
    const okNode = app.dew.ui.store[closeNode.nextSibling];
    assert(app.hoveredCursor(closeNode.x + closeNode.w * 0.5f, closeNode.y + closeNode.h * 0.5f)
        == CursorShape.Default);
    assert(app.hoveredCursor(okNode.x + okNode.w * 0.5f, okNode.y + okNode.h * 0.5f)
        == CursorShape.Pointer);
}

unittest
{
    // Verify rounded clip excludes corner pixels while painting interior through DuiApp + SoftwareBackend.
    auto sw = new SoftwareBackend(80, 80);
    DuiApp app;
    app.init((ref UiBuilder ui) {
        auto child = Container().width(80).height(80).background(ColorRgba.rgb(220, 60, 80));
        auto card = Container(child).width(80).height(80).clipContent(true);
        return hintSurface(card, SurfaceRole.card, false, 24f);
    }, sw);
    app.dew.resize(80, 80);
    app.frame();
    const bg = app.theme.current.colors.windowBackground;
    static if (__traits(compiles, app.dew.list.clipPushRounded(0f, 0f, 1f, 1f, 1f)))
    {
        // Corner pixel (0, 0) must remain window background because rounded clip radius = 24.
        assert(sw.pixels[0] == bg.r && sw.pixels[1] == bg.g && sw.pixels[2] == bg.b);
        // Interior pixel (40, 40) must show child fill.
        const size_t mid = (40 * 80 + 40) * 4;
        assert(sw.pixels[mid] == 220 && sw.pixels[mid + 1] == 60);
    }
}

unittest
{
    // Verify DuiApp automatically overlays an unaddressed slow load and handles report-link clicks.
    string clickedUrl;
    DuiApp app;
    app.loadRegistry.policy.delayShowMs = 200;
    app.loadRegistry.policy.slowThresholdMs = 1000;
    app.loadRegistry.policy.minSamples = 3;
    app.loadRegistry.configure("sec-ui",
        parseGitConfigVcsMetadata("[remote \"origin\"]\nurl = https://github.com/acme/sec-ui.git\n"));
    app.onOpenLoadReportUrl = (string url) @safe { clickedUrl = url; };

    foreach (_; 0 .. 3)
        app.loadRegistry.recordMeasured("protection-history", 7100, null, false, "Protection History");

    app.init((ref UiBuilder ui) => Text("Static Header"), new SoftwareBackend(640, 480));
    app.setDataZoneRect(0f, 48f, 640f, 432f);
    app.loadRegistry.beginTrace("protection-history", "Protection History", LoadingScope.dataZone, false);
    app.loadRegistry.pushStep("protection-history", "Querying protection events…");
    app.loadRegistry.setTraceElapsedForTest("protection-history", 1800);
    app.frame();

    bool sawAutoStep, sawAutoWarn, sawReport;
    foreach (ref cmd; app.dew.list.cmds)
    {
        if (cmd.op == DrawOp.TextRun)
        {
            if (cmd.text == "Querying protection events…") sawAutoStep = true;
            if (cmd.text == "Performance notice — automatic loading screen") sawAutoWarn = true;
            if (cmd.text == "Report to developer: https://github.com/acme/sec-ui/issues") sawReport = true;
        }
    }
    assert(sawAutoStep && sawAutoWarn && sawReport);
    assert(app.pointer(mouseUp(app._autoReportX + 20f, app._autoReportY + 8f)));
    assert(clickedUrl == "https://github.com/acme/sec-ui/issues");

    // On completion, overlay clears immediately while decoupled `onIncident` receives the slow load.
    SlowLoadIncident captured;
    bool gotIncident;
    app.loadRegistry.onIncident = (SlowLoadIncident inc) @safe {
        captured = inc;
        gotIncident = true;
    };
    app.loadRegistry.finishTrace("protection-history");
    assert(gotIncident && captured.zoneId == "protection-history");
    app.frame();
    bool sawWarnAfterFinish;
    foreach (ref cmd; app.dew.list.cmds)
        if (cmd.op == DrawOp.TextRun && cmd.text == "Performance notice — automatic loading screen")
            sawWarnAfterFinish = true;
    assert(!sawWarnAfterFinish);
}

unittest
{
    // Post-clear screenshot waits until automatic loading overlay disappears before capturing PNG.
    ubyte[] capturedPng;
    string capturedZone;
    uint capturedW, capturedH;

    DuiApp app;
    app.loadRegistry.policy.delayShowMs = 100;
    app.loadRegistry.policy.slowThresholdMs = 1000;
    app.loadRegistry.policy.minSamples = 3;
    foreach (_; 0 .. 3)
        app.loadRegistry.recordMeasured("history", 5000, null, false, "Protection History");

    app.onPostLoadScreenshot = (string zoneId, ubyte[] png, uint w, uint h) @safe {
        capturedZone = zoneId;
        capturedPng = png;
        capturedW = w;
        capturedH = h;
    };

    app.init((ref UiBuilder ui) => Text("Loaded Content"), new SoftwareBackend(160, 120));
    app.dew.resize(160, 120);
    app.loadRegistry.beginTrace("history", "Protection History", LoadingScope.dataZone, false);
    app.loadRegistry.setTraceElapsedForTest("history", 1500);
    app.armPostLoadScreenshot("history", 1);

    // Frame while overlay is active MUST NOT capture the loading screen!
    app.frame();
    assert(capturedPng.length == 0);

    // Once trace finishes and overlay clears, the next clean frame captures a valid PNG!
    app.loadRegistry.finishTrace("history");
    app.frame();
    assert(capturedZone == "history");
    assert(capturedW == 160 && capturedH == 120);
    assert(capturedPng.length > 32);
    assert(capturedPng[0 .. 8] == [0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A]);
}

unittest
{
    import dui.caret : CaretStyle;
    import dui.controls.text : boundTextField;
    import dui.theme_paint : hintCaret;

    // Plain blinking caret does not request VBlank pacing and skips redundant repaints while held visible.
    {
        State!string txt;
        DuiApp app;
        app.bind(txt);
        app.init((ref UiBuilder ui) => boundTextField(txt, "Search…"), new SoftwareBackend(240, 80));
        app.dew.resize(240, 80);
        app.frame();
        NodeId tfId;
        foreach (i, ref n; app.dew.ui.store.nodes)
            if (n.kind == NodeKind.TextField)
                tfId = NodeId(cast(uint) i);
        assert(tfId.valid);
        app.dew.focus(tfId, true);
        app.frame();
        assert(app.hasActiveAnimations());
        assert(!app.needsVBlankPacer());
        assert(!app.tickAnimations());
    }

    // Shimmering caret requests VBlank pacing and advances every tick.
    {
        State!string txt;
        DuiApp app;
        app.bind(txt);
        app.init((ref UiBuilder ui) => hintCaret(boundTextField(txt, "Search…"), CaretStyle.shimmering()),
            new SoftwareBackend(240, 80));
        app.dew.resize(240, 80);
        app.frame();
        NodeId tfId;
        foreach (i, ref n; app.dew.ui.store.nodes)
            if (n.kind == NodeKind.TextField)
                tfId = NodeId(cast(uint) i);
        assert(tfId.valid);
        app.dew.focus(tfId, true);
        app.frame();
        assert(app.needsVBlankPacer());
        assert(app.tickAnimations());
    }
}

unittest
{
    import dui.theme : ThemeMode;

    DuiApp parent;
    parent.theme.reset(ThemeMode.light);
    parent.init((ref UiBuilder ui) => Text("Parent"), new SoftwareBackend(160, 80));
    parent.dew.resize(160, 80);
    parent.frame();

    DuiApp child;
    child.followParentTheme();
    child.init((ref UiBuilder ui) => Text("Child"), new SoftwareBackend(160, 80));
    child.dew.resize(160, 80);
    child.frame();
    assert(child.theme.mode == ThemeMode.light);

    parent.theme.setMode(ThemeMode.dark, 0f);
    parent.frame();
    child.frame();
    assert(child.theme.mode == ThemeMode.dark);
    assert(child.theme.current.colors.windowBackground.r == parent.theme.current.colors.windowBackground.r);

    setActiveThemePublishEnabled(true);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.theme : ThemeMode;
    import dui.window.attention_child : setAttentionParentOverlaysForTest;

    ColorRgba sample(SoftwareBackend sw, int px, int py)
    {
        const size_t off = (cast(size_t) py * sw.width + cast(size_t) px) * 4;
        return ColorRgba(sw.pixels[off], sw.pixels[off + 1], sw.pixels[off + 2], sw.pixels[off + 3]);
    }

    auto parentSw = new SoftwareBackend(160, 80);
    DuiApp parent;
    parent.theme.reset(ThemeMode.dark);
    parent.init((ref UiBuilder ui) => Text("Parent"), parentSw);
    parent.dew.resize(160, 80);
    parent.frame();
    const undimmed = sample(parentSw, 8, 8);
    const undimmedEdge = sample(parentSw, 2, 2);

    setAttentionParentOverlaysForTest(true, false);
    parent.frame();
    const dimmed = sample(parentSw, 8, 8);
    assert(dimmed.r < undimmed.r && dimmed.g < undimmed.g && dimmed.b < undimmed.b,
        "attention child should dim the parent with a darkening overlay");

    auto childSw = new SoftwareBackend(160, 80);
    DuiApp child;
    child.followParentTheme();
    child.init((ref UiBuilder ui) => Text("Child"), childSw);
    child.dew.resize(160, 80);
    child.frame();
    const childPx = sample(childSw, 8, 8);
    assert(childPx.r == undimmed.r && childPx.g == undimmed.g && childPx.b == undimmed.b,
        "the attention child itself must stay undimmed");

    setAttentionParentOverlaysForTest(false, true);
    parent.frame();
    const restored = sample(parentSw, 8, 8);
    assert(restored.r == undimmed.r && restored.g == undimmed.g && restored.b == undimmed.b,
        "clearing the attention overlay restores the parent");
    const edge = sample(parentSw, 2, 2);
    assert(edge.r == undimmedEdge.r && edge.g == undimmedEdge.g && edge.b == undimmedEdge.b,
        "clicking the parent must not paint a dark frame around the contents");
}

unittest
{
    import dui.controls.button : StyledButton;
    import dui.display.text : Label;

    int underClicks;
    DuiApp app;
    app.init((ref UiBuilder ui) {
        return StyledButton("Under", ButtonVariant.plain, () { underClicks++; })
            .width(200).height(160);
    }, new SoftwareBackend(200, 160));
    app.buildOverlay = (ref UiBuilder ui, float w, float h) {
        return Label("Menu").width(w).height(h);
    };
    app.dew.resize(200, 160);
    app.frame();

    app.overlays.openMenuBelowAnchor("help-menu", 8, 8, 40, 20, 120, 80);
    app.frame();
    assert(app.overlays.contains(20, 40));

    const hoverBefore = app.hoveredNode;
    app.pointer(mouseMove(20, 40, false));
    app.frame();
    assert(app.hoveredNode != hoverBefore || !app.hoveredNode.valid
        || app.dew.ui.store[app.hoveredNode].kind != NodeKind.Button);

    assert(app.tap(20, 40));
    assert(underClicks == 0);
}
