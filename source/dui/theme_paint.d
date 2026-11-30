/// Token-aware paint pass with per-node `ThemePaintHints` and hover/pressed/focus states.
module dui.theme_paint;

import dew;
import dui.theme;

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
}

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
    bool border;
    float radiusOverride = -1;
}

/// Live pointer/focus state for painting hover, pressed, and focus rings.
struct PaintInteractionState
{
    NodeId focused;
    NodeId hovered;
    NodeId pressed;
}

/// Per-frame table of node paint hints; cleared on each rebuild.
struct ThemePaintHints
{
    NodePaintHint[] hints;

    void clear() @safe nothrow
    {
        hints.length = 0;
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
    return w;
}

void paintThemedTree(ref NodeStore store, NodeId root, ref DisplayList list,
    const ref ThemeTokens tokens, const ref ThemePaintHints hints,
    PaintInteractionState interaction = PaintInteractionState.init) @safe
{
    if (!root.valid)
        return;
    paintThemedNode(store, root, list, tokens, hints, interaction);
}

private void paintFocusRing(ref DisplayList list, ref Node n, const ref ThemeColors c) @safe nothrow
{
    list.strokeRect(n.x - 1.5f, n.y - 1.5f, n.w + 3f, n.h + 3f, c.focusRing);
}

private void paintSurfaceRole(ref DisplayList list, ref Node n, const ref NodePaintHint h,
    const ref ThemeTokens tokens, bool hovered, bool pressed) @safe nothrow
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
        break;
    case SurfaceRole.card:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, h.radiusOverride >= 0 ? h.radiusOverride : m.radiusGroup, c.cardBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.cardBorder);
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
        list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusGroup, c.popoverBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.cardBorder);
        break;
    case SurfaceRole.muted:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.mutedBackground);
        if (h.border)
            list.strokeRect(n.x, n.y, n.w, n.h, c.controlBorder);
        break;
    case SurfaceRole.badge:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.mutedBackground);
        break;
    case SurfaceRole.badgeAccent:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.accent);
        break;
    case SurfaceRole.badgeDestructive:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.destructive);
        break;
    case SurfaceRole.badgeOutline:
        list.strokeRect(n.x, n.y, n.w, n.h, c.controlBorder);
        break;
    case SurfaceRole.listRow:
        if (pressed)
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.pressedBackground);
        else if (hovered)
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.hoverBackground);
        break;
    case SurfaceRole.listRowSelected:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.selectedContentBackground);
        break;
    case SurfaceRole.tabActive:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.controlBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.controlBorder);
        break;
    case SurfaceRole.tabInactive:
        if (hovered)
            list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.hoverBackground);
        break;
    case SurfaceRole.divider:
        list.fillRect(n.x, n.y, n.w, n.h, c.separator);
        break;
    case SurfaceRole.progressTrack:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, r, c.mutedBackground);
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
        list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusSheet, c.cardBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.cardBorder);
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
        list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusGroup, c.mutedBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.focusRing);
        break;
    case SurfaceRole.alertSuccess:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusGroup, c.mutedBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.success);
        break;
    case SurfaceRole.alertWarning:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusGroup, c.mutedBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.warning);
        break;
    case SurfaceRole.alertDestructive:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusGroup, c.mutedBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.destructive);
        break;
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
    case LabelStyle.headline:
    case LabelStyle.body:
        return c.label;
    case LabelStyle.secondary:
        return c.secondaryLabel;
    case LabelStyle.tertiary:
    case LabelStyle.caption:
        return c.tertiaryLabel;
    }
}

private void paintButtonNode(ref DisplayList list, ref Node n, const ref NodePaintHint h,
    const ref ThemeTokens tokens, bool focused, bool hovered, bool pressed) @safe nothrow
{
    const c = tokens.colors;
    const m = tokens.metrics;
    const variant = h.hasButtonVariant ? h.buttonVariant : ButtonVariant.accent;
    const radius = h.radiusOverride >= 0 ? h.radiusOverride : m.radiusControl;

    if (h.disabled)
    {
        if (variant != ButtonVariant.plain)
        {
            list.fillRoundedRect(n.x, n.y, n.w, n.h, radius, c.disabledBackground);
            list.strokeRect(n.x, n.y, n.w, n.h, c.controlBorder);
        }
        list.textRun(n.x + n.padding + 8, n.y + n.h * 0.5f + n.fontSize * 0.35f,
            n.fontSize, n.bold, n.text, c.disabledLabel);
        return;
    }

    ColorRgba bg;
    ColorRgba borderCol;
    ColorRgba fg;
    bool drawBg = true;
    bool drawBorder = false;

    final switch (variant)
    {
    case ButtonVariant.accent:
        bg = pressed ? c.accentPressed : (hovered ? lerpColor(c.accent, c.accentPressed, 0.35f) : c.accent);
        borderCol = c.accentPressed;
        fg = c.onAccent;
        drawBorder = true;
        break;
    case ButtonVariant.secondary:
        bg = pressed ? c.pressedBackground : (hovered ? c.hoverBackground : c.mutedBackground);
        borderCol = c.controlBorder;
        fg = c.label;
        drawBorder = true;
        break;
    case ButtonVariant.destructive:
        bg = pressed ? lerpColor(c.destructive, ColorRgba.rgb(0, 0, 0), 0.2f)
            : (hovered ? lerpColor(c.destructive, ColorRgba.rgb(0, 0, 0), 0.1f) : c.destructive);
        borderCol = c.destructive;
        fg = c.onDestructive;
        drawBorder = true;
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
            : (pressed ? c.pressedBackground : (hovered ? c.hoverBackground : c.controlBackground));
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
    }

    if (drawBg)
        list.fillRoundedRect(n.x, n.y, n.w, n.h, radius, bg);
    if (drawBorder)
        list.strokeRect(n.x, n.y, n.w, n.h, borderCol);
    if (focused)
        paintFocusRing(list, n, c);

    const bool boldText = variant == ButtonVariant.accent || variant == ButtonVariant.destructive || h.selected || n.bold;
    list.textRun(n.x + n.padding + 8, n.y + n.h * 0.5f + n.fontSize * 0.35f,
        n.fontSize, boldText, n.text, fg);
}

private void paintThemedNode(ref NodeStore store, NodeId id, ref DisplayList list,
    const ref ThemeTokens tokens, const ref ThemePaintHints hints,
    PaintInteractionState interaction) @safe
{
    ref Node n = store[id];
    const h = hints.lookup(id);
    const bool focused = interaction.focused.valid && interaction.focused.index == id.index;
    const bool hovered = interaction.hovered.valid && interaction.hovered.index == id.index;
    const bool pressed = interaction.pressed.valid && interaction.pressed.index == id.index;

    const clip = n.clipContent || n.kind == NodeKind.ScrollView;
    if (clip)
        list.clipPush(n.x, n.y, n.w, n.h);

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
        paintSurfaceRole(list, n, h, tokens, hovered, pressed);
        if (focused && n.focusable)
            paintFocusRing(list, n, c);
        break;
    case NodeKind.Canvas:
        list.fillRect(n.x, n.y, n.w, n.h,
            n.fillBackground ? n.bgColor : c.controlBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, c.controlBorder);
        break;
    case NodeKind.MeshView:
        if (n.meshPixels.length && n.meshSrcW && n.meshSrcH)
            list.imageBlit(n.x, n.y, n.w, n.h, n.meshSrcW, n.meshSrcH, n.meshPixels);
        else
            list.fillRect(n.x, n.y, n.w, n.h, c.groupedBackground);
        break;
    case NodeKind.Text:
        ColorRgba col = h.hasLabelStyle ? labelColorFor(h.labelStyle, c) : c.label;
        if (h.disabled)
            col = c.disabledLabel;
        else if (h.surfaceRole == SurfaceRole.badgeAccent || h.surfaceRole == SurfaceRole.tooltip)
            col = c.onAccent;
        else if (h.surfaceRole == SurfaceRole.badgeDestructive)
            col = c.onDestructive;
        list.textRun(n.x + n.padding, n.y + n.padding + n.fontSize,
            n.fontSize, n.bold, n.text, col);
        break;
    case NodeKind.Button:
        paintButtonNode(list, n, h, tokens, focused, hovered, pressed);
        break;
    case NodeKind.TextField:
        list.fillRoundedRect(n.x, n.y, n.w, n.h, m.radiusControl,
            n.fillBackground ? n.bgColor : c.textFieldBackground);
        list.strokeRect(n.x, n.y, n.w, n.h, focused ? c.focusRing : c.controlBorder);
        if (focused)
            paintFocusRing(list, n, c);
        auto shown = n.text.length ? n.text : n.placeholder;
        auto tcol = n.text.length ? c.label : c.quaternaryLabel;
        if (n.multiline)
        {
            const lineH = n.fontSize * 1.35f;
            float ly = n.y + n.padding + n.fontSize;
            size_t start = 0;
            foreach (i, ch; shown)
            {
                if (ch == '\n')
                {
                    list.textRun(n.x + n.padding + 6, ly, n.fontSize, n.bold, shown[start .. i], tcol);
                    ly += lineH;
                    start = i + 1;
                }
            }
            list.textRun(n.x + n.padding + 6, ly, n.fontSize, n.bold, shown[start .. $], tcol);
        }
        else
        {
            list.textRun(n.x + n.padding + 6, n.y + n.h * 0.5f + n.fontSize * 0.35f,
                n.fontSize, n.bold, shown, tcol);
        }
        break;
    case NodeKind.CheckBox:
        paintCheckBox(list, n, c, focused);
        break;
    }

    for (auto ch = n.firstChild; ch.valid; ch = store[ch].nextSibling)
        paintThemedNode(store, ch, list, tokens, hints, interaction);

    if (clip)
        list.clipPop();
}

private void paintCheckBox(ref DisplayList list, ref Node n, const ref ThemeColors c, bool focused) @safe nothrow
{
    const box = n.fontSize;
    const bx = n.x + n.padding;
    const by = n.y + (n.h - box) * 0.5f;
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
    list.textRun(n.x + n.padding + box + 6, n.y + n.h * 0.5f + n.fontSize * 0.35f,
        n.fontSize, false, n.text, c.label);
}