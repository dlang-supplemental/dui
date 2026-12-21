/// Clean solid-ui / desktop design tokens, light/dark themes, and color transitions.
module dui.theme;

import core.time : MonoTime;
import dew;
import dui.anim : easeOutCubic;
import dui.caret : CaretStyle;

enum ThemeMode
{
    light,
    dark,
}

/**
 * Semantic colors (solid-ui + desktop HIG names). Solid fills only — crisp borders,
 * neutral surfaces, subtle hover/pressed states, and accessible focus rings.
 */
struct ThemeColors
{
    ColorRgba windowBackground;
    ColorRgba controlBackground;
    ColorRgba groupedBackground;
    ColorRgba sidebarBackground;
    ColorRgba toolbarBackground;
    ColorRgba label;
    ColorRgba secondaryLabel;
    ColorRgba tertiaryLabel;
    ColorRgba quaternaryLabel;
    ColorRgba separator;
    ColorRgba accent;
    ColorRgba accentPressed;
    ColorRgba onAccent;
    ColorRgba controlBorder;
    ColorRgba focusRing;
    ColorRgba destructive;
    ColorRgba onDestructive;
    ColorRgba textFieldBackground;
    ColorRgba searchFieldBackground;
    ColorRgba selectedContentBackground;
    ColorRgba selectedText;
    ColorRgba checkboxStroke;
    ColorRgba checkboxFill;
    ColorRgba switchTrackOff;
    ColorRgba switchTrackOn;
    ColorRgba switchThumb;

    // Extended solid-ui / desktop semantic tokens
    ColorRgba cardBackground;
    ColorRgba cardBorder;
    ColorRgba popoverBackground;
    ColorRgba mutedBackground;
    ColorRgba hoverBackground;
    ColorRgba pressedBackground;
    ColorRgba disabledBackground;
    ColorRgba disabledLabel;
    ColorRgba success;
    ColorRgba warning;
    ColorRgba backdrop;
    ColorRgba link;
    ColorRgba highlightTint;
    ColorRgba meterTrackBackground;
    ColorRgba meterTrackBorder;
}

/// Clean desktop type scale + spacing (logical px).
struct ThemeMetrics
{
    float insetTight = 4;
    float insetCompact = 6;
    float insetStandard = 8;
    float insetComfortable = 12;
    float insetSection = 16;
    float insetWindow = 20;

    float controlHeight = 28;
    float toolbarHeight = 40;
    float titleBarHeight = 28;
    float rowHeight = 28;
    float sidebarWidth = 200;
    float splitDivider = 1;

    float radiusControl = 6;
    float radiusGroup = 8;
    float radiusSheet = 10;

    float fontLargeTitle = 24;
    float fontTitle1 = 20;
    float fontTitle2 = 16;
    float fontTitle3 = 14;
    float fontHeadline = 13;
    float fontBody = 13;
    float fontCallout = 12;
    float fontSubheadline = 11;
    float fontFootnote = 11;
    float fontCaption = 10;
}

struct ThemeTokens
{
    ThemeColors colors;
    ThemeMetrics metrics;
    CaretStyle caret;
}

struct Theme
{
    ThemeMode mode;
    ThemeTokens tokens;

    static Theme light() @safe @nogc pure nothrow
    {
        Theme t;
        t.mode = ThemeMode.light;
        t.tokens = lightTokens();
        return t;
    }

    static Theme dark() @safe @nogc pure nothrow
    {
        Theme t;
        t.mode = ThemeMode.dark;
        t.tokens = darkTokens();
        return t;
    }
}

/// Typography / emphasis for `Label` (explicit prop — not a cascade).
enum LabelStyle : ubyte
{
    largeTitle,
    title1,
    title2,
    title3,
    headline,
    body,
    secondary,
    tertiary,
    caption,
}

/// Push button roles (covers primary/accent, secondary, destructive, plain/transparent, bordered, segmented).
enum ButtonVariant : ubyte
{
    accent,
    secondary,
    destructive,
    plain,
    bordered,
    segmented,
    link,
}

ColorRgba lerpColor(ColorRgba a, ColorRgba b, float t) @safe @nogc pure nothrow
{
    if (t <= 0)
        return a;
    if (t >= 1)
        return b;
    ubyte lerpU(ubyte x, ubyte y)
    {
        return cast(ubyte)(x + (y - x) * t);
    }
    return ColorRgba(lerpU(a.r, b.r), lerpU(a.g, b.g), lerpU(a.b, b.b), lerpU(a.a, b.a));
}

ThemeColors lerpThemeColors(ThemeColors from, ThemeColors to, float t) @safe @nogc pure nothrow
{
    ThemeColors out_;
    out_.windowBackground = lerpColor(from.windowBackground, to.windowBackground, t);
    out_.controlBackground = lerpColor(from.controlBackground, to.controlBackground, t);
    out_.groupedBackground = lerpColor(from.groupedBackground, to.groupedBackground, t);
    out_.sidebarBackground = lerpColor(from.sidebarBackground, to.sidebarBackground, t);
    out_.toolbarBackground = lerpColor(from.toolbarBackground, to.toolbarBackground, t);
    out_.label = lerpColor(from.label, to.label, t);
    out_.secondaryLabel = lerpColor(from.secondaryLabel, to.secondaryLabel, t);
    out_.tertiaryLabel = lerpColor(from.tertiaryLabel, to.tertiaryLabel, t);
    out_.quaternaryLabel = lerpColor(from.quaternaryLabel, to.quaternaryLabel, t);
    out_.separator = lerpColor(from.separator, to.separator, t);
    out_.accent = lerpColor(from.accent, to.accent, t);
    out_.accentPressed = lerpColor(from.accentPressed, to.accentPressed, t);
    out_.onAccent = lerpColor(from.onAccent, to.onAccent, t);
    out_.controlBorder = lerpColor(from.controlBorder, to.controlBorder, t);
    out_.focusRing = lerpColor(from.focusRing, to.focusRing, t);
    out_.destructive = lerpColor(from.destructive, to.destructive, t);
    out_.onDestructive = lerpColor(from.onDestructive, to.onDestructive, t);
    out_.textFieldBackground = lerpColor(from.textFieldBackground, to.textFieldBackground, t);
    out_.searchFieldBackground = lerpColor(from.searchFieldBackground, to.searchFieldBackground, t);
    out_.selectedContentBackground = lerpColor(from.selectedContentBackground, to.selectedContentBackground, t);
    out_.selectedText = lerpColor(from.selectedText, to.selectedText, t);
    out_.checkboxStroke = lerpColor(from.checkboxStroke, to.checkboxStroke, t);
    out_.checkboxFill = lerpColor(from.checkboxFill, to.checkboxFill, t);
    out_.switchTrackOff = lerpColor(from.switchTrackOff, to.switchTrackOff, t);
    out_.switchTrackOn = lerpColor(from.switchTrackOn, to.switchTrackOn, t);
    out_.switchThumb = lerpColor(from.switchThumb, to.switchThumb, t);
    out_.cardBackground = lerpColor(from.cardBackground, to.cardBackground, t);
    out_.cardBorder = lerpColor(from.cardBorder, to.cardBorder, t);
    out_.popoverBackground = lerpColor(from.popoverBackground, to.popoverBackground, t);
    out_.mutedBackground = lerpColor(from.mutedBackground, to.mutedBackground, t);
    out_.hoverBackground = lerpColor(from.hoverBackground, to.hoverBackground, t);
    out_.pressedBackground = lerpColor(from.pressedBackground, to.pressedBackground, t);
    out_.disabledBackground = lerpColor(from.disabledBackground, to.disabledBackground, t);
    out_.disabledLabel = lerpColor(from.disabledLabel, to.disabledLabel, t);
    out_.success = lerpColor(from.success, to.success, t);
    out_.warning = lerpColor(from.warning, to.warning, t);
    out_.backdrop = lerpColor(from.backdrop, to.backdrop, t);
    out_.link = lerpColor(from.link, to.link, t);
    out_.highlightTint = lerpColor(from.highlightTint, to.highlightTint, t);
    out_.meterTrackBackground = lerpColor(from.meterTrackBackground, to.meterTrackBackground, t);
    out_.meterTrackBorder = lerpColor(from.meterTrackBorder, to.meterTrackBorder, t);
    return out_;
}

ThemeTokens lerpThemeTokens(ThemeTokens from, ThemeTokens to, float t) @safe @nogc pure nothrow
{
    ThemeTokens out_;
    out_.colors = lerpThemeColors(from.colors, to.colors, t);
    out_.metrics = to.metrics;
    out_.caret = to.caret;
    return out_;
}

struct ThemeController
{
    ThemeMode mode = ThemeMode.light;
    ThemeTokens current;
    bool animating;
    private ThemeTokens _from;
    private ThemeTokens _to;
    private float _progress;
    private float _durationMs = 225f;
    private MonoTime _startTime;
    private bool _hasWallClock;

    void reset(ThemeMode m = ThemeMode.light) @safe @nogc nothrow
    {
        mode = m;
        current = themeFor(m).tokens;
        animating = false;
        _progress = 1f;
        _hasWallClock = false;
    }

    void setMode(ThemeMode m, float durationMs = 225f) @safe @nogc nothrow
    {
        if (m == mode && !animating)
            return;
        _from = current;
        _to = themeFor(m).tokens;
        mode = m;
        _durationMs = durationMs > 0 ? durationMs : 225f;
        _progress = 0f;
        _startTime = MonoTime.currTime;
        _hasWallClock = true;
        animating = true;
    }

    /// Advance using wall-clock elapsed time since `setMode` (so transitions never stall at mid-grey).
    void tickWallClock() @safe @nogc nothrow
    {
        if (!animating)
            return;
        if (!_hasWallClock)
        {
            tick(16f);
            return;
        }
        const elapsedMs = cast(float)(MonoTime.currTime - _startTime).total!"usecs" / 1000.0f;
        _progress = _durationMs > 0 ? (elapsedMs / _durationMs) : 1.0f;
        if (_progress >= 1f)
        {
            _progress = 1f;
            animating = false;
            current = _to;
            return;
        }
        current = lerpThemeTokens(_from, _to, easeOutCubic(_progress));
    }

    void tick(float dtMs) @safe @nogc nothrow
    {
        if (!animating)
            return;
        _hasWallClock = false;
        _progress += dtMs / _durationMs;
        if (_progress >= 1f)
        {
            _progress = 1f;
            animating = false;
            current = _to;
            return;
        }
        current = lerpThemeTokens(_from, _to, easeOutCubic(_progress));
    }

    private static Theme themeFor(ThemeMode m) @safe @nogc pure nothrow
    {
        return m == ThemeMode.dark ? Theme.dark() : Theme.light();
    }
}

private ThemeTokens lightTokens() @safe @nogc pure nothrow
{
    // Zinc/neutral solid-ui inspired light palette with crisp 1px borders.
    ThemeTokens t;
    t.colors.windowBackground = ColorRgba.rgb(250, 250, 250);
    t.colors.controlBackground = ColorRgba.rgb(255, 255, 255);
    t.colors.groupedBackground = ColorRgba.rgb(244, 244, 245);
    t.colors.sidebarBackground = ColorRgba.rgb(244, 244, 245);
    t.colors.toolbarBackground = ColorRgba.rgb(255, 255, 255);
    t.colors.label = ColorRgba.rgb(9, 9, 11);
    t.colors.secondaryLabel = ColorRgba.rgb(82, 82, 91);
    t.colors.tertiaryLabel = ColorRgba.rgb(113, 113, 122);
    t.colors.quaternaryLabel = ColorRgba.rgb(161, 161, 170);
    t.colors.separator = ColorRgba.rgb(228, 228, 231);
    t.colors.accent = ColorRgba.rgb(24, 24, 27);
    t.colors.accentPressed = ColorRgba.rgb(39, 39, 42);
    t.colors.onAccent = ColorRgba.rgb(250, 250, 250);
    t.colors.controlBorder = ColorRgba.rgb(228, 228, 231);
    t.colors.focusRing = ColorRgba.rgb(59, 130, 246);
    t.colors.destructive = ColorRgba.rgb(220, 38, 38);
    t.colors.onDestructive = ColorRgba.rgb(255, 255, 255);
    t.colors.textFieldBackground = ColorRgba.rgb(255, 255, 255);
    t.colors.searchFieldBackground = ColorRgba.rgb(244, 244, 245);
    t.colors.selectedContentBackground = ColorRgba.rgb(228, 228, 231);
    t.colors.selectedText = ColorRgba.rgb(9, 9, 11);
    t.colors.checkboxStroke = ColorRgba.rgb(161, 161, 170);
    t.colors.checkboxFill = ColorRgba.rgb(24, 24, 27);
    t.colors.switchTrackOff = ColorRgba.rgb(212, 212, 216);
    t.colors.switchTrackOn = ColorRgba.rgb(24, 24, 27);
    t.colors.switchThumb = ColorRgba.rgb(255, 255, 255);

    t.colors.cardBackground = ColorRgba.rgb(255, 255, 255);
    t.colors.cardBorder = ColorRgba.rgb(228, 228, 231);
    t.colors.popoverBackground = ColorRgba.rgb(255, 255, 255);
    t.colors.mutedBackground = ColorRgba.rgb(244, 244, 245);
    t.colors.hoverBackground = ColorRgba.rgb(244, 244, 245);
    t.colors.pressedBackground = ColorRgba.rgb(228, 228, 231);
    t.colors.disabledBackground = ColorRgba.rgb(244, 244, 245);
    t.colors.disabledLabel = ColorRgba.rgb(161, 161, 170);
    t.colors.success = ColorRgba.rgb(22, 163, 74);
    t.colors.warning = ColorRgba.rgb(217, 119, 6);
    t.colors.backdrop = ColorRgba(0, 0, 0, 110);
    t.colors.link = ColorRgba.rgb(37, 99, 235);
    t.colors.highlightTint = ColorRgba.rgba(59, 130, 246, 28);
    t.colors.meterTrackBackground = ColorRgba.rgb(218, 220, 226);
    t.colors.meterTrackBorder = ColorRgba.rgb(180, 184, 194);
    return t;
}

private ThemeTokens darkTokens() @safe @nogc pure nothrow
{
    // Zinc/neutral solid-ui inspired dark palette with crisp subtle borders.
    ThemeTokens t;
    t.metrics = lightTokens().metrics;
    t.colors.windowBackground = ColorRgba.rgb(9, 9, 11);
    t.colors.controlBackground = ColorRgba.rgb(24, 24, 27);
    t.colors.groupedBackground = ColorRgba.rgb(18, 18, 20);
    t.colors.sidebarBackground = ColorRgba.rgb(18, 18, 20);
    t.colors.toolbarBackground = ColorRgba.rgb(18, 18, 20);
    t.colors.label = ColorRgba.rgb(250, 250, 250);
    t.colors.secondaryLabel = ColorRgba.rgb(161, 161, 170);
    t.colors.tertiaryLabel = ColorRgba.rgb(113, 113, 122);
    t.colors.quaternaryLabel = ColorRgba.rgb(82, 82, 91);
    t.colors.separator = ColorRgba.rgb(39, 39, 42);
    t.colors.accent = ColorRgba.rgb(250, 250, 250);
    t.colors.accentPressed = ColorRgba.rgb(212, 212, 216);
    t.colors.onAccent = ColorRgba.rgb(9, 9, 11);
    t.colors.controlBorder = ColorRgba.rgb(39, 39, 42);
    t.colors.focusRing = ColorRgba.rgb(96, 165, 250);
    t.colors.destructive = ColorRgba.rgb(239, 68, 68);
    t.colors.onDestructive = ColorRgba.rgb(255, 255, 255);
    t.colors.textFieldBackground = ColorRgba.rgb(24, 24, 27);
    t.colors.searchFieldBackground = ColorRgba.rgb(24, 24, 27);
    t.colors.selectedContentBackground = ColorRgba.rgb(39, 39, 42);
    t.colors.selectedText = ColorRgba.rgb(250, 250, 250);
    t.colors.checkboxStroke = ColorRgba.rgb(82, 82, 91);
    t.colors.checkboxFill = ColorRgba.rgb(250, 250, 250);
    t.colors.switchTrackOff = ColorRgba.rgb(39, 39, 42);
    t.colors.switchTrackOn = ColorRgba.rgb(250, 250, 250);
    t.colors.switchThumb = ColorRgba.rgb(9, 9, 11);

    t.colors.cardBackground = ColorRgba.rgb(18, 18, 20);
    t.colors.cardBorder = ColorRgba.rgb(39, 39, 42);
    t.colors.popoverBackground = ColorRgba.rgb(24, 24, 27);
    t.colors.mutedBackground = ColorRgba.rgb(24, 24, 27);
    t.colors.hoverBackground = ColorRgba.rgb(39, 39, 42);
    t.colors.pressedBackground = ColorRgba.rgb(63, 63, 70);
    t.colors.disabledBackground = ColorRgba.rgb(24, 24, 27);
    t.colors.disabledLabel = ColorRgba.rgb(82, 82, 91);
    t.colors.success = ColorRgba.rgb(34, 197, 94);
    t.colors.warning = ColorRgba.rgb(245, 158, 11);
    t.colors.backdrop = ColorRgba(0, 0, 0, 150);
    t.colors.link = ColorRgba.rgb(96, 165, 250);
    t.colors.highlightTint = ColorRgba.rgba(96, 165, 250, 36);
    t.colors.meterTrackBackground = ColorRgba.rgb(42, 44, 52);
    t.colors.meterTrackBorder = ColorRgba.rgb(74, 77, 88);
    return t;
}

unittest
{
    ThemeController ctrl;
    ctrl.reset(ThemeMode.light);
    assert(ctrl.current.colors.windowBackground.r == 250);

    ctrl.setMode(ThemeMode.dark, 200f);
    ctrl.tick(100f);
    ctrl.tick(100f);
    assert(!ctrl.animating);
    assert(ctrl.current.colors.windowBackground.r == 9);
}