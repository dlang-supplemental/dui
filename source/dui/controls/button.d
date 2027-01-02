/// Clickable triggers: buttons, icon buttons, hyperlinks, click rows, record/theme toggles, split & dropdown buttons.
module dui.controls.button;

import dew;
import dew.layout : measureText;
import dui.anim : AnimationRegistry, IconMotionKind;
import dui.display.text : AnimatedVectorIcon, Label, VectorIcon;
import dui.icons_lucide;
import dui.layout.stack : Separator;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max;
import std.math : ceil;

/// Shared base defaults applied to every button control so spacing, cursor, focus, and touch propagate uniformly.
Widget applyButtonBase(Widget w, bool disabled = false, float vMargin = 4f) @safe @nogc nothrow
{
    w = w.marginTop(vMargin).marginBottom(vMargin).focusable(!disabled).touchFriendly(!disabled);
    if (!disabled)
        w = w.cursor(CursorShape.Pointer);
    return w;
}

/// Button with explicit `ButtonVariant` (`accent`, `secondary`, `destructive`, `plain`, `bordered`, `segmented`, `link`).
Widget StyledButton(const(char)[] label, ButtonVariant variant = ButtonVariant.accent,
    ClickHandler onClick = null, bool disabled = false, bool selected = false) @safe
{
    const isBold = variant == ButtonVariant.accent || variant == ButtonVariant.destructive;
    // Match dew's Button auto-width contract (`text + padX*2 + 16`) using max(regular, bold)
    // so variant changes between plain/bordered/secondary/accent never jitter neighbors.
    const float textW = max(measureText(label, 13, false), measureText(label, 13, true));
    const minW = ceil(textW) + 24 + 16;
    auto w = Button(label)
        .fontSize(13)
        .bold(isBold)
        .paddingXY(12, 6)
        .height(32)
        .width(minW)
        .minWidth(minW);
    w = applyButtonBase(w, disabled);
    if (!disabled && onClick !is null)
        w = w.onClick(onClick);
    return hintButton(w, variant, disabled, selected);
}

/// Compact square icon/glyph button (toolbar, close, overflow actions).
Widget IconButton(const(char)[] glyph, ClickHandler onClick = null,
    ButtonVariant variant = ButtonVariant.plain, bool disabled = false,
    const(char)[] tooltip = null) @safe
{
    auto w = StyledButton(glyph, variant, onClick, disabled)
        .width(28)
        .minWidth(28)
        .height(28)
        .padding(4);
    w = hintCenteredText(w, true);
    return tooltip.length ? hintTooltip(w, tooltip) : w;
}

/// Clickable square vector icon button with theme-aware hover/pressed surface and optional icon motion.
Widget VectorIconButton(const(IconGlyph)* glyph, ClickHandler onClick = null,
    ButtonVariant variant = ButtonVariant.plain, bool disabled = false,
    float boxSize = 30, float iconSz = 16, SurfaceRole hoverRole = SurfaceRole.listRow,
    const(char)[] tooltip = null,
    IconMotionKind iconMotion = IconMotionKind.none,
    AnimationRegistry* anims = null,
    string motionKey = null) @trusted
{
    const pad = (boxSize - iconSz) * 0.5f;
    auto ic = (iconMotion != IconMotionKind.none && anims !is null && motionKey.length)
        ? AnimatedVectorIcon(glyph, iconMotion, anims, motionKey, iconSz)
        : Icon(glyph, iconSz).width(iconSz).height(iconSz);
    if (disabled)
        hintButton(ic, variant, true);
    auto box = HStack(ic)
        .width(boxSize)
        .height(boxSize)
        .padding(pad > 0 ? pad : 0)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center);
    ClickHandler effClick = onClick;
    if (!disabled && iconMotion != IconMotionKind.none && iconMotion != IconMotionKind.spinContinuous
        && anims !is null && motionKey.length)
    {
        auto aPtr = anims;
        auto mKey = motionKey;
        auto mKind = iconMotion;
        effClick = () @trusted {
            aPtr.triggerIconMotion(mKey, mKind);
            if (onClick !is null)
                onClick();
        };
    }
    if (!disabled)
    {
        box = applyButtonBase(box, false, 2f);
        if (effClick !is null)
            box = box.onClick(effClick);
    }
    else
    {
        box = applyButtonBase(box, true, 2f);
    }
    SurfaceRole role = hoverRole;
    if (variant == ButtonVariant.accent)
        role = SurfaceRole.badgeAccent;
    else if (variant == ButtonVariant.bordered || variant == ButtonVariant.secondary)
        box = hintSurface(box, role == SurfaceRole.listRow ? SurfaceRole.controlButton : role, true, 6);
    else
        box = hintSurface(box, role, false, 6);
    return tooltip.length ? hintTooltip(box, tooltip) : box;
}

/// Clickable button pairing a vector icon and a text label (harmonized with `StyledButton` height/contrast).
Widget IconLabelButton(const(IconGlyph)* glyph, const(char)[] label, ClickHandler onClick = null,
    ButtonVariant variant = ButtonVariant.plain, bool disabled = false, float iconSz = 14,
    IconMotionKind iconMotion = IconMotionKind.none,
    AnimationRegistry* anims = null,
    string motionKey = null) @trusted
{
    auto lbl = Label(label, LabelStyle.body);
    if (variant == ButtonVariant.accent)
        lbl = hintSurface(lbl, SurfaceRole.badgeAccent);
    auto ic = (iconMotion != IconMotionKind.none && anims !is null && motionKey.length)
        ? AnimatedVectorIcon(glyph, iconMotion, anims, motionKey, iconSz)
        : Icon(glyph, iconSz).width(iconSz).height(iconSz);
    if (variant == ButtonVariant.accent)
        ic = hintSurface(ic, SurfaceRole.badgeAccent);
    // IconLabelButton renders non-bold LabelStyle.body; match exact label width with symmetric 10px padding.
    const minW = ceil(measureText(label, 13, false)) + iconSz + 6 + 20;
    auto row = HStack(ic, lbl)
        .spacing(6)
        .paddingXY(10, 5)
        .height(30)
        .width(minW)
        .minWidth(minW)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center);
    ClickHandler effClick = onClick;
    if (!disabled && iconMotion != IconMotionKind.none && iconMotion != IconMotionKind.spinContinuous
        && anims !is null && motionKey.length)
    {
        auto aPtr = anims;
        auto mKey = motionKey;
        auto mKind = iconMotion;
        effClick = () @trusted {
            aPtr.triggerIconMotion(mKey, mKind);
            if (onClick !is null)
                onClick();
        };
    }
    if (!disabled)
    {
        row = applyButtonBase(row, false, 2f);
        if (effClick !is null)
            row = row.onClick(effClick);
    }
    else
    {
        row = applyButtonBase(row, true, 2f);
    }
    SurfaceRole role = SurfaceRole.listRow;
    bool border = false;
    if (variant == ButtonVariant.accent)
        role = SurfaceRole.badgeAccent;
    else if (variant == ButtonVariant.bordered || variant == ButtonVariant.secondary)
    {
        role = SurfaceRole.controlButton;
        border = true;
    }
    return hintSurface(row, role, border, 6);
}

/// Circular modal close control: a Lucide X inside a filled circle.
/// Dialogs use this instead of a text `"X"` glyph.
Widget DialogCloseButton(ClickHandler onClick, float boxSize = 28f, float iconSz = 13f,
    const(char)[] tooltip = "Close") @safe
{
    const pad = (boxSize - iconSz) * 0.5f;
    auto ic = Icon(lucideX(), iconSz).width(iconSz).height(iconSz);
    auto box = HStack(ic)
        .width(boxSize)
        .height(boxSize)
        .padding(pad > 0 ? pad : 0)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center);
    box = applyButtonBase(box, false, 0f).margin(0);
    if (onClick !is null)
        box = box.onClick(onClick);
    auto w = hintSurface(box, SurfaceRole.controlButton, true, boxSize * 0.5f);
    return tooltip.length ? hintTooltip(w, tooltip) : w;
}

/// Soft rounded `X` close/hide button modeled after Google Antigravity (0.1s ease-out transparent -> red fade on hover).
Widget SoftCloseButton(ClickHandler onClick, AnimationRegistry* anims = null,
    bool hovered = false, float boxSize = 28f, float iconSz = 14f, string animKey = "soft-close",
    const(char)[] tooltip = "Close") @safe
{
    float alpha = hovered ? 1.0f : 0.0f;
    if (anims !is null)
    {
        anims.animateTo(animKey, hovered ? 1.0f : 0.0f, 100f, 0.0f);
        alpha = anims.get(animKey, alpha);
    }
    const pad = (boxSize - iconSz) * 0.5f;
    auto ic = Icon(lucideX(), iconSz).width(iconSz).height(iconSz);
    auto box = HStack(ic)
        .width(boxSize)
        .height(boxSize)
        .padding(pad > 0 ? pad : 0)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center);
    box = applyButtonBase(box, false, 0f).margin(0);
    if (onClick !is null)
        box = box.onClick(onClick);
    auto w = hintSurface(box, SurfaceRole.windowCloseHover, false, 8f);
    w = hintHoverAlpha(w, alpha);
    return tooltip.length ? hintTooltip(w, tooltip) : w;
}

/// Icon button whose border/background stays hidden until hovered or active (e.g. Pin button).
Widget GhostIconButton(const(IconGlyph)* glyph, ClickHandler onClick, bool active = false,
    float boxSize = 28f, float iconSz = 15f, const(char)[] tooltip = null) @safe
{
    const pad = (boxSize - iconSz) * 0.5f;
    auto ic = Icon(glyph, iconSz).width(iconSz).height(iconSz);
    auto box = HStack(ic)
        .width(boxSize)
        .height(boxSize)
        .padding(pad > 0 ? pad : 0)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center);
    box = applyButtonBase(box, false, 2f);
    if (onClick !is null)
        box = box.onClick(onClick);
    auto w = hintSurface(box, active ? SurfaceRole.listRowSelected : SurfaceRole.listRow, active, 6f);
    return tooltip.length ? hintTooltip(w, tooltip) : w;
}

/// Interactive text link. Hover underlines it. `alwaysAccent` keeps the link color and underline at rest.
Widget Hyperlink(const(char)[] label, ClickHandler onClick,
    LabelStyle style = LabelStyle.tertiary, bool alwaysAccent = false) @safe
{
    float size = 11;
    if (style == LabelStyle.body)
        size = 13;
    else if (style == LabelStyle.secondary)
        size = 12;
    else if (style == LabelStyle.caption)
        size = 10;
    auto w = Button(label)
        .fontSize(size)
        .bold(alwaysAccent)
        .paddingXY(2, 2)
        .height(22)
        .minWidth(ceil(max(measureText(label, size, false), measureText(label, size, true))) + 4 + 16);
    w = applyButtonBase(w, false, 2f);
    if (onClick !is null)
        w = w.onClick(onClick);
    return hintButton(w, ButtonVariant.link, false, alwaysAccent);
}

/// Icon-only light/dark theme switcher button using shared Lucide sun/moon glyphs.
/// Shows sun in dark mode (switch to light) and moon in light mode (switch to dark).
Widget ThemeToggleButton(bool isDark, ClickHandler onToggle,
    ButtonVariant variant = ButtonVariant.plain, float boxSize = 30f,
    float iconSz = 16f, const(char)[] tooltip = null) @safe
{
    const autoTip = tooltip.length ? tooltip : (isDark ? "Switch to light theme" : "Switch to dark theme");
    return VectorIconButton(isDark ? lucideSun() : lucideMoon(), onToggle, variant, false, boxSize,
        iconSz, SurfaceRole.listRow, autoTip);
}

/**
 * Circular crimson studio record button modeled on modern voice recorders:
 * outer subtle halo + filled red circle when idle; ring + rounded stop square when recording.
 */
Widget RecordButton(bool recording, ClickHandler onClick, float size = 44f) @safe
{
    const sz = size >= 28f ? size : 44f;
    const isRec = recording;

    auto w = Container()
        .width(sz)
        .height(sz);
    w = applyButtonBase(w, false, 4f);
    if (onClick !is null)
        w = w.onClick(onClick);

    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        const c = tokens.colors;
        const float cx = x + bw * 0.5f;
        const float cy = y + bh * 0.5f;
        const float r = max(8f, (bw < bh ? bw : bh) * 0.5f - 1f);

        // Outer tactile ring
        list.fillRoundedRect(cx - r, cy - r, r * 2f, r * 2f, r, c.controlBackground);
        list.strokeRect(cx - r, cy - r, r * 2f, r * 2f,
            isRec ? c.recordAccent : chromaButtonBorder(c.controlBorder, tokens.chroma),
            isRec ? 2f : 1.5f, r);

        if (isRec)
        {
            // Rounded stop square
            const float sq = r * 0.72f;
            list.fillRoundedRect(cx - sq * 0.5f, cy - sq * 0.5f, sq, sq, 4f, c.recordAccent);
        }
        else
        {
            // Filled crimson record circle
            const float ir = r * 0.62f;
            list.fillRoundedRect(cx - ir, cy - ir, ir * 2f, ir * 2f, ir, c.recordAccent);
        }
    });
}

/// Clickable list row with theme-aware hover/selected surface.
Widget ClickRow(Widget content, bool selected, ClickHandler onClick,
    float padX = 10f, float padY = 6f, float spacingPx = 8f, float radius = 6f) @trusted
{
    auto row = HStack(content)
        .paddingXY(padX, padY)
        .spacing(spacingPx)
        .alignItems(AlignItems.Center)
        .width(Length.percent(100))
        .focusable()
        .cursor(CursorShape.Pointer)
        .onClick(onClick);
    return hintSurface(row, selected ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, radius);
}

struct SplitMenuAction
{
    string label;
    const(IconGlyph)* icon;
    ClickHandler onClick;
    bool destructive;
    bool separator;
}

/// Primary icon+label button conjoined with a vertical `⋮` dropdown button sharing one crisp border.
Widget SplitButton(const(IconGlyph)* primaryIcon, const(char)[] primaryLabel,
    ClickHandler onPrimary, ClickHandler onOpenMenu,
    ButtonVariant variant = ButtonVariant.bordered, bool menuOpen = false) @safe
{
    auto leftKids = primaryIcon !is null
        ? [Icon(primaryIcon, 14).width(14).height(14), Label(primaryLabel, LabelStyle.secondary)]
        : [Label(primaryLabel, LabelStyle.secondary)];
    auto leftBtn = hintSurface(
        HStack(leftKids)
            .spacing(5)
            .paddingXY(9, 4)
            .height(26)
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(onPrimary),
        SurfaceRole.listRow, false, 4f);

    auto rightBtn = hintSurface(
        HStack(Icon(lucideEllipsisVertical(), 14).width(14).height(14))
            .paddingXY(6, 4)
            .height(26)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(onOpenMenu),
        menuOpen ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 4f);

    auto outerRole = variant == ButtonVariant.accent ? SurfaceRole.badgeAccent : SurfaceRole.tabActive;
    return hintSurface(
        HStack(leftBtn, Separator(true), rightBtn)
            .spacing(0)
            .padding(1)
            .height(28)
            .marginTop(4f)
            .marginBottom(4f)
            .alignItems(AlignItems.Center),
        outerRole, true, 6f);
}

/// Build a scrollable dropdown menu widget for `SplitMenuAction[]` (used inside `OverlayManager`).
Widget buildSplitDropdownMenu(SplitMenuAction[] items, void delegate() @safe onClose) @safe
{
    Widget[] rows;
    foreach (item; items)
    {
        if (item.separator)
        {
            rows ~= Separator(false);
            continue;
        }
        auto cb = makeDropdownItemHandler(item.onClick, onClose);
        if (item.icon !is null)
        {
            rows ~= hintSurface(
                HStack(
                    Icon(item.icon, 14).width(14).height(14),
                    Label(item.label, LabelStyle.secondary)
                )
                .spacing(8)
                .paddingXY(8, 6)
                .width(Length.percent(100))
                .height(28)
                .alignItems(AlignItems.Center)
                .focusable(true)
                .touchFriendly(true)
                .cursor(CursorShape.Pointer)
                .onClick(cb),
                SurfaceRole.listRow, false, 4f);
        }
        else
        {
            rows ~= StyledButton(item.label, item.destructive ? ButtonVariant.destructive : ButtonVariant.plain, cb)
                .width(Length.percent(100));
        }
    }
    return ScrollView(rows)
        .spacing(2)
        .padding(4)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

private ClickHandler makeDropdownItemHandler(ClickHandler act, void delegate() @safe onClose) @safe
{
    return () @safe {
        if (onClose !is null)
            onClose();
        if (act !is null)
            act();
    };
}

/// Compact dropdown trigger button with icon, label, chevron-down, guaranteed `minWidth`, and rect tracking.
Widget DropdownButton(const(IconGlyph)* icon, const(char)[] label, ClickHandler onOpen,
    ButtonVariant variant = ButtonVariant.accent,
    void delegate(float x, float y, float w, float h) @safe onRect = null,
    float iconSz = 13f) @safe
{
    const isAccent = variant == ButtonVariant.accent;
    auto lbl = Label(label, LabelStyle.secondary);
    auto chev = Icon(lucideChevronDown(), 12).width(12).height(12);
    if (isAccent)
    {
        lbl = hintSurface(lbl, SurfaceRole.badgeAccent);
        chev = hintSurface(chev, SurfaceRole.badgeAccent);
    }

    Widget[] kids;
    float minW = ceil(max(measureText(label, 12f, false), measureText(label, 12f, true))) + 12f + 5f + 20f + 8f;
    if (icon !is null)
    {
        auto ic = Icon(icon, iconSz).width(iconSz).height(iconSz);
        if (isAccent)
            ic = hintSurface(ic, SurfaceRole.badgeAccent);
        kids = [ic, lbl, chev];
        minW += iconSz + 5f;
    }
    else
    {
        kids = [lbl, chev];
    }

    auto row = HStack(kids)
        .spacing(5)
        .paddingXY(10, 5)
        .height(28)
        .minWidth(minW)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center)
        .focusable(true)
        .touchFriendly(true)
        .cursor(CursorShape.Pointer);
    if (onOpen !is null)
        row = row.onClick(onOpen);

    SurfaceRole role = SurfaceRole.tabActive;
    bool border = true;
    if (isAccent)
    {
        role = SurfaceRole.badgeAccent;
        border = false;
    }
    else if (variant == ButtonVariant.plain)
    {
        role = SurfaceRole.listRow;
        border = false;
    }
    auto surfaced = hintSurface(row.marginTop(4f).marginBottom(4f), role, border, 6f);
    if (onRect !is null)
    {
        return hintPostPaint(surfaced, (ref DisplayList, const ref ThemeTokens, float x, float y, float w, float h) @safe {
            onRect(x, y, w, h);
        });
    }
    return surfaced;
}

unittest
{
    import dew.layout : layoutTree;
    import std.math : abs;

    float buttonWidth(const(char)[] label, ButtonVariant variant, bool selected)
    {
        UiBuilder ui;
        ThemePaintHints hints;
        beginUi(ui);
        beginPaintHints(hints);
        scope (exit)
        {
            endPaintHints();
            endUi();
        }
        auto b = StyledButton(label, variant, null, false, selected);
        layoutTree(ui.store, b.id, 800, 40);
        return ui.store[b.id].w;
    }

    const bordered = buttonWidth("Puzzle Tile", ButtonVariant.bordered, false);
    const accent = buttonWidth("Puzzle Tile", ButtonVariant.accent, false);
    const secondary = buttonWidth("Secondary", ButtonVariant.secondary, false);
    const secondarySel = buttonWidth("Secondary", ButtonVariant.secondary, true);
    assert(abs(bordered - accent) < 0.01f);
    assert(abs(secondary - secondarySel) < 0.01f);

    UiBuilder ui;
    ThemePaintHints hints;
    beginUi(ui);
    beginPaintHints(hints);
    scope (exit)
    {
        endPaintHints();
        endUi();
    }
    auto link = Hyperlink("Docs", null);
    auto linkOn = Hyperlink("Docs", null, LabelStyle.tertiary, true);
    layoutTree(ui.store, link.id, 200, 30);
    const linkW = ui.store[link.id].w;
    layoutTree(ui.store, linkOn.id, 200, 30);
    assert(abs(linkW - ui.store[linkOn.id].w) < 0.01f);
}
