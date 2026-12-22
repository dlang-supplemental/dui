/// List boxes with distinct inner backgrounds, and the step-flow down arrow.
module dui.listbox;

import dew;
import dui.components : StyledButton;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max, min;

/// Inner background style for a list box of selectable items.
enum ListBoxStyle : ubyte
{
    /// Legacy look: same `SurfaceRole.card` surface as the surrounding card (can blend in).
    blend,
    /// Hard-coded colors chosen to match the light and dark themes.
    themeHardcoded,
    /// Derived at compile time from the theme tokens (CTFE).
    themeDerivedCompileTime,
    /// Derived at runtime by blending the container color toward the label color (transparency math).
    themeBlendedRuntime,
}

private ColorRgba opaque(ColorRgba c) @safe @nogc pure nothrow
{
    return ColorRgba(c.r, c.g, c.b, 255);
}

/// Source-over compositing of `top` (using its alpha) onto opaque `base`.
ColorRgba blendOver(ColorRgba base, ColorRgba top) @safe @nogc pure nothrow
{
    const a = top.a / 255f;
    ubyte ch(ubyte b, ubyte t)
    {
        const v = t * a + b * (1f - a);
        return cast(ubyte)(v + 0.5f);
    }
    return ColorRgba(ch(base.r, top.r), ch(base.g, top.g), ch(base.b, top.b), 255);
}

/// Hard-coded list-box inner colors matched to the theme palettes.
ColorRgba listBoxHardcodedColor(ThemeMode mode) @safe @nogc pure nothrow
{
    return mode == ThemeMode.dark ? ColorRgba.rgb(17, 17, 21) : ColorRgba.rgb(244, 244, 248);
}

/// Compile-time derivation: grouped background pushed slightly toward the window background.
template listBoxDerivedColor(ThemeMode mode)
{
    private ThemeTokens tokensAtCompileTime()
    {
        return mode == ThemeMode.dark ? Theme.dark().tokens : Theme.light().tokens;
    }
    enum ColorRgba listBoxDerivedColor = blendOver(tokensAtCompileTime().colors.groupedBackground,
        ColorRgba(tokensAtCompileTime().colors.windowBackground.r,
            tokensAtCompileTime().colors.windowBackground.g,
            tokensAtCompileTime().colors.windowBackground.b, 140));
}

/// Runtime derivation from the live theme tokens (tracks theme transitions).
ColorRgba listBoxRuntimeColor(const ref ThemeColors c) @safe @nogc pure nothrow
{
    return blendOver(c.cardBackground, ColorRgba(c.label.r, c.label.g, c.label.b, 16));
}

/// Resolve the inner background for `style`. `mode` selects the palette for the static styles.
ColorRgba listBoxInnerColor(ListBoxStyle style, ThemeMode mode, const ref ThemeColors c) @safe @nogc pure nothrow
{
    final switch (style)
    {
    case ListBoxStyle.blend:
        return c.cardBackground;
    case ListBoxStyle.themeHardcoded:
        return listBoxHardcodedColor(mode);
    case ListBoxStyle.themeDerivedCompileTime:
        return mode == ThemeMode.dark
            ? listBoxDerivedColor!(ThemeMode.dark)
            : listBoxDerivedColor!(ThemeMode.light);
    case ListBoxStyle.themeBlendedRuntime:
        return listBoxRuntimeColor(c);
    }
}

/// Selectable list box with an explicit inner style. Default keeps the legacy blended look.
Widget ListBox(const(char)[][] items, ref State!size_t selectedIndex,
    ListBoxStyle style = ListBoxStyle.blend, float rowHeight = 28) @trusted
{
    Widget[] rows;
    rows.reserve(items.length);
    auto ptr = &selectedIndex;
    foreach (idx, item; items)
    {
        const selected = selectedIndex.value == idx;
        rows ~= StyledButton(item, ButtonVariant.plain, makeListPick(ptr, idx), false, selected)
            .width(Length.percent(100))
            .height(rowHeight);
    }
    auto box = VStack(rows).spacing(2).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    if (style == ListBoxStyle.blend)
        return hintSurface(box, SurfaceRole.card, true);
    const st = style;
    box = hintCustomPaint(box, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        // Static styles need the palette; infer it from the window background luminance.
        const mode = tokens.colors.windowBackground.r < 128 ? ThemeMode.dark : ThemeMode.light;
        const r = tokens.metrics.radiusGroup;
        list.fillRoundedRect(x, y, w, h, r, listBoxInnerColor(st, mode, tokens.colors));
        list.strokeRect(x, y, w, h, tokens.colors.cardBorder, 1f, r);
    });
    return box;
}

/// Frame any content (icon rows, custom rows) in a list box with an explicit
/// inner style, so the list stands apart from the card that holds it.
/// Unlike `ListBox`, the caller builds the rows.
Widget ListBoxSurface(Widget content, ListBoxStyle style = ListBoxStyle.themeBlendedRuntime,
    float padding = 6, float radius = 8) @trusted
{
    auto box = VStack(content).padding(padding).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    if (style == ListBoxStyle.blend)
        return hintSurface(box, SurfaceRole.card, true, radius);
    const st = style;
    const rad = radius;
    box = hintCustomPaint(box, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        const mode = tokens.colors.windowBackground.r < 128 ? ThemeMode.dark : ThemeMode.light;
        list.fillRoundedRect(x, y, w, h, rad, listBoxInnerColor(st, mode, tokens.colors));
        list.strokeRect(x, y, w, h, tokens.colors.cardBorder, 1f, rad);
    });
    return box;
}


private ClickHandler makeListPick(State!size_t* ptr, size_t idx) @trusted
{
    return () @trusted { *ptr = idx; };
}

// ---------------------------------------------------------------------------
// Step flow down arrow (between stacked decision steps)
// ---------------------------------------------------------------------------

enum StepArrowAlign : ubyte
{
    /// Horizontally centered in the available width.
    centered,
    /// Left aligned with `leftPadding` inset.
    paddedLeft,
}

/// Bold down arrow between flow steps. Default height 26px (~2x a 13px text arrow), thick stroke.
Widget StepFlowArrow(StepArrowAlign align_ = StepArrowAlign.centered, float height = 26f,
    float leftPadding = 16f, float strokeWidth = 3f) @safe
{
    auto arrow = Container().width(Length.percent(100)).height(height);
    const al = align_;
    const lp = leftPadding;
    const sw = strokeWidth;
    arrow = hintCustomPaint(arrow, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        const col = tokens.colors.secondaryLabel;
        const aw = h * 0.62f; // arrow head width
        const cx = al == StepArrowAlign.centered ? x + w * 0.5f : x + lp + aw * 0.5f;
        const top = y + h * 0.12f;
        const bot = y + h * 0.88f;
        list.line(cx, top, cx, bot - aw * 0.25f, sw, col);
        list.pathBegin();
        list.pathMoveTo(cx - aw * 0.5f, bot - aw * 0.55f);
        list.pathLineTo(cx, bot);
        list.pathLineTo(cx + aw * 0.5f, bot - aw * 0.55f);
        list.pathStroke(sw, col);
    });
    return arrow;
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;
    // Compile-time derivation really happens at compile time.
    static assert(listBoxDerivedColor!(ThemeMode.dark).a == 255);
    static assert(listBoxDerivedColor!(ThemeMode.light) != listBoxDerivedColor!(ThemeMode.dark));
    auto light = Theme.light().tokens.colors;
    auto dark = Theme.dark().tokens.colors;
    // Each non-blend style differs from the card surface it sits in.
    foreach (st; [ListBoxStyle.themeHardcoded, ListBoxStyle.themeDerivedCompileTime, ListBoxStyle.themeBlendedRuntime])
    {
        assert(listBoxInnerColor(st, ThemeMode.dark, dark) != dark.cardBackground);
        assert(listBoxInnerColor(st, ThemeMode.light, light) != light.cardBackground);
    }
    // Blend math: 50% black over white ~ gray.
    const g = blendOver(ColorRgba.rgb(255, 255, 255), ColorRgba(0, 0, 0, 128));
    assert(g.r > 120 && g.r < 135);

    State!size_t sel = State!size_t(1);
    foreach (st; [ListBoxStyle.blend, ListBoxStyle.themeHardcoded, ListBoxStyle.themeDerivedCompileTime, ListBoxStyle.themeBlendedRuntime])
    {
        DuiApp app;
        const s = st;
        app.init((ref UiBuilder ui) => VStack(
            ListBox(["Windows", "Linux", "macOS"], sel, s),
            StepFlowArrow(),
            StepFlowArrow(StepArrowAlign.paddedLeft)
        ).spacing(4).padding(12).width(300), new SoftwareBackend(320, 300));
        app.theme.reset(ThemeMode.dark);
        app.frame();
        assert(app.dew.list.cmds.length > 0);
    }
}
