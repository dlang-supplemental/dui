/// Token-aware paint pass with per-node `ThemePaintHints` and hover/pressed/focus states.
module dui.theme_paint;

import dew;
import dui.caret : CaretStyle, paintCaret;
import dui.color : applyChromaToLuma, contrastTextFor;
import dui.ink : emitBlurredRoundedRect, emitRoundedClipPush, InkController, inkKeyForNode;
import dui.text_edit;
import dui.theme;
import std.algorithm : max, min;
import std.math : PI, atan2, ceil, cos, fabs, sin, sqrt, tan;

/// Semantic surface role for containers, panels, badges, tabs, list rows, and overlays.
enum SurfaceRole : ubyte
{
    none,
    window,
    card,
    sidebar,
    toolbar,
    popover,
    muted,
    badge,
    badgeAccent,
    badgeDestructive,
    badgeOutline,
    listRow,
    listRowSelected,
    tabActive,
    tabInactive,
    controlButton,
    divider,
    progressTrack,
    progressFill,
    tooltip,
    dialogBackdrop,
    dialogSurface,
    switchTrackOff,
    switchTrackOn,
    switchThumb,
    alertInfo,
    alertSuccess,
    alertWarning,
    alertDestructive,
    highlightTarget,
    titleBar,
    windowCloseHover,
}

/// Card edge hosting a colored accent bar (`EdgeAccentStyle` / `EdgeAccentCard`).
enum AccentEdge : ubyte
{
    none,
    left,
    right,
    top,
    bottom,
}

/// Configurable accent stripe painted on any edge of a card or row.
/// - `edgeInset == 0f`: edge-touching stripe clipped smoothly to the card's rounded corner radius.
/// - `edgeInset > 0f`: detached floating rounded pill inset from the chosen edge.
/// `EdgeAccentCard` bakes `edgeInset + thickness + contentGap` into the inner content spacing automatically.
struct EdgeAccentStyle
{
    AccentEdge edge = AccentEdge.left;
    float edgeInset = 5f;
    float thickness = 3.5f;
    float contentGap = 12f;
    float endInset = 6f;
    bool hasCustomColor;
    ColorRgba color;

    /// Total clearance from the outer card edge to the inner content box along the accented edge.
    float contentOffset() const @safe @nogc pure nothrow
    {
        if (edge == AccentEdge.none)
            return 0f;
        return max(0f, edgeInset) + max(0f, thickness) + max(0f, contentGap);
    }
}

/// Custom display-list painter hook attached to a node during `rebuild()`.
alias CustomPaintFn = void delegate(ref DisplayList list, const ref ThemeTokens tokens,
    float x, float y, float w, float h) @safe;

/// Per-node styling hints attached during `DuiApp.rebuild()`.
struct NodePaintHint
{
    bool hasButtonVariant;
    ButtonVariant buttonVariant = ButtonVariant.accent;
    bool hasLabelStyle;
    LabelStyle labelStyle = LabelStyle.body;
    SurfaceRole surfaceRole = SurfaceRole.none;
    bool disabled;
    bool selected;
    bool suppressSelectionPill;
    bool selectionMarkUnder;
    bool border;
    bool centerText;
    float radiusOverride = -1;
    float hoverAnimAlpha = 1.0f;
    bool hasCustomHoverAlpha;
    size_t editStatePtr;
    const(BorderLayer)[] borderLayers;
    bool hasOutlineOverride;
    OutlineStyle outlineOverride;
    float focusOutlineOffset = -0.5f;
    bool hasCaretStyle;
    CaretStyle caretStyle;
    const(IconGlyph)* leadingIcon;
    float leadingIconSize = 14.0f;
    CustomPaintFn customPaint;
    CustomPaintFn postPaint;
    string tooltipText;
    ChromaAccent chromaOverride;
    bool hasEdgeAccent;
    EdgeAccentStyle edgeAccent;
    string hoverFlyoutId;
    bool hoverFlyoutIsGroup;
    string hoverFlyoutLabel;
    string trailingKeyCombo;
}

/// Live pointer/focus state for painting hover, pressed, and keyboard focus rings.
struct PaintInteractionState
{
    NodeId focused;
    NodeId hovered;
    NodeId pressed;
    bool focusVisible;
    const(InkController)* ink = null;
}

/// Per-frame table of node paint hints; cleared on each rebuild.
struct ThemePaintHints
{
    NodePaintHint[] hints;
    bool hasLiveAnimations;

    void clear() @trusted nothrow
    {
        hints.length = 0;
        hints.assumeSafeAppend();
        hasLiveAnimations = false;
    }

    void ensure(NodeId id) @safe nothrow
    {
        if (!id.valid)
            return;
        if (id.index >= hints.length)
            hints.length = id.index + 1;
    }

    ref NodePaintHint getOrCreate(NodeId id) @safe nothrow
    {
        ensure(id);
        return hints[id.index];
    }

    NodePaintHint lookup(NodeId id) const @safe @nogc pure nothrow
    {
        if (!id.valid || id.index >= hints.length)
            return NodePaintHint.init;
        return hints[id.index];
    }
}

private ThemePaintHints* activeHints;

/// Bind `hints` as the thread-local target for `hint*` helpers during `rebuild()`.
void beginPaintHints(ref ThemePaintHints hints) @trusted @nogc nothrow
{
    activeHints = &hints;
}

void endPaintHints() @safe @nogc nothrow
{
    activeHints = null;
}

/// Mark the current frame as containing an actively animating custom-painted widget
/// so host frame pacers keep ticking while the widget is mounted.
Widget hintLiveAnimation(Widget w) @trusted nothrow
{
    if (activeHints !is null)
        activeHints.hasLiveAnimations = true;
    return w;
}

/// Attach a `ButtonVariant` (and optional disabled/selected flags) to `w`.
Widget hintButton(Widget w, ButtonVariant variant, bool disabled = false, bool selected = false) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.hasButtonVariant = true;
        h.buttonVariant = variant;
        h.disabled = disabled;
        h.selected = selected;
    }
    return w;
}

/// Suppress the static 3px left selection pill on `SurfaceRole.listRowSelected`
/// (used when a `RectSpring`-animated sidebar indicator paints the gliding pill instead).
Widget hintSuppressSelectionPill(Widget w, bool suppress = true) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.suppressSelectionPill = suppress;
    }
    return w;
}

/// Paint the `SurfaceRole.listRowSelected` accent under the content instead of
/// as the default inset left pill. Compact icon rails use this so the mark
/// sits under the icon.
Widget hintSelectionMarkUnder(Widget w, bool under = true) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.selectionMarkUnder = under;
    }
    return w;
}

/// Attach a `LabelStyle` to `w`.
Widget hintLabel(Widget w, LabelStyle style) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.hasLabelStyle = true;
        h.labelStyle = style;
    }
    return w;
}

/// Attach a `SurfaceRole` (and optional border / radius) to `w`.
Widget hintSurface(Widget w, SurfaceRole role, bool border = false, float radiusOverride = -1) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.surfaceRole = role;
        h.border = border;
        h.radiusOverride = radiusOverride;
    }
    if (w.id.valid && (role == SurfaceRole.popover || role == SurfaceRole.dialogSurface
            || role == SurfaceRole.dialogBackdrop || role == SurfaceRole.tooltip))
        w = w.blockHitTest();
    return w;
}

/// Attach a `TextEditState` to a `TextField` so paint syncs layout bounds, caret, and selection.
Widget hintTextEdit(Widget w, TextEditState st) @trusted nothrow
{
    if (activeHints !is null && w.id.valid && st !is null)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.editStatePtr = cast(size_t) cast(void*) st;
    }
    return w;
}

/// Override animated hover opacity (used by 0.1s fade buttons such as `SoftCloseButton`).
Widget hintHoverAlpha(Widget w, float alpha01) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.hoverAnimAlpha = alpha01;
        h.hasCustomHoverAlpha = true;
    }
    return w;
}

/// Mark a button's label as horizontally centered (used by `IconButton`).
Widget hintCenteredText(Widget w, bool centered = true) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.centerText = centered;
    }
    return w;
}

/// Attach a custom `CaretStyle` override to a `TextField` (blink, shimmer, color, contrast, sampling).
Widget hintCaret(Widget w, CaretStyle style) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.hasCaretStyle = true;
        h.caretStyle = style;
    }
    return w;
}

/// Attach a leading vector icon rendered inside a single-line `TextField`.
Widget hintLeadingIcon(Widget w, const(IconGlyph)* icon, float iconSize = 14.0f) @trusted nothrow
{
    if (activeHints !is null && w.id.valid && icon !is null)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.leadingIcon = icon;
        h.leadingIconSize = iconSize > 0 ? iconSize : 14.0f;
    }
    return w;
}

/// Attach a custom paint delegate invoked after the node's own background/surface is drawn (before children).
Widget hintCustomPaint(Widget w, CustomPaintFn fn) @trusted nothrow
{
    if (activeHints !is null && w.id.valid && fn !is null)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.customPaint = fn;
    }
    return w;
}

/// Attach a custom post-paint delegate invoked after the node's children are drawn (inside its clip rect).
Widget hintPostPaint(Widget w, CustomPaintFn fn) @trusted nothrow
{
    if (activeHints !is null && w.id.valid && fn !is null)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.postPaint = fn;
    }
    return w;
}

/// Attach layered CSS-style borders (supporting solid or gradient strokes with alpha and insets).
Widget hintBorders(Widget w, const(BorderLayer)[] layers) @trusted nothrow
{
    if (activeHints !is null && w.id.valid && layers.length)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.borderLayers = layers;
    }
    return w;
}

/// Attach an explicit CSS-style outline drawn outside (or inset via negative offset) the border box.
Widget hintOutline(Widget w, OutlineStyle outline) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.hasOutlineOverride = true;
        h.outlineOverride = outline;
    }
    return w;
}

/// Adjust default keyboard focus outline offset for a node (e.g. `-0.5f` for segmented controls).
Widget hintFocusOutlineOffset(Widget w, float offset) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.focusOutlineOffset = offset;
    }
    return w;
}

/// Attach a floating hover tooltip string to `w`.
Widget hintTooltip(Widget w, const(char)[] text) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        try
        {
            ref h = activeHints.getOrCreate(w.id);
            h.tooltipText = text.length ? text.idup : null;
        }
        catch (Exception)
        {
        }
    }
    return w;
}

/// Apply a Luma+Chroma accent tint to targeted slots of `w` without altering its luminance hierarchy.
Widget hintChroma(Widget w, ColorRgba chroma, uint targets = ChromaTarget.borderAndText,
    float strength = 0.85f) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.chromaOverride = ChromaAccent(true, chroma, targets, strength);
    }
    return w;
}

/// Attach a generalized configurable edge accent stripe (`left`, `right`, `top`, `bottom`,
/// edge-touching clipped to rounded corners when `edgeInset == 0` or detached pill when `> 0`).
Widget hintEdgeAccent(Widget w, EdgeAccentStyle style) @trusted nothrow
{
    if (activeHints !is null && w.id.valid)
    {
        ref h = activeHints.getOrCreate(w.id);
        h.hasEdgeAccent = true;
        h.edgeAccent = style;
        h.suppressSelectionPill = true;
    }
    return w;
}

/// Attach a trailing right-aligned keyboard shortcut badge rendered inside a single-line `TextField`.
Widget hintTrailingKeyCombo(Widget w, const(char)[] combo) @trusted nothrow
{
    if (activeHints !is null && w.id.valid && combo.length)
    {
        try
        {
            ref h = activeHints.getOrCreate(w.id);
            h.trailingKeyCombo = combo.idup;
        }
        catch (Exception)
        {
        }
    }
    return w;
}

/// Tag a collapsed sidebar rail icon so hovering for 500ms fades in an anchored overlay flyout.
Widget hintHoverFlyout(Widget w, string flyoutId, bool isGroup, string label = null) @trusted nothrow
{
    if (activeHints !is null && w.id.valid && flyoutId.length)
    {
        try
        {
            ref h = activeHints.getOrCreate(w.id);
            h.hoverFlyoutId = flyoutId;
            h.hoverFlyoutIsGroup = isGroup;
            h.hoverFlyoutLabel = label.length ? label : null;
        }
        catch (Exception)
        {
        }
    }
    return w;
}

private void paintEdgeAccent(ref DisplayList list, const ref Node n, const ref NodePaintHint h,
    const ref ThemeTokens tokens, float cardRad) @safe nothrow
{
    if (!h.hasEdgeAccent || h.edgeAccent.edge == AccentEdge.none || n.w <= 2f || n.h <= 2f)
        return;
    const st = h.edgeAccent;
    const float t = max(1f, st.thickness);
    const float inset = max(0f, st.edgeInset);
    const effC = effectiveChroma(h, tokens);
    ColorRgba col;
    if (st.hasCustomColor)
        col = st.color;
    else if (effC.enabled && (effC.targets & (ChromaTarget.focusRing | ChromaTarget.border | ChromaTarget.icon)))
        col = applyChromaToLuma(ColorRgba.rgb(156, 163, 175), effC.chroma, effC.strength);
    else
        col = tokens.colors.focusRing;

    const float r = max(0f, min(cardRad, min(n.w, n.h) * 0.5f));
    emitRoundedClipPush(list, n.x, n.y, n.w, n.h, r);
    scope (exit)
        list.clipPop();

    if (inset <= 0.5f)
    {
        // Stay inside the rounded card even when the host clip is only a rectangle.
        emitContainedFlushAccent(list, n, r, t, st.edge, col);
        return;
    }

    // Detached floating pill mode: inset cleanly from the chosen edge and perpendicular ends.
    const float endPad = max(0f, st.endInset);
    const float pillRad = min(t * 0.5f, 4f);
    final switch (st.edge)
    {
    case AccentEdge.none:
        break;
    case AccentEdge.left:
        if (n.h > endPad * 2f + 2f)
            list.fillRoundedRect(n.x + inset, n.y + endPad, t, n.h - endPad * 2f, pillRad, col);
        break;
    case AccentEdge.right:
        if (n.h > endPad * 2f + 2f)
            list.fillRoundedRect(n.x + n.w - inset - t, n.y + endPad, t, n.h - endPad * 2f, pillRad, col);
        break;
    case AccentEdge.top:
        if (n.w > endPad * 2f + 2f)
            list.fillRoundedRect(n.x + endPad, n.y + inset, n.w - endPad * 2f, t, pillRad, col);
        break;
    case AccentEdge.bottom:
        if (n.w > endPad * 2f + 2f)
            list.fillRoundedRect(n.x + endPad, n.y + n.h - inset - t, n.w - endPad * 2f, t, pillRad, col);
        break;
    }
}

private ChromaAccent effectiveChroma(const ref NodePaintHint h, const ref ThemeTokens tokens) @safe @nogc pure nothrow
{
    return h.chromaOverride.enabled ? h.chromaOverride : tokens.chroma;
}

void paintThemedTree(ref NodeStore store, NodeId root, ref DisplayList list,
    const ref ThemeTokens tokens, const ref ThemePaintHints hints,
    PaintInteractionState interaction = PaintInteractionState.init) @safe
{
    if (!root.valid)
        return;
    paintThemedNode(store, root, list, tokens, hints, interaction);
}

/// Append a circular arc from `a0` to `a1` (radians, y-down) as cubic segments.
private void emitArc(ref DisplayList list, float cx, float cy, float r, float a0, float a1) @safe nothrow
{
    float delta = a1 - a0;
    while (delta <= -PI)
        delta += 2f * PI;
    while (delta > PI)
        delta -= 2f * PI;
    int steps = cast(int) ceil(fabs(delta) / (PI * 0.5f));
    if (steps < 1)
        steps = 1;
    const float step = delta / steps;
    float a = a0;
    foreach (_; 0 .. steps)
    {
        const float aNext = a + step;
        const float k = (4f / 3f) * tan(step * 0.25f);
        const float x0 = cx + r * cos(a);
        const float y0 = cy + r * sin(a);
        const float x1 = cx + r * cos(aNext);
        const float y1 = cy + r * sin(aNext);
        list.pathCubicTo(
            x0 - k * r * sin(a), y0 + k * r * cos(a),
            x1 + k * r * sin(aNext), y1 - k * r * cos(aNext),
            x1, y1);
        a = aNext;
    }
}

/// Flush edge strip that stays inside a rounded card, even when the host
/// applies only a rectangular clip. The strip follows the card's outer corners.
private void emitContainedFlushAccent(ref DisplayList list, const ref Node n,
    float rad, float bar, AccentEdge edge, ColorRgba accent) @safe nothrow
{
    if (edge == AccentEdge.none || n.w <= 2f || n.h <= 2f || bar <= 0f)
        return;
    const float r = max(0f, min(rad, min(n.w, n.h) * 0.5f));
    const bool vertical = edge == AccentEdge.left || edge == AccentEdge.right;
    const float b = min(bar, vertical ? n.w : n.h);
    if (r <= 0.5f)
    {
        final switch (edge)
        {
        case AccentEdge.none:
            break;
        case AccentEdge.left:
            list.fillRect(n.x, n.y, b, n.h, accent);
            break;
        case AccentEdge.right:
            list.fillRect(n.x + n.w - b, n.y, b, n.h, accent);
            break;
        case AccentEdge.top:
            list.fillRect(n.x, n.y, n.w, b, accent);
            break;
        case AccentEdge.bottom:
            list.fillRect(n.x, n.y + n.h - b, n.w, b, accent);
            break;
        }
        return;
    }

    const float x = n.x;
    const float y = n.y;
    const float w = n.w;
    const float h = n.h;
    list.pathBegin();
    final switch (edge)
    {
    case AccentEdge.none:
        break;
    case AccentEdge.left:
        if (b >= r)
        {
            list.pathMoveTo(x + b, y);
            list.pathLineTo(x + b, y + h);
            list.pathLineTo(x + r, y + h);
            emitArc(list, x + r, y + h - r, r, PI * 0.5f, PI);
            list.pathLineTo(x, y + r);
            emitArc(list, x + r, y + r, r, PI, PI * 1.5f);
            list.pathLineTo(x + b, y);
        }
        else
        {
            const float dy = sqrt(max(0f, r * r - (r - b) * (r - b)));
            const float yTop = y + r - dy;
            const float yBot = y + h - r + dy;
            float aBot = atan2(yBot - (y + h - r), (x + b) - (x + r));
            float aTop = atan2(yTop - (y + r), (x + b) - (x + r));
            if (aBot < 0f)
                aBot += 2f * PI;
            if (aTop < 0f)
                aTop += 2f * PI;
            list.pathMoveTo(x + b, yTop);
            list.pathLineTo(x + b, yBot);
            emitArc(list, x + r, y + h - r, r, aBot, PI);
            list.pathLineTo(x, y + r);
            emitArc(list, x + r, y + r, r, PI, aTop);
        }
        break;
    case AccentEdge.right:
        if (b >= r)
        {
            list.pathMoveTo(x + w - b, y);
            list.pathLineTo(x + w - r, y);
            emitArc(list, x + w - r, y + r, r, -PI * 0.5f, 0f);
            list.pathLineTo(x + w, y + h - r);
            emitArc(list, x + w - r, y + h - r, r, 0f, PI * 0.5f);
            list.pathLineTo(x + w - b, y + h);
            list.pathLineTo(x + w - b, y);
        }
        else
        {
            const float dy = sqrt(max(0f, r * r - (r - b) * (r - b)));
            const float yTop = y + r - dy;
            const float yBot = y + h - r + dy;
            const float aTop = atan2(yTop - (y + r), (x + w - b) - (x + w - r));
            const float aBot = atan2(yBot - (y + h - r), (x + w - b) - (x + w - r));
            list.pathMoveTo(x + w - b, yTop);
            list.pathLineTo(x + w - b, yBot);
            emitArc(list, x + w - r, y + h - r, r, aBot, 0f);
            list.pathLineTo(x + w, y + r);
            emitArc(list, x + w - r, y + r, r, 0f, aTop);
        }
        break;
    case AccentEdge.top:
        if (b >= r)
        {
            list.pathMoveTo(x, y + b);
            list.pathLineTo(x, y + r);
            emitArc(list, x + r, y + r, r, PI, PI * 1.5f);
            list.pathLineTo(x + w - r, y);
            emitArc(list, x + w - r, y + r, r, -PI * 0.5f, 0f);
            list.pathLineTo(x + w, y + b);
            list.pathLineTo(x, y + b);
        }
        else
        {
            const float dx = sqrt(max(0f, r * r - (r - b) * (r - b)));
            const float xLeft = x + r - dx;
            const float xRight = x + w - r + dx;
            const float aLeft = atan2((y + b) - (y + r), xLeft - (x + r));
            const float aRight = atan2((y + b) - (y + r), xRight - (x + w - r));
            list.pathMoveTo(xLeft, y + b);
            list.pathLineTo(xRight, y + b);
            emitArc(list, x + w - r, y + r, r, aRight, -PI * 0.5f);
            list.pathLineTo(x + r, y);
            emitArc(list, x + r, y + r, r, -PI * 0.5f, aLeft);
        }
        break;
    case AccentEdge.bottom:
        if (b >= r)
        {
            list.pathMoveTo(x, y + h - b);
            list.pathLineTo(x + w, y + h - b);
            list.pathLineTo(x + w, y + h - r);
            emitArc(list, x + w - r, y + h - r, r, 0f, PI * 0.5f);
            list.pathLineTo(x + r, y + h);
            emitArc(list, x + r, y + h - r, r, PI * 0.5f, PI);
            list.pathLineTo(x, y + h - b);
        }
        else
        {
            const float dx = sqrt(max(0f, r * r - (r - b) * (r - b)));
            const float xLeft = x + r - dx;
            const float xRight = x + w - r + dx;
            float aLeft = atan2((y + h - b) - (y + h - r), xLeft - (x + r));
            float aRight = atan2((y + h - b) - (y + h - r), xRight - (x + w - r));
            if (aLeft < 0f)
                aLeft += 2f * PI;
            list.pathMoveTo(xLeft, y + h - b);
            list.pathLineTo(xRight, y + h - b);
            emitArc(list, x + w - r, y + h - r, r, aRight, PI * 0.5f);
            list.pathLineTo(x + r, y + h);
            emitArc(list, x + r, y + h - r, r, PI * 0.5f, aLeft);
        }
        break;
    }
    list.pathClose();
    list.pathFill(accent);
}

/// Left accent strip used by alert surfaces.
private void emitContainedLeftAccent(ref DisplayList list, const ref Node n,
    float rad, float bar, ColorRgba accent) @safe nothrow
{
    emitContainedFlushAccent(list, n, rad, bar, AccentEdge.left, accent);
}

private void paintAlertSurface(ref DisplayList list, const ref Node n, const ref NodePaintHint h,
    const ref ThemeMetrics m, ColorRgba bg, ColorRgba accent) @safe nothrow
{
    const float rad = max(0f, min(h.radiusOverride >= 0 ? h.radiusOverride : m.radiusGroup, min(n.w, n.h) * 0.5f));
    list.fillRoundedRect(n.x, n.y, n.w, n.h, rad, bg);
    if (n.w > 2f && n.h > 2f)
    {
        emitRoundedClipPush(list, n.x, n.y, n.w, n.h, rad);
        emitContainedLeftAccent(list, n, rad, 4f, accent);
        list.clipPop();
    }
    list.strokeRect(n.x, n.y, n.w, n.h, accent, 1, rad);
}

private void paintFocusRing(ref DisplayList list, ref Node n, const ref NodePaintHint h,
    const ref ThemeTokens tokens) @safe nothrow
{
    const r = h.radiusOverride >= 0 ? h.radiusOverride : tokens.metrics.radiusControl;
    list.strokeOutline(n.x, n.y, n.w, n.h, r,
        OutlineStyle.solid(tokens.colors.focusRing, 1.5f, h.focusOutlineOffset));
}

private void paintSurfaceRole(ref DisplayList list, ref Node n, const ref NodePaintHint h,
    const ref ThemeTokens tokens, bool hovered, bool pressed,
    const(InkController)* ink = null, bool focused = false) @safe nothrow
{
    const c = tokens.colors;
    const m = tokens.metrics;
    const r = h.radiusOverride >= 0 ? h.radiusOverride : m.radiusControl;

    final switch (h.surfaceRole)
    {
    case SurfaceRole.none:
        if (n.fillBackground)
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, n.bgColor);
        if (h.border)
            list.strokeRect(n.x, n.y, n.w, n.h, c.controlBorder);
        break;
    case SurfaceRole.window:
        list.fillRect(n.x, n.y, n.w, n.h, c.windowBackground);
        if (h.border && n.w > 4f && n.h > 4f)
        {
            const frame = helperWindowFrameColor(c);
            list.strokeRect(n.x + 1.5f, n.y + 1.5f, n.w - 3f, n.h - 3f, frame, 3);
        }
        break;
    case SurfaceRole.card:
        {
            const float cardRad = h.radiusOverride >= 0 ? h.radiusOverride : m.radiusGroup;
            if (tokens.interaction.enableElevationShadows && n.w > 2f && n.h > 2f)
            {
                emitBlurredRoundedRect(list, n.x, n.y + 2.0f, n.w, n.h, cardRad,
                    5.0f * tokens.interaction.elevationShadowScale,
                    ColorRgba(0, 0, 0, 28));
            }
            if (n.hasBackground && !n.background.empty())
            {
                if (!n.background.hasOpaqueBase())
                    list.fillRoundedRect(n.x, n.y, n.w, n.h, cardRad, c.cardBackground);
                paintBackground(list, n.x, n.y, n.w, n.h, cardRad, n.background);
            }
            else
            {
                const bool hasFullOpaqueImage = n.meshPixels.length && n.meshSrcW && n.meshSrcH
                    && n.imageAlpha >= 0.999f
                    && (n.imageFit == ImageFit.tile || n.imageFit == ImageFit.tileMirror
                        || n.imageFit == ImageFit.stretch || n.imageFit == ImageFit.cover);
                if (!hasFullOpaqueImage)
                    list.fillRoundedRect(n.x, n.y, n.w, n.h, cardRad, c.cardBackground);
                if (n.meshPixels.length && n.meshSrcW && n.meshSrcH)
                {
                    list.imageBlit(n.x, n.y, n.w, n.h, n.meshSrcW, n.meshSrcH, n.meshPixels,
                        n.imageAlpha, n.imageFit, n.imageAlignX, n.imageAlignY, n.imageTileScale, cardRad);
                }
            }
            list.strokeRect(n.x, n.y, n.w, n.h, (hovered && n.onClick !is null) ? c.accent : c.cardBorder, 1, cardRad);
        }
        break;
    case SurfaceRole.sidebar:
        list.fillRect(n.x, n.y, n.w, n.h, c.sidebarBackground);
        if (h.border)
            list.strokeRect(n.x, n.y, n.w, n.h, c.separator);
        break;
    case SurfaceRole.toolbar:
        list.fillRect(n.x, n.y, n.w, n.h, c.toolbarBackground);
        if (h.border)
            list.strokeRect(n.x, n.y, n.w, n.h, c.separator);
        break;
    case SurfaceRole.popover:
        if (tokens.interaction.enableElevationShadows && n.w > 2f && n.h > 2f)
        {
            emitBlurredRoundedRect(list, n.x, n.y + 4.0f, n.w, n.h, m.radiusGroup,
                9.0f * tokens.interaction.elevationShadowScale,
                ColorRgba(0, 0, 0, 48));
        }
        list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusGroup, c.popoverBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.cardBorder, 1, m.radiusGroup);
        break;
    case SurfaceRole.muted:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.mutedBackground);
        if (h.border)
            list.strokeRect(n.x, n.y, n.w, n.h, c.controlBorder, 1, r);
        break;
    case SurfaceRole.badge:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.mutedBackground);
        break;
    case SurfaceRole.badgeAccent:
        {
            auto paint = primaryControlPaint(c, hovered, pressed);
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, paint.bg);
            list.strokeRect(n.x, n.y, n.w, n.h, paint.border, 1, r);
        }
        break;
    case SurfaceRole.badgeDestructive:
        {
            auto paint = tintedControlPaint(c, c.destructive, hovered, pressed);
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, paint.bg);
            list.strokeRect(n.x, n.y, n.w, n.h, paint.border, 1, r);
        }
        break;
    case SurfaceRole.badgeOutline:
        list.strokeRect(n.x, n.y, n.w, n.h,
            chromaButtonBorder(c.controlBorder, effectiveChroma(h, tokens)), 1, r);
        break;
    case SurfaceRole.listRow:
        if (pressed && hovered)
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.pressedBackground);
        else if (hovered)
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.hoverBackground);
        if (ink !is null)
        {
            const tint = tokens.interaction.stateLayerColor.a > 0 ? tokens.interaction.stateLayerColor : c.label;
            ink.paintNodeInk(list, inkKeyForNode(n.x, n.y, n.w, n.h), n.x, n.y, n.w, n.h, r,
                tint, focused, hovered, pressed, tokens.interaction);
        }
        break;
    case SurfaceRole.listRowSelected:
        {
            const effC = effectiveChroma(h, tokens);
            const selBg = (effC.enabled && (effC.targets & ChromaTarget.selection))
                ? applyChromaToLuma(c.selectedContentBackground, effC.chroma, effC.strength * 0.55f)
                : c.selectedContentBackground;
            const pillCol = (effC.enabled && (effC.targets & (ChromaTarget.focusRing | ChromaTarget.border | ChromaTarget.icon)))
                ? applyChromaToLuma(ColorRgba.rgb(156, 163, 175), effC.chroma, effC.strength)
                : c.focusRing;
            const rowBg = (pressed && hovered)
                ? c.pressedBackground
                : (hovered ? lerpColor(selBg, c.hoverBackground, 0.55f) : selBg);
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, rowBg);
            if (ink !is null)
            {
                const tint = tokens.interaction.stateLayerColor.a > 0 ? tokens.interaction.stateLayerColor : c.selectedText;
                ink.paintNodeInk(list, inkKeyForNode(n.x, n.y, n.w, n.h), n.x, n.y, n.w, n.h, r,
                    tint, focused, hovered, pressed, tokens.interaction);
            }
            // Inset 3px indicator. Default is a left pill; compact rails place
            // the same mark under the icon. Zero layout box shift either way.
            if (!h.suppressSelectionPill && !h.hasEdgeAccent && n.h >= 16f && n.w >= 16f)
            {
                if (h.selectionMarkUnder)
                {
                    const float markW = min(18f, max(10f, n.w - 16f));
                    list.fillRoundedRect(n.x + (n.w - markW) * 0.5f, n.y + n.h - 6.5f, markW, 3f, 1.5f, pillCol);
                }
                else
                    list.fillRoundedRect(n.x + 5f, n.y + 6f, 3f, n.h - 12f, 1.5f, pillCol);
            }
        }
        break;
    case SurfaceRole.tabActive:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.controlBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.controlBorder, 1, r);
        break;
    case SurfaceRole.tabInactive:
        if (pressed && hovered)
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.pressedBackground);
        else if (hovered)
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.hoverBackground);
        if (ink !is null)
        {
            const tint = tokens.interaction.stateLayerColor.a > 0 ? tokens.interaction.stateLayerColor : c.label;
            ink.paintNodeInk(list, inkKeyForNode(n.x, n.y, n.w, n.h), n.x, n.y, n.w, n.h, r,
                tint, focused, hovered, pressed, tokens.interaction);
        }
        break;
    case SurfaceRole.controlButton:
        {
            const bg = (pressed && hovered)
                ? c.pressedBackground
                : (hovered ? c.hoverBackground : c.controlBackground);
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, bg);
            if (ink !is null)
            {
                const tint = tokens.interaction.stateLayerColor.a > 0 ? tokens.interaction.stateLayerColor : c.label;
                ink.paintNodeInk(list, inkKeyForNode(n.x, n.y, n.w, n.h), n.x, n.y, n.w, n.h, r,
                    tint, focused, hovered, pressed, tokens.interaction);
            }
            if (h.border)
                list.strokeRect(n.x, n.y, n.w, n.h,
                    chromaButtonBorder(c.controlBorder, effectiveChroma(h, tokens)), 1, r);
        }
        break;
    case SurfaceRole.divider:
        list.fillRect(n.x, n.y, n.w, n.h, c.separator);
        break;
    case SurfaceRole.progressTrack:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.meterTrackBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.meterTrackBorder, 1, r);
        break;
    case SurfaceRole.progressFill:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.accent);
        break;
    case SurfaceRole.tooltip:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.accent);
        break;
    case SurfaceRole.dialogBackdrop:
        list.fillRect(n.x, n.y, n.w, n.h, c.backdrop);
        break;
    case SurfaceRole.dialogSurface:
        if (tokens.interaction.enableElevationShadows && n.w > 2f && n.h > 2f)
        {
            emitBlurredRoundedRect(list, n.x, n.y + 8.0f, n.w, n.h, m.radiusSheet,
                14.0f * tokens.interaction.elevationShadowScale,
                ColorRgba(0, 0, 0, 64));
        }
        list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusSheet, c.cardBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, helperWindowFrameColor(c), 2, m.radiusSheet);
        break;
    case SurfaceRole.switchTrackOff:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.switchTrackOff);
        break;
    case SurfaceRole.switchTrackOn:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.switchTrackOn);
        break;
    case SurfaceRole.switchThumb:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.switchThumb);
        break;
    case SurfaceRole.alertInfo:
        paintAlertSurface(list, n, h, m, c.alertInfoBg, c.focusRing);
        break;
    case SurfaceRole.alertSuccess:
        paintAlertSurface(list, n, h, m, c.alertSuccessBg, c.success);
        break;
    case SurfaceRole.alertWarning:
        paintAlertSurface(list, n, h, m, c.alertWarningBg, c.warning);
        break;
    case SurfaceRole.alertDestructive:
        paintAlertSurface(list, n, h, m, c.alertDestructiveBg, c.destructive);
        break;
    case SurfaceRole.highlightTarget:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusGroup, c.highlightTint);
        list.strokeRect(n.x, n.y, n.w, n.h, c.focusRing, 2, m.radiusGroup);
        break;
    case SurfaceRole.titleBar:
        list.fillRect(n.x, n.y, n.w, n.h, c.toolbarBackground);
        break;
    case SurfaceRole.windowCloseHover:
        {
            float effA = h.hasCustomHoverAlpha ? h.hoverAnimAlpha : (hovered ? 1.0f : 0.0f);
            if (pressed && hovered)
                list.fillRoundedRect(n.x, n.y, n.w, n.h, r, ColorRgba(197, 15, 31, 255));
            else if (hovered)
            {
                // SoftCloseButton hosts that never rebuild hover keep custom alpha at 0.
                // A hovered close control paints a solid Windows red, not a washed 25% tint.
                if (!h.hasCustomHoverAlpha || effA < 0.98f)
                    effA = 1.0f;
                if (effA > 1.0f)
                    effA = 1.0f;
                list.fillRoundedRect(n.x, n.y, n.w, n.h, r,
                    ColorRgba(232, 17, 35, cast(ubyte)(255 * effA)));
            }
            else if (h.hasCustomHoverAlpha && effA > 0.02f)
            {
                if (effA > 1.0f)
                    effA = 1.0f;
                const ubyte alpha = cast(ubyte)(255 * effA);
                if (alpha > 4)
                    list.fillRoundedRect(n.x, n.y, n.w, n.h, r,
                        ColorRgba(232, 17, 35, alpha));
            }
        }
        break;
    }

    if (h.hasEdgeAccent && h.edgeAccent.edge != AccentEdge.none)
    {
        const float accentRad = h.radiusOverride >= 0
            ? h.radiusOverride
            : (h.surfaceRole == SurfaceRole.card ? m.radiusGroup : r);
        paintEdgeAccent(list, n, h, tokens, accentRad);
    }
}

private ColorRgba labelColorFor(LabelStyle s, const ref ThemeColors c) @safe @nogc pure nothrow
{
    final switch (s)
    {
    case LabelStyle.largeTitle:
    case LabelStyle.title1:
    case LabelStyle.title2:
    case LabelStyle.title3:
    case LabelStyle.body:
        return c.label;
    case LabelStyle.headline:
        return c.settingLabel.a > 0 ? c.settingLabel : c.label;
    case LabelStyle.secondary:
        return c.secondaryLabel;
    case LabelStyle.tertiary:
    case LabelStyle.caption:
        return c.tertiaryLabel;
    }
}

private const(char)[] resolvedFontFamily(const(char)[] nodeFamily, const ref ThemeTokens tokens) @safe @nogc pure nothrow
{
    return nodeFamily.length ? nodeFamily : tokens.metrics.fontFamily;
}

private void paintButtonNode(ref DisplayList list, ref Node n, const ref NodePaintHint h,
    const ref ThemeTokens tokens, bool focused, bool hovered, bool pressed,
    const(InkController)* ink = null) @safe nothrow
{
    const c = tokens.colors;
    const m = tokens.metrics;
    const fam = resolvedFontFamily(n.fontFamily, tokens);
    const variant = h.hasButtonVariant ? h.buttonVariant : ButtonVariant.accent;
    const radius = h.radiusOverride >= 0
        ? h.radiusOverride
        : (tokens.interaction.pillButtons ? n.h * 0.5f : m.radiusControl);
    const bool boldText = variant == ButtonVariant.accent || variant == ButtonVariant.destructive || n.bold;

    float textXFor(const(char)[] txt) @safe nothrow
    {
        if (h.centerText || (variant != ButtonVariant.plain && variant != ButtonVariant.link))
        {
            const tw = measureText(txt, n.fontSize, boldText, fam);
            const minX = n.x + n.padX;
            const centered = n.x + (n.w - tw) * 0.5f;
            return centered > minX ? centered : minX;
        }
        if (variant == ButtonVariant.link)
            return n.x + n.padX;
        return n.x + n.padX + 8;
    }

    if (h.disabled)
    {
        if (variant != ButtonVariant.plain && variant != ButtonVariant.link)
        {
            list.fillRoundedRect(n.x, n.y, n.w, n.h, radius, c.disabledBackground);
            list.strokeRect(n.x, n.y, n.w, n.h, c.controlBorder, 1, radius);
        }
        const needClip = variant != ButtonVariant.link && n.w > 2;
        if (needClip)
            list.clipPush(n.x + 1, n.y, n.w - 2, n.h);
        list.textRun(textXFor(n.text), n.y + n.h * 0.5f + n.fontSize * 0.35f,
            n.fontSize, boldText, n.text, c.disabledLabel, fam);
        if (needClip)
            list.clipPop();
        return;
    }

    ColorRgba bg;
    ColorRgba borderCol;
    ColorRgba fg;
    bool drawBg = true;
    bool drawBorder = false;
    bool drawUnderline = false;

    final switch (variant)
    {
    case ButtonVariant.accent:
        {
            auto paint = primaryControlPaint(c, hovered, pressed);
            bg = h.selected ? c.selectedContentBackground : paint.bg;
            borderCol = h.selected ? c.focusRing : paint.border;
            fg = h.selected ? c.selectedText : paint.fg;
            drawBorder = true;
        }
        break;
    case ButtonVariant.secondary:
        {
            auto paint = secondaryControlPaint(c, hovered, pressed);
            bg = h.selected ? c.selectedContentBackground : paint.bg;
            borderCol = h.selected ? c.focusRing : paint.border;
            fg = h.selected ? c.selectedText : paint.fg;
            drawBorder = true;
        }
        break;
    case ButtonVariant.destructive:
        {
            auto paint = tintedControlPaint(c, c.destructive, hovered, pressed);
            bg = paint.bg;
            borderCol = paint.border;
            fg = paint.fg;
            drawBorder = true;
        }
        break;
    case ButtonVariant.plain:
        if (h.selected)
        {
            bg = c.selectedContentBackground;
            fg = c.selectedText;
        }
        else if (pressed)
        {
            bg = c.pressedBackground;
            fg = c.label;
        }
        else if (hovered)
        {
            bg = c.hoverBackground;
            fg = c.label;
        }
        else
        {
            drawBg = false;
            fg = c.label;
        }
        break;
    case ButtonVariant.bordered:
        bg = h.selected ? c.selectedContentBackground
            : (pressed ? c.pressedBackground : (hovered ? c.hoverBackground
                : (h.surfaceRole == SurfaceRole.card ? c.cardBackground : c.controlBackground)));
        borderCol = c.controlBorder;
        fg = h.selected ? c.selectedText : c.label;
        drawBorder = true;
        break;
    case ButtonVariant.segmented:
        bg = h.selected ? c.controlBackground
            : (pressed ? c.pressedBackground : (hovered ? c.hoverBackground : c.mutedBackground));
        borderCol = c.controlBorder;
        fg = h.selected ? c.label : c.secondaryLabel;
        drawBorder = h.selected;
        break;
    case ButtonVariant.link:
        drawBg = false;
        if (pressed)
        {
            fg = lerpColor(c.link, c.label, 0.2f);
            drawUnderline = true;
        }
        else if (hovered)
        {
            fg = c.link;
            drawUnderline = true;
        }
        else
        {
            fg = h.selected ? c.link : c.secondaryLabel;
            drawUnderline = h.selected;
        }
        break;
    }

    const effC = effectiveChroma(h, tokens);
    if (effC.enabled)
    {
        if (drawBorder)
            borderCol = chromaButtonBorder(borderCol, effC);
        if (effC.targets & ChromaTarget.text)
            fg = applyChromaToLuma(fg, effC.chroma, effC.strength * 0.85f);
        if (drawBg && (effC.targets & ChromaTarget.fill) && h.selected
            && variant != ButtonVariant.accent)
            bg = applyChromaToLuma(bg, effC.chroma, effC.strength * 0.85f);
    }

    if (drawBg && tokens.interaction.enableElevationShadows
        && (h.surfaceRole == SurfaceRole.card
            || (variant == ButtonVariant.bordered && hovered)))
    {
        const float offY = pressed ? 1.0f : 2.0f;
        const float blurSd = (pressed ? 2.5f : (hovered ? 6.0f : 4.2f)) * tokens.interaction.elevationShadowScale;
        const ubyte shadowA = pressed ? 32 : (hovered ? 52 : 38);
        emitBlurredRoundedRect(list, n.x, n.y + offY, n.w, n.h, radius, blurSd, ColorRgba(0, 0, 0, shadowA));
    }

    if (drawBg)
        list.fillRoundedRect(n.x, n.y, n.w, n.h, radius, bg);
    if (ink !is null && variant != ButtonVariant.link)
    {
        const tint = tokens.interaction.stateLayerColor.a > 0 ? tokens.interaction.stateLayerColor : fg;
        ink.paintNodeInk(list, inkKeyForNode(n.x, n.y, n.w, n.h), n.x, n.y, n.w, n.h, radius,
            tint, focused, hovered, pressed, tokens.interaction);
    }
    if (drawBorder)
        list.strokeRect(n.x, n.y, n.w, n.h, borderCol, 1, radius);
    if (h.borderLayers.length)
        list.strokeBorders(n.x, n.y, n.w, n.h, radius, h.borderLayers);
    if (focused)
        paintFocusRing(list, n, h, tokens);
    if (h.hasOutlineOverride && h.outlineOverride.enabled)
        list.strokeOutline(n.x, n.y, n.w, n.h, radius, h.outlineOverride);

    const tx = textXFor(n.text);
    const ty = n.y + n.h * 0.5f + n.fontSize * 0.35f;
    const needClip = variant != ButtonVariant.link && n.w > 2;
    if (needClip)
        list.clipPush(n.x + 1, n.y, n.w - 2, n.h);
    list.textRun(tx, ty, n.fontSize, boldText, n.text, fg, fam);
    if (drawUnderline && n.text.length)
    {
        const tw = measureText(n.text, n.fontSize, boldText, fam);
        list.line(tx, ty + 2.0f, tx + tw, ty + 2.0f, 1.0f, fg);
    }
    if (needClip)
        list.clipPop();
}

private struct ThemedClipRect
{
    bool active;
    float x0, y0, x1, y1;

    ThemedClipRect intersect(float nx, float ny, float nw, float nh) const @safe @nogc pure nothrow
    {
        const rx1 = nx + nw;
        const ry1 = ny + nh;
        if (!active)
            return ThemedClipRect(true, nx, ny, rx1, ry1);
        const ix0 = nx > x0 ? nx : x0;
        const iy0 = ny > y0 ? ny : y0;
        const ix1 = rx1 < x1 ? rx1 : x1;
        const iy1 = ry1 < y1 ? ry1 : y1;
        return ThemedClipRect(true, ix0, iy0, ix1, iy1);
    }

    bool outside(float nx, float ny, float nw, float nh) const @safe @nogc pure nothrow
    {
        if (!active)
            return false;
        return (ny + nh < y0) || (ny > y1) || (nx + nw < x0) || (nx > x1);
    }
}

private bool isThemedContainerKind(NodeKind k) @safe @nogc pure nothrow
{
    return k == NodeKind.VStack || k == NodeKind.HStack || k == NodeKind.Container
        || k == NodeKind.ScrollView || k == NodeKind.Canvas || k == NodeKind.Custom;
}

/// True when `hit` is `id` or a descendant of `id`, so a hover on an inner
/// icon or label still paints the parent row / close control.
private bool interactionHitsNode(ref NodeStore store, NodeId hit, NodeId id) @safe @nogc nothrow
{
    if (!hit.valid || !id.valid)
        return false;
    auto cur = hit;
    foreach (_; 0 .. 64)
    {
        if (!cur.valid || cur.index >= store.length)
            return false;
        if (cur.index == id.index)
            return true;
        cur = store[cur].parent;
    }
    return false;
}

private void paintThemedNode(ref NodeStore store, NodeId id, ref DisplayList list,
    const ref ThemeTokens tokens, const ref ThemePaintHints hints,
    PaintInteractionState interaction, ThemedClipRect clipRect = ThemedClipRect.init,
    bool parentCloseHot = false) @safe
{
    ref Node n = store[id];
    const hasOpacity = n.opacity < 0.999f;
    if (n.opacity <= 0.001f)
        return;
    const h = hints.lookup(id);
    const bool focused = interaction.focused.valid && interaction.focused.index == id.index;
    const bool showFocusRing = focused && interaction.focusVisible;
    const bool selfHovered = interaction.hovered.valid && interaction.hovered.index == id.index;
    const bool selfPressed = interaction.pressed.valid && interaction.pressed.index == id.index;
    const bool hoverSurface = h.surfaceRole == SurfaceRole.listRow
        || h.surfaceRole == SurfaceRole.listRowSelected
        || h.surfaceRole == SurfaceRole.windowCloseHover
        || h.surfaceRole == SurfaceRole.controlButton
        || h.surfaceRole == SurfaceRole.tabInactive;
    const bool hovered = selfHovered || (hoverSurface && interactionHitsNode(store, interaction.hovered, id));
    const bool pressed = selfPressed || (hoverSurface && interactionHitsNode(store, interaction.pressed, id));
    const bool closeHot = parentCloseHot || (h.surfaceRole == SurfaceRole.windowCloseHover
        && (hovered || (h.hasCustomHoverAlpha && h.hoverAnimAlpha > 0.35f)));

    const hasTransform = !n.transform.isIdentity();
    if (!hasTransform && clipRect.outside(n.x, n.y, n.w, n.h))
        return;
    const hasColorCtx = n.colorSpace != ColorSpace.inherit || n.gamutMapping != GamutMapping.inherit;
    if (hasColorCtx)
        list.pushColorContext(n.colorSpace, n.gamutMapping);
    if (hasOpacity)
        list.pushOpacity(n.opacity);
    if (hasTransform)
        list.pushTransform(n.transform, n.x, n.y, n.w, n.h);
    const bool wantsClip = (n.overflow == Overflow.clip || n.overflow == Overflow.hidden || n.clipContent)
        || n.kind == NodeKind.ScrollView;
    const bool clipKids = wantsClip && isThemedContainerKind(n.kind);
    const bool clipLeafText = (n.overflow == Overflow.clip || n.overflow == Overflow.hidden || n.clipContent)
        && n.w > 0 && n.h > 0;
    const childClip = clipKids
        ? (hasTransform ? ThemedClipRect.init : clipRect.intersect(n.x, n.y, n.w, n.h))
        : (hasTransform ? ThemedClipRect.init : clipRect);

    const c = tokens.colors;
    const m = tokens.metrics;

    final switch (n.kind)
    {
    case NodeKind.VStack:
    case NodeKind.HStack:
    case NodeKind.Container:
    case NodeKind.ScrollView:
    case NodeKind.Spacer:
    case NodeKind.Custom:
        paintSurfaceRole(list, n, h, tokens, hovered, pressed, interaction.ink, showFocusRing);
        if (h.borderLayers.length)
            list.strokeBorders(n.x, n.y, n.w, n.h,
                h.radiusOverride >= 0 ? h.radiusOverride : m.radiusControl, h.borderLayers);
        if (showFocusRing && n.focusable)
            paintFocusRing(list, n, h, tokens);
        if (h.hasOutlineOverride && h.outlineOverride.enabled)
            list.strokeOutline(n.x, n.y, n.w, n.h,
                h.radiusOverride >= 0 ? h.radiusOverride : m.radiusControl, h.outlineOverride);
        break;
    case NodeKind.Icon:
        paintSurfaceRole(list, n, h, tokens, hovered, pressed, interaction.ink, showFocusRing);
        if (n.icon !is null)
        {
            IconPalette pal;
            pal.fg = c.label;
            pal.muted = c.secondaryLabel;
            pal.accent = c.focusRing;
            pal.danger = c.destructive;
            pal.success = c.success;
            pal.warning = c.warning;
            const effIc = effectiveChroma(h, tokens);
            if (effIc.enabled && (effIc.targets & ChromaTarget.icon))
                pal.accent = applyChromaToLuma(pal.accent, effIc.chroma, effIc.strength);
            if (h.surfaceRole == SurfaceRole.badgeAccent)
                pal.fg = c.label;
            else if (h.surfaceRole == SurfaceRole.tooltip)
                pal.fg = c.onAccent;
            if (closeHot)
                pal.fg = ColorRgba.rgb(255, 255, 255);
            if (h.disabled)
            {
                pal.fg = c.disabledLabel;
                pal.muted = c.disabledLabel;
                pal.accent = c.disabledLabel;
            }
            emitIcon(list, n.icon, n.x + n.padX, n.y + n.padY,
                n.w - n.padX * 2, n.h - n.padY * 2, pal);
        }
        break;
    case NodeKind.Canvas:
        if (n.hasWideBgColor)
            list.fillRectWide(n.x, n.y, n.w, n.h, n.wideBgColor);
        else
            list.fillRect(n.x, n.y, n.w, n.h,
                n.fillBackground ? n.bgColor : c.controlBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.controlBorder);
        break;
    case NodeKind.MeshView:
        if (n.meshPixels.length && n.meshSrcW && n.meshSrcH)
            list.imageBlit(n.x, n.y, n.w, n.h, n.meshSrcW, n.meshSrcH, n.meshPixels, n.imageAlpha,
                n.imageFit, n.imageAlignX, n.imageAlignY, n.imageTileScale, 0.0f, n.imageColorSpace);
        else
            list.fillRect(n.x, n.y, n.w, n.h, c.groupedBackground);
        break;
    case NodeKind.Text:
        ColorRgba col = n.fgColorSet ? n.fgColor
            : (h.hasLabelStyle ? labelColorFor(h.labelStyle, c) : c.label);
        if (n.fgColorSet)
        {
            // Explicit foreground color takes precedence even on colored sticky surfaces
        }
        else if (h.disabled)
            col = c.disabledLabel;
        else if (h.surfaceRole == SurfaceRole.badgeAccent)
            col = c.label;
        else if (h.surfaceRole == SurfaceRole.tooltip)
            col = c.onAccent;
        else if (h.surfaceRole == SurfaceRole.badgeDestructive)
            col = c.label;
        else
        {
            const effTc = effectiveChroma(h, tokens);
            if (effTc.enabled && (effTc.targets & ChromaTarget.text))
                col = applyChromaToLuma(col, effTc.chroma, effTc.strength * 0.85f);
        }
        const textFam = resolvedFontFamily(n.fontFamily, tokens);
        bool shouldClipText = clipLeafText;
        if (!shouldClipText && !n.wrap && n.overflow == Overflow.auto_
            && n.w > 0 && n.h > 0 && n.text.length)
        {
            shouldClipText = measureText(n.text, n.fontSize, n.bold, textFam) > (n.w - n.padX * 2) + 2f;
        }
        if (shouldClipText)
            list.clipPush(n.x, n.y, n.w, n.h + 2f);
        if (n.wrap && n.w > 0)
        {
            auto lines = wrapTextLines(n.text, n.w - n.padX * 2, n.fontSize, n.bold, textFam);
            const lineH = n.fontSize * (n.bold ? 1.4f : 1.3f);
            float ly = n.y + n.padY + n.fontSize;
            foreach (line; lines)
            {
                list.textRun(n.x + n.padX, ly, n.fontSize, n.bold, line, col, textFam);
                ly += lineH;
            }
        }
        else
        {
            list.textRun(n.x + n.padX, n.y + n.padY + n.fontSize,
                n.fontSize, n.bold, n.text, col, textFam);
        }
        if (shouldClipText)
            list.clipPop();
        break;
    case NodeKind.Button:
        paintButtonNode(list, n, h, tokens, showFocusRing, hovered, pressed, interaction.ink);
        break;
    case NodeKind.TextField:
        paintTextField(list, n, h, tokens, focused, showFocusRing);
        break;
    case NodeKind.CheckBox:
        paintCheckBox(list, n, c, showFocusRing, clipLeafText, tokens.metrics.fontFamily);
        break;
    }

    if (clipKids)
    {
        const float clipRad = h.radiusOverride >= 0
            ? h.radiusOverride
            : ((h.surfaceRole == SurfaceRole.card || h.surfaceRole == SurfaceRole.popover)
                ? m.radiusGroup
                : (h.surfaceRole == SurfaceRole.dialogSurface ? m.radiusSheet : 0f));
        emitRoundedClipPush(list, n.x, n.y, n.w, n.h, clipRad);
    }
    if (h.customPaint !is null)
        h.customPaint(list, tokens, n.x, n.y, n.w, n.h);

    for (auto ch = n.firstChild; ch.valid; ch = store[ch].nextSibling)
        paintThemedNode(store, ch, list, tokens, hints, interaction, childClip, closeHot);

    if (h.postPaint !is null)
        h.postPaint(list, tokens, n.x, n.y, n.w, n.h);

    if (clipKids)
        list.clipPop();
    if (hasTransform)
        list.popTransform();
    if (hasOpacity)
        list.popOpacity();
    if (hasColorCtx)
        list.popColorContext();
}

private void paintCheckBox(ref DisplayList list, ref Node n, const ref ThemeColors c, bool focused,
    bool clipLeafText = false, string defaultFontFamily = defaultDuiFontFamily) @safe nothrow
{
    const box = n.fontSize;
    const bx = n.x + n.padX;
    const by = n.y + (n.h - box) * 0.5f;
    const fam = n.fontFamily.length ? n.fontFamily : defaultFontFamily;
    list.strokeRect(bx, by, box, box, focused ? c.focusRing : c.checkboxStroke);
    if (n.checked)
    {
        list.fillRect(bx + 2, by + 2, box - 4, box - 4, c.checkboxFill);
        list.pathBegin();
        list.pathMoveTo(bx + box * 0.22f, by + box * 0.55f);
        list.pathLineTo(bx + box * 0.42f, by + box * 0.75f);
        list.pathLineTo(bx + box * 0.8f, by + box * 0.28f);
        list.pathStroke(2, c.onAccent);
    }
    if (clipLeafText)
        list.clipPush(n.x, n.y, n.w, n.h + 2f);
    list.textRun(n.x + n.padX + box + 6, n.y + n.h * 0.5f + n.fontSize * 0.35f,
        n.fontSize, false, n.text, c.label, fam);
    if (clipLeafText)
        list.clipPop();
}

private void paintTextField(ref DisplayList list, ref Node n, const ref NodePaintHint h,
    const ref ThemeTokens tokens, bool focused, bool showFocusRing = false) @safe
{
    const c = tokens.colors;
    const m = tokens.metrics;
    const bgCol = n.fillBackground ? n.bgColor : c.textFieldBackground;
    list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusControl, bgCol);
    list.strokeRoundedRect(n.x, n.y, n.w, n.h, m.radiusControl, focused ? c.focusRing : c.controlBorder);
    if (showFocusRing)
        paintFocusRing(list, n, h, tokens);
    if (h.hasOutlineOverride && h.outlineOverride.enabled)
        list.strokeOutline(n.x, n.y, n.w, n.h, m.radiusControl, h.outlineOverride);

    float sx = n.textScrollX;
    float sy = n.textScrollY;
    int caretByte = n.caretByte;
    int selLo = n.selStartByte;
    int selHi = n.selEndByte;
    bool showCaret = focused;

    const CaretStyle effCaret = h.hasCaretStyle ? h.caretStyle : tokens.caret;

    const float leadingInset = (h.leadingIcon !is null && !n.multiline) ? (h.leadingIconSize + 8.0f) : 0.0f;
    const fam = resolvedFontFamily(n.fontFamily, tokens);

    if (h.editStatePtr != 0)
    {
        auto es = (() @trusted => cast(TextEditState) cast(void*) h.editStatePtr)();
        es.lastX = n.x;
        es.lastY = n.y;
        es.lastW = n.w;
        es.lastH = n.h;
        es.lastPadX = n.padX;
        es.lastPadY = n.padY;
        es.lastLeadingInset = leadingInset;
        es.lastFontSize = n.fontSize;
        es.lastBold = n.bold;
        es.lastFontFamily = fam;
        es.lastMultiline = n.multiline;
        es.ensureCaretVisible(n.text, n.w, n.h, n.padX, n.padY,
            n.fontSize, n.bold, fam, n.multiline, leadingInset);
        sx = es.scrollX;
        sy = es.scrollY;
        caretByte = cast(int) es.caret;
        size_t lo, hi;
        es.selectionRange(lo, hi);
        selLo = cast(int) lo;
        selHi = cast(int) hi;
        showCaret = focused && es.caretVisible(effCaret.blink, effCaret.blinkHoldMs, effCaret.blinkPeriodMs);
    }

    if (h.leadingIcon !is null && !n.multiline)
    {
        IconPalette pal;
        pal.fg = focused ? c.label : c.secondaryLabel;
        pal.muted = c.secondaryLabel;
        pal.accent = c.focusRing;
        pal.danger = c.destructive;
        pal.success = c.success;
        pal.warning = c.warning;
        emitIcon(list, h.leadingIcon, n.x + n.padX + 6,
            n.y + (n.h - h.leadingIconSize) * 0.5f,
            h.leadingIconSize, h.leadingIconSize, pal);
    }

    float trailingComboReserve = 0.0f;
    if (h.trailingKeyCombo.length && !n.multiline)
    {
        import std.string : strip;
        const raw = h.trailingKeyCombo.strip;
        const(char)[][] parts;
        size_t s0 = 0;
        foreach (i, char ch; raw)
        {
            if (ch == '+' && i > s0)
            {
                const seg = raw[s0 .. i].strip;
                if (seg.length) parts ~= seg;
                s0 = i + 1;
            }
        }
        if (s0 < raw.length)
        {
            const tail = raw[s0 .. $].strip;
            if (tail.length) parts ~= tail;
        }
        if (!parts.length && raw.length) parts ~= raw;

        const float capFs = 10.0f;
        const float capH = min(19.0f, max(14.0f, n.h - 10.0f));
        const float capPadX = 5.0f;
        const float capGap = 3.0f;
        float totalW = 0f;
        float[8] widths;
        const size_t cnt = min(parts.length, widths.length);
        foreach (idx; 0 .. cnt)
        {
            const tw = measureText(parts[idx], capFs, false, fam);
            widths[idx] = max(16.0f, tw + capPadX * 2.0f);
            totalW += widths[idx] + (idx > 0 ? capGap : 0f);
        }
        const float rightEdge = n.x + n.w - 7.0f;
        const float startX = rightEdge - totalW;
        if (startX > n.x + n.padX + leadingInset + 36.0f)
        {
            const float capY = n.y + (n.h - capH) * 0.5f;
            float cx = startX;
            foreach (idx; 0 .. cnt)
            {
                const cw = widths[idx];
                list.fillRoundedRect(cx, capY, cw, capH, 4.0f, c.mutedBackground);
                list.strokeRoundedRect(cx, capY, cw, capH, 4.0f, c.controlBorder, 1.0f);
                const tw = measureText(parts[idx], capFs, false, fam);
                const tx = cx + (cw - tw) * 0.5f;
                const ty = capY + capH * 0.5f + capFs * 0.35f;
                list.textRun(tx, ty, capFs, false, parts[idx], c.tertiaryLabel, fam);
                cx += cw + capGap;
            }
            trailingComboReserve = totalW + 10.0f;
        }
    }

    const innerX = n.x + n.padX + 6 + leadingInset;
    const innerY = n.y + n.padY + 2;
    const innerW = max(4.0f, n.w - n.padX * 2 - 12 - leadingInset - trailingComboReserve);
    const innerH = max(4.0f, n.h - n.padY * 2 - 4);
    const clipX = leadingInset > 0 ? max(n.x + 2, innerX - 2) : (n.x + 2);
    const clipW = max(2.0f, (n.x + n.w - 2 - trailingComboReserve) - clipX);
    list.clipPush(clipX, n.y + 1, clipW, max(2.0f, n.h - 2));
    scope (exit)
        list.clipPop();

    auto shown = n.text.length ? n.text : n.placeholder;
    const ColorRgba fg = n.text.length
        ? (n.fillBackground ? contrastTextFor(bgCol) : c.label)
        : (n.fillBackground ? ColorRgba(contrastTextFor(bgCol).r, contrastTextFor(bgCol).g, contrastTextFor(bgCol).b, 130) : c.quaternaryLabel);
    const ColorRgba selCol = ColorRgba(c.focusRing.r, c.focusRing.g, c.focusRing.b, 78);

    if (n.multiline)
    {
        const lineH = n.fontSize * 1.35f;
        float ly = innerY + n.fontSize - sy;
        size_t start = 0;
        const raw = cast(const(char)[]) n.text;
        if (!raw.length && n.placeholder.length)
            list.textRun(innerX - sx, innerY + n.fontSize, n.fontSize, false, n.placeholder, fg, fam);

        size_t lineTopOffset = 0;
        const size_t totalLen = raw.length;
        // Iterate lines of n.text (always render selection/caret against n.text, not placeholder)
        for (size_t i = 0; i <= totalLen; i++)
        {
            if (i == totalLen || raw[i] == '\n')
            {
                auto seg = raw[start .. i];
                if (seg.length && seg[$ - 1] == '\r')
                    seg = seg[0 .. $ - 1];
                const lineBottom = ly + lineH * 0.35f;
                const lineTop = ly - n.fontSize * 0.95f;
                if (lineBottom >= n.y && lineTop <= n.y + n.h)
                {
                    if (selHi > selLo && cast(int) i >= selLo && cast(int) start <= selHi)
                    {
                        const a = max(0, selLo - cast(int) start);
                        const b = min(cast(int) seg.length, selHi - cast(int) start);
                        if (b > a)
                        {
                            const rx0 = innerX - sx + measureText(seg[0 .. a], n.fontSize, n.bold, fam);
                            const rx1 = innerX - sx + measureText(seg[0 .. b], n.fontSize, n.bold, fam);
                            list.fillRect(rx0, lineTop, max(2.0f, rx1 - rx0), lineH, selCol);
                        }
                    }
                    if (seg.length)
                        list.textRun(innerX - sx, ly, n.fontSize, n.bold, seg, fg, fam);
                    if (showCaret && caretByte >= cast(int) start && caretByte <= cast(int) i)
                    {
                        const localCaret = min(cast(size_t)(caretByte - start), seg.length);
                        const cx = innerX - sx + measureText(seg[0 .. localCaret], n.fontSize, n.bold, fam);
                        paintCaret(list, cx, lineTop + 1, n.fontSize * 1.15f, effCaret, bgCol, c.focusRing);
                    }
                }
                ly += lineH;
                start = i + 1;
                lineTopOffset = start;
            }
        }
        return;
    }

    const baseY = n.y + n.h * 0.5f + n.fontSize * 0.35f;
    const caretTop = n.y + (n.h - n.fontSize * 1.15f) * 0.5f;
    if (n.text.length && selHi > selLo)
    {
        const a = max(0, min(cast(int) n.text.length, selLo));
        const b = max(0, min(cast(int) n.text.length, selHi));
        if (b > a)
        {
            const rx0 = innerX - sx + measureText(n.text[0 .. a], n.fontSize, n.bold, fam);
            const rx1 = innerX - sx + measureText(n.text[0 .. b], n.fontSize, n.bold, fam);
            list.fillRect(rx0, caretTop, max(2.0f, rx1 - rx0), n.fontSize * 1.2f, selCol);
        }
    }
    if (shown.length)
        list.textRun(innerX - sx, baseY, n.fontSize, n.bold, shown, fg, fam);
    if (showCaret)
    {
        const cPos = caretByte >= 0 ? min(cast(size_t) caretByte, n.text.length) : n.text.length;
        const cx = innerX - sx + measureText(n.text[0 .. cPos], n.fontSize, n.bold, fam);
        paintCaret(list, cx, caretTop, n.fontSize * 1.15f, effCaret, bgCol, c.focusRing);
    }
}

unittest
{
    import dew.layout : layoutTree;

    UiBuilder ui;
    ThemePaintHints hints;
    beginUi(ui);
    beginPaintHints(hints);
    scope (exit)
    {
        endPaintHints();
        endUi();
    }

    auto box = Container().width(120).height(32);
    hintSurface(box, SurfaceRole.tabActive, false, 6f);
    hintBorders(box, [
        BorderLayer.solid(ColorRgba.rgb(40, 40, 48), 1f, 0f),
        BorderLayer.gradient(ColorRgba.rgba(255, 255, 255, 96), ColorRgba.rgba(255, 255, 255, 0), 1f, 90f, 1f),
    ]);
    hintOutline(box, OutlineStyle.solid(ColorRgba.rgb(59, 130, 246), 1.5f, 2f));
    layoutTree(ui.store, box.id, 120, 32);

    DisplayList list;
    paintThemedTree(ui.store, box.id, list, Theme.dark().tokens, hints);

    size_t gradStrokes;
    bool foundOutset;
    foreach (ref cmd; list.cmds)
    {
        if (cmd.op == DrawOp.StrokeRect && cmd.hasGradient)
            gradStrokes++;
        if (cmd.op == DrawOp.StrokeRect && cmd.x == -2f && cmd.w == 124f)
            foundOutset = true;
    }
    assert(gradStrokes == 1);
    assert(foundOutset);

    // windowCloseHover paints red background and white icon stroke on hover even with custom alpha 0
    auto closeBox = HStack(Icon(&iconWinClose, 14).width(14).height(14)).width(30).height(30);
    hintSurface(closeBox, SurfaceRole.windowCloseHover, false, 8f);
    hintHoverAlpha(closeBox, 0.0f);
    layoutTree(ui.store, closeBox.id, 30, 30);

    DisplayList hoverList;
    paintThemedTree(ui.store, closeBox.id, hoverList, Theme.light().tokens, hints,
        PaintInteractionState(NodeId.init, closeBox.id, NodeId.init));
    bool sawRedBg = false;
    foreach (ref cmd; hoverList.cmds)
    {
        if (cmd.op == DrawOp.FillRoundedRect && cmd.color.r >= 200 && cmd.color.g <= 60 && cmd.color.b <= 60 && cmd.color.a == 255)
            sawRedBg = true;
    }
    assert(sawRedBg);

    // Without custom alpha override, windowCloseHover must NOT paint red at rest or when dragged off while pressed
    auto restClose = HStack(Icon(&iconWinClose, 14).width(14).height(14)).width(30).height(30);
    hintSurface(restClose, SurfaceRole.windowCloseHover, false, 8f);
    layoutTree(ui.store, restClose.id, 30, 30);

    bool hasRed(ref DisplayList dl)
    {
        foreach (ref cmd; dl.cmds)
            if (cmd.op == DrawOp.FillRoundedRect && cmd.color.r >= 180 && cmd.color.g <= 60 && cmd.color.b <= 60 && cmd.color.a > 0)
                return true;
        return false;
    }

    DisplayList restList;
    paintThemedTree(ui.store, restClose.id, restList, Theme.light().tokens, hints, PaintInteractionState.init);
    assert(!hasRed(restList));

    DisplayList draggedOffList;
    paintThemedTree(ui.store, restClose.id, draggedOffList, Theme.light().tokens, hints,
        PaintInteractionState(NodeId.init, NodeId.init, restClose.id));
    assert(!hasRed(draggedOffList));

    DisplayList pressedHoveredList;
    paintThemedTree(ui.store, restClose.id, pressedHoveredList, Theme.light().tokens, hints,
        PaintInteractionState(NodeId.init, restClose.id, restClose.id));
    assert(hasRed(pressedHoveredList));

    // Default Overflow.auto_ clips overflowing single-line Text, while Overflow.visible opts out
    auto autoTxt = Text("This single-line label is much wider than its container box").fontSize(13).width(80).height(20);
    layoutTree(ui.store, autoTxt.id, 80, 20);
    DisplayList autoList;
    paintThemedTree(ui.store, autoTxt.id, autoList, Theme.light().tokens, hints);
    bool autoClippedPush = false, autoClippedPop = false;
    foreach (ref cmd; autoList.cmds)
    {
        if (cmd.op == DrawOp.ClipPush) autoClippedPush = true;
        if (cmd.op == DrawOp.ClipPop) autoClippedPop = true;
    }
    assert(autoClippedPush && autoClippedPop);

    auto visTxt = Text("This single-line label is much wider than its container box")
        .fontSize(13).width(80).height(20).overflow(Overflow.visible);
    layoutTree(ui.store, visTxt.id, 80, 20);
    DisplayList visList;
    paintThemedTree(ui.store, visTxt.id, visList, Theme.light().tokens, hints);
    bool visClipped = false;
    foreach (ref cmd; visList.cmds)
        if (cmd.op == DrawOp.ClipPush) visClipped = true;
    assert(!visClipped);

    // Regression: bold-on-select must NOT toggle text weight across core selectable controls.
    import dui.controls.button : StyledButton;
    import dui.controls.select : Chip, CompoundModeToggle, ModeOption, ModeThroggle, SegmentItem, SelectBox;
    import dui.controls.toggle : RadioButton;
    import dui.state : State;

    void assertNoBoldText(ref DisplayList dl, string label)
    {
        foreach (ref cmd; dl.cmds)
            if (cmd.op == DrawOp.TextRun && cmd.text.length)
                assert(!cmd.bold, "Unexpected bold text on selected " ~ label ~ ": " ~ cmd.text.idup);
    }

    UiBuilder sbUi;
    ThemePaintHints sbHints;
    beginUi(sbUi);
    beginPaintHints(sbHints);
    auto bSel = StyledButton("Tab", ButtonVariant.bordered, null, false, true);
    auto cSel = Chip("Filter", true);
    auto mSel = CompoundModeToggle("cmp-t", [SegmentItem("One"), SegmentItem("Two")], 1, null);
    auto tSel = ModeThroggle("thr-t", [ModeOption("A"), ModeOption("B")], 1, null);
    auto rSel = RadioButton("Choice", true);
    State!bool openSt = State!bool(true);
    auto sSel = SelectBox(["Alpha", "Beta"], 1, openSt, null);
    auto rootCol = VStack(bSel, cSel, mSel, tSel, rSel, sSel).width(320).alignItems(AlignItems.Start);
    layoutTree(sbUi.store, rootCol.id, 320, 400);
    endPaintHints();
    endUi();

    DisplayList selDl;
    paintThemedTree(sbUi.store, rootCol.id, selDl, Theme.light().tokens, sbHints);
    assertNoBoldText(selDl, "selectable controls");
}

unittest
{
    import dew.layout : layoutTree;
    import dui.controls.button : StyledButton;

    const magenta = ColorRgba.rgb(224, 36, 154);
    auto tokens = applyChromaAccent(Theme.dark().tokens,
        ChromaAccent(true, magenta, ChromaTarget.chromeOutline, 0.85f));
    const buttonBorder = chromaButtonBorder(tokens.colors.controlBorder, tokens.chroma);
    assert(buttonBorder != tokens.colors.controlBorder);

    UiBuilder ui;
    ThemePaintHints hints;
    beginUi(ui);
    beginPaintHints(hints);
    auto btn = StyledButton("Save", ButtonVariant.bordered);
    auto field = TextField("abc").width(120).height(28);
    auto card = Container().width(140).height(48);
    hintSurface(card, SurfaceRole.card, true);
    auto root = VStack(btn, field, card).width(180).alignItems(AlignItems.Start);
    layoutTree(ui.store, root.id, 180, 160);
    endPaintHints();
    endUi();

    DisplayList list;
    paintThemedTree(ui.store, root.id, list, tokens, hints);

    bool sawButtonBorder;
    bool sawFieldBorder;
    bool sawCardBorder;
    bool sawTintedFieldOrCard;
    foreach (ref cmd; list.cmds)
    {
        if (cmd.op != DrawOp.StrokeRect)
            continue;
        if (cmd.color == buttonBorder)
            sawButtonBorder = true;
        if (cmd.color == tokens.colors.controlBorder)
            sawFieldBorder = true;
        if (cmd.color == tokens.colors.cardBorder)
            sawCardBorder = true;
        if (cmd.color == buttonBorder && (cmd.w == 120f || cmd.w == 140f))
            sawTintedFieldOrCard = true;
    }
    assert(sawButtonBorder);
    assert(sawFieldBorder);
    assert(sawCardBorder);
    assert(!sawTintedFieldOrCard);
}

unittest
{
    import dew.layout : layoutTree;

    UiBuilder ui;
    ThemePaintHints hints;
    beginUi(ui);
    beginPaintHints(hints);
    scope (exit)
    {
        endPaintHints();
        endUi();
    }

    auto left = Container().width(38).height(38);
    hintSurface(left, SurfaceRole.listRowSelected, false, 8f);
    auto under = Container().width(38).height(38);
    hintSurface(under, SurfaceRole.listRowSelected, false, 8f);
    hintSelectionMarkUnder(under, true);
    auto root = HStack(left, under).spacing(8);
    layoutTree(ui.store, root.id, 90, 38);

    DisplayList list;
    paintThemedTree(ui.store, root.id, list, Theme.dark().tokens, hints);

    bool sawLeftPill;
    bool sawUnderMark;
    foreach (ref cmd; list.cmds)
    {
        if (cmd.op != DrawOp.FillRoundedRect)
            continue;
        if (cmd.w == 3f && cmd.h >= 20f && cmd.x < 10f)
            sawLeftPill = true;
        if (cmd.h == 3f && cmd.w >= 10f && cmd.w <= 18f && cmd.x > 40f && cmd.y > 28f)
            sawUnderMark = true;
    }
    assert(sawLeftPill);
    assert(sawUnderMark);
}

unittest
{
    import dew.backend.software : SoftwareBackend;

    const bg = ColorRgba.rgb(20, 20, 24);
    const accent = ColorRgba.rgb(234, 179, 8);
    Node card;
    card.x = 12;
    card.y = 12;
    card.w = 140;
    card.h = 56;

    ColorRgba sample(SoftwareBackend sw, int px, int py)
    {
        const size_t off = (cast(size_t) py * sw.width + cast(size_t) px) * 4;
        return ColorRgba(sw.pixels[off], sw.pixels[off + 1], sw.pixels[off + 2], sw.pixels[off + 3]);
    }

    void paintEdge(AccentEdge edge, SoftwareBackend sw)
    {
        DisplayList list;
        list.hasClearColor = true;
        list.clearColor = bg;
        emitContainedFlushAccent(list, card, 10f, 4f, edge, accent);
        sw.present(list, sw.width, sw.height);
    }

    auto sw = new SoftwareBackend(180, 90);
    paintEdge(AccentEdge.left, sw);
    const pLeftCorner = sample(sw, 12, 12);
    const pLeftSpill = sample(sw, 12, 15);
    const pLeftBar = sample(sw, 13, 40);
    assert(pLeftCorner.r == bg.r && pLeftCorner.g == bg.g && pLeftCorner.b == bg.b,
        "left accent must stay inside the rounded top-left corner without a rounded clip");
    assert(pLeftSpill.r == bg.r && pLeftSpill.g == bg.g && pLeftSpill.b == bg.b,
        "left accent must not paint the square corner outside the card");
    assert(pLeftBar.r == accent.r && pLeftBar.g == accent.g && pLeftBar.b == accent.b,
        "left accent must still paint the inner card edge");

    paintEdge(AccentEdge.right, sw);
    assert(sample(sw, 151, 12).r == bg.r, "right accent must stay inside the rounded top-right corner");
    assert(sample(sw, 150, 40).r == accent.r, "right accent must paint the inner card edge");

    paintEdge(AccentEdge.top, sw);
    assert(sample(sw, 12, 12).r == bg.r, "top accent must stay inside the rounded top-left corner");
    assert(sample(sw, 80, 13).g == accent.g, "top accent must paint the inner card edge");

    paintEdge(AccentEdge.bottom, sw);
    assert(sample(sw, 12, 67).r == bg.r, "bottom accent must stay inside the rounded bottom-left corner");
    assert(sample(sw, 80, 66).g == accent.g, "bottom accent must paint the inner card edge");
}
