/// Clean solid-ui / desktop design tokens, light/dark themes, and color transitions.
module dui.theme;

import core.time : MonoTime;
import dew;
import dui.anim : easeOutCubic;
import dui.caret : CaretStyle;
import dui.color : darkModeContrastInk, darkModeTextCeiling;
import dui.ink : InteractionStyle;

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
    ColorRgba settingLabel;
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
    ColorRgba secondaryControlBackground;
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
    ColorRgba alertInfoBg;
    ColorRgba alertSuccessBg;
    ColorRgba alertWarningBg;
    ColorRgba alertDestructiveBg;
    ColorRgba recordAccent;
    ColorRgba waveformBar;
    ColorRgba waveformPlayed;
    ColorRgba waveformGrid;
}

/// Canonical default UI typeface for DUI applications (open-source Google Sans, SIL OFL 1.1).
enum string defaultDuiFontFamily = "Google Sans";

/// Ordered fallback chain when `defaultDuiFontFamily` is not installed/bundled on a host.
static immutable string[3] defaultDuiFontFallbacks = [
    "Google Sans",
    "Segoe UI Variable Text",
    "Segoe UI",
];

/// Clean desktop type scale + spacing (logical px).
struct ThemeMetrics
{
    string fontFamily = defaultDuiFontFamily;

    float insetTight = 4;
    float insetCompact = 6;
    float insetStandard = 8;
    float insetComfortable = 12;
    float insetSection = 16;
    float insetWindow = 20;

    float controlHeight = 32;
    float toolbarHeight = 44;
    float titleBarHeight = 28;
    float rowHeight = 32;
    float sidebarWidth = 208;
    float splitDivider = 1;

    float radiusControl = 7;
    float radiusGroup = 10;
    float radiusSheet = 12;

    float fontLargeTitle = 26;
    float fontTitle1 = 22;
    float fontTitle2 = 18;
    float fontTitle3 = 16;
    float fontHeadline = 13;
    float fontBody = 13;
    float fontCallout = 12;
    float fontSubheadline = 11;
    float fontFootnote = 11;
    float fontCaption = 10;
}

/// Bitflags selecting which monochrome luma control slots receive a `ChromaAccent` tint.
/// `border` tints button outlines and button-group chrome at paint time. Card, field,
/// meter, chart, and window borders keep their untinted tokens.
enum ChromaTarget : uint
{
    none          = 0,
    border        = 1u << 0,
    text          = 1u << 1,
    fill          = 1u << 2,
    focusRing     = 1u << 3,
    selection     = 1u << 4,
    icon          = 1u << 5,
    badge         = 1u << 6,
    borderAndText = border | text,
    chromeOutline = border | text | focusRing | icon,
    all           = border | text | fill | focusRing | selection | icon | badge,
}

/// Optional chroma tint layered on top of a monochrome luma theme.
struct ChromaAccent
{
    bool enabled;
    ColorRgba chroma;
    uint targets = ChromaTarget.borderAndText;
    float strength = 0.85f;
}

/// Track geometry axis for `MeterStyle`.
enum MeterTrackKind : ubyte
{
    continuous,
    segmented,
}

/// Corner language axis for `MeterStyle`.
enum MeterCornerStyle : ubyte
{
    pill,
    rounded,
    squared,
}

/// Fill behavior for segmented meters.
enum MeterSegmentFillMode : ubyte
{
    /// Default: whole segments filled, boundary segment filled proportionally (fine-grained percentage).
    partialSegments,
    /// Variant: every touched segment is filled entirely; its color strength reflects how full it is,
    /// rounded to `intensitySteps` levels. Not the default.
    roundedIntensity,
}

/// Composable design-system style for `MeterBar` (stored in `ThemeTokens.meter`).
struct MeterStyle
{
    MeterTrackKind kind = MeterTrackKind.continuous;
    MeterCornerStyle corners = MeterCornerStyle.pill;
    float height = 14f;
    size_t segments = 24;
    float segmentGap = 3.5f;
    /// Explicit corner radius override (`< 0` derives from `corners` + geometry).
    float cornerRadius = -1f;
    /// Fill the boundary segment proportionally when `true`, or round to whole segments when `false`.
    bool partialLastSegment = true;
    /// Draw an outer recessed frame housing around the bar/segments.
    bool showFrame = false;
    /// Color each segment by its position: left segments are less severe (green),
    /// right segments more severe (amber, then red), instead of one color for the whole bar.
    bool segmentSeverityHue = false;
    /// How filled segments are drawn (segmented styles only).
    MeterSegmentFillMode segmentFillMode = MeterSegmentFillMode.partialSegments;
    /// Intensity steps used by `MeterSegmentFillMode.roundedIntensity` (rounding resolution).
    size_t intensitySteps = 4;

    // Curated presets (source-compatible with prior enum MeterStyle members)
    static enum MeterStyle continuous = MeterStyle(MeterTrackKind.continuous, MeterCornerStyle.pill, 14f);
    static enum MeterStyle continuousSquared = MeterStyle(MeterTrackKind.continuous, MeterCornerStyle.squared, 14f);
    static enum MeterStyle segmentedRounded = MeterStyle(MeterTrackKind.segmented, MeterCornerStyle.rounded, 16f, 24, 3.5f);
    static enum MeterStyle segmentedSquared = MeterStyle(MeterTrackKind.segmented, MeterCornerStyle.squared, 16f, 24, 3.5f);
}

struct ThemeTokens
{
    ThemeColors colors;
    ThemeMetrics metrics;
    CaretStyle caret;
    ChromaAccent chroma;
    MeterStyle meter = MeterStyle.continuous;
    InteractionStyle interaction;
}

/// Tint a button border from `accent` when `ChromaTarget.border` is selected.
ColorRgba chromaButtonBorder(ColorRgba border, ChromaAccent accent) @safe @nogc pure nothrow
{
    import dui.color : applyChromaToLuma;
    if (!accent.enabled || !(accent.targets & ChromaTarget.border) || accent.strength <= 0.0f)
        return border;
    return applyChromaToLuma(border, accent.chroma, accent.strength * 0.85f);
}

/// Outer rim for in-process helper windows. Distinct from `windowBackground`
/// so a popup still reads as a framed window in both light and dark mode.
ColorRgba helperWindowFrameColor(const ref ThemeColors c) @safe @nogc pure nothrow
{
    if (c.windowBackground.r < 128)
        return ColorRgba.rgb(62, 62, 72);
    return ColorRgba.rgb(168, 168, 180);
}

/// Return a copy of `base` with `accent` chroma applied only to the targeted semantic slots.
/// Border chroma is stored on `tokens.chroma` and applied to button outlines at paint time,
/// so shared `controlBorder` / `cardBorder` tokens stay available for untinted app chrome.
ThemeTokens applyChromaAccent(ThemeTokens base, ChromaAccent accent) @safe @nogc pure nothrow
{
    import dui.color : applyChromaToLuma, ensureMinContrast;
    ThemeTokens out_ = base;
    out_.chroma = accent;
    if (!accent.enabled || accent.targets == ChromaTarget.none || accent.strength <= 0.0f)
        return out_;

    const s = accent.strength;
    if (accent.targets & ChromaTarget.selection)
    {
        out_.colors.selectedContentBackground = applyChromaToLuma(out_.colors.selectedContentBackground, accent.chroma, s * 0.55f);
        const hTint = applyChromaToLuma(ColorRgba.rgb(96, 165, 250), accent.chroma, s);
        out_.colors.highlightTint = ColorRgba(hTint.r, hTint.g, hTint.b, out_.colors.highlightTint.a);
    }
    if (accent.targets & ChromaTarget.text)
    {
        auto selTxt = applyChromaToLuma(out_.colors.selectedText, accent.chroma, s * 0.78f);
        out_.colors.selectedText = ensureMinContrast(selTxt, out_.colors.selectedContentBackground, 4.5f);
        auto lnk = applyChromaToLuma(out_.colors.link, accent.chroma, s);
        lnk = ensureMinContrast(lnk, out_.colors.windowBackground, 4.5f);
        lnk = ensureMinContrast(lnk, out_.colors.cardBackground, 4.5f);
        out_.colors.link = lnk;
    }
    if (accent.targets & ChromaTarget.fill)
    {
        out_.colors.accent = applyChromaToLuma(out_.colors.accent, accent.chroma, s);
        out_.colors.accentPressed = applyChromaToLuma(out_.colors.accentPressed, accent.chroma, s);
        out_.colors.switchTrackOn = applyChromaToLuma(out_.colors.switchTrackOn, accent.chroma, s);
        out_.colors.checkboxFill = applyChromaToLuma(out_.colors.checkboxFill, accent.chroma, s);
    }
    if (accent.targets & ChromaTarget.focusRing)
    {
        auto ring = applyChromaToLuma(out_.colors.focusRing, accent.chroma, s);
        ring = ensureMinContrast(ring, out_.colors.windowBackground, 3.0f);
        ring = ensureMinContrast(ring, out_.colors.cardBackground, 3.0f);
        out_.colors.focusRing = ring;
    }
    return out_;
}

version (Windows)
{
    private import core.sys.windows.windows : DWORD, HKEY, HKEY_CURRENT_USER, LONG, LPCWSTR, LPDWORD, PVOID;
    private extern (Windows) nothrow @nogc
        LONG RegGetValueW(HKEY, LPCWSTR, LPCWSTR, DWORD, LPDWORD, PVOID, LPDWORD);
    pragma(lib, "advapi32");
}

/// Query whether the operating system currently prefers a dark app theme.
/// On Windows reads `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\AppsUseLightTheme`.
bool systemPrefersDark() @trusted nothrow
{
    version (Windows)
    {
        enum DWORD RRF_RT_REG_DWORD_ = 0x00000010;
        DWORD val = 1;
        DWORD sz = DWORD.sizeof;
        const wSub = "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"w;
        const wName = "AppsUseLightTheme"w;
        const rc = RegGetValueW(HKEY_CURRENT_USER, wSub.ptr, wName.ptr, RRF_RT_REG_DWORD_, null, &val, &sz);
        if (rc == 0)
            return val == 0;
        return true;
    }
    else
    {
        return true;
    }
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

/// Quiet action-control colors: a muted fill, an outline, and the normal label.
struct TintedControlPaint
{
    ColorRgba bg;
    ColorRgba border;
    ColorRgba fg;
}

/// Primary / accent button paint: the quiet muted fill that used to be secondary.
TintedControlPaint primaryControlPaint(const ref ThemeColors c,
    bool hovered = false, bool pressed = false) @safe @nogc pure nothrow
{
    TintedControlPaint p;
    p.bg = pressed ? c.pressedBackground : (hovered ? c.hoverBackground : c.mutedBackground);
    p.border = c.controlBorder;
    p.fg = c.label;
    return p;
}

/// Secondary button paint: a darker fill than the primary, same quiet outline.
TintedControlPaint secondaryControlPaint(const ref ThemeColors c,
    bool hovered = false, bool pressed = false) @safe @nogc pure nothrow
{
    TintedControlPaint p;
    p.bg = pressed ? c.mutedBackground
        : (hovered ? lerpColor(c.secondaryControlBackground, c.mutedBackground, 0.55f)
            : c.secondaryControlBackground);
    p.border = c.controlBorder;
    p.fg = c.label;
    return p;
}

/// Quiet action-control colors: the muted fill, a tint overlay,
/// and an outline mixed toward that tint at about the secondary border contrast.
TintedControlPaint tintedControlPaint(const ref ThemeColors c, ColorRgba tint,
    bool hovered = false, bool pressed = false) @safe @nogc pure nothrow
{
    auto base = pressed ? c.pressedBackground : (hovered ? c.hoverBackground : c.mutedBackground);
    const float fillMix = pressed ? 0.32f : (hovered ? 0.26f : 0.20f);
    TintedControlPaint p;
    p.bg = lerpColor(base, tint, fillMix);
    p.border = lerpColor(c.controlBorder, tint, 0.24f);
    p.fg = c.label;
    return p;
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
    out_.settingLabel = lerpColor(from.settingLabel, to.settingLabel, t);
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
    out_.secondaryControlBackground = lerpColor(from.secondaryControlBackground, to.secondaryControlBackground, t);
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
    out_.alertInfoBg = lerpColor(from.alertInfoBg, to.alertInfoBg, t);
    out_.alertSuccessBg = lerpColor(from.alertSuccessBg, to.alertSuccessBg, t);
    out_.alertWarningBg = lerpColor(from.alertWarningBg, to.alertWarningBg, t);
    out_.alertDestructiveBg = lerpColor(from.alertDestructiveBg, to.alertDestructiveBg, t);
    out_.recordAccent = lerpColor(from.recordAccent, to.recordAccent, t);
    out_.waveformBar = lerpColor(from.waveformBar, to.waveformBar, t);
    out_.waveformPlayed = lerpColor(from.waveformPlayed, to.waveformPlayed, t);
    out_.waveformGrid = lerpColor(from.waveformGrid, to.waveformGrid, t);
    return out_;
}

ThemeTokens lerpThemeTokens(ThemeTokens from, ThemeTokens to, float t) @safe @nogc pure nothrow
{
    ThemeTokens out_;
    out_.colors = lerpThemeColors(from.colors, to.colors, t);
    out_.metrics = to.metrics;
    out_.caret = to.caret;
    out_.chroma = to.chroma;
    out_.meter = to.meter;
    out_.interaction = to.interaction;
    return out_;
}

/// Paired light/dark `ThemeTokens` produced by a `DuiThemePack`.
struct DuiThemePair
{
    ThemeTokens light;
    ThemeTokens dark;
}

alias ThemePackBuilder = DuiThemePair function(ColorRgba seed) @safe nothrow;

/// Metadata + factory for an official or third-party DUI theme pack (used by Visual App Editor & PackageHub).
struct DuiThemePack
{
    string id;
    string displayName;
    string description;
    string sourcePackage;
    ColorRgba defaultSeed;
    bool supportsSeed;
    ThemePackBuilder buildPair;
}

/// Derive a softly seed-tinted neutral token set in OKLCH while preserving DUI's default contrast hierarchy.
ThemeTokens neutralTintedTokens(ColorRgba seed, ThemeMode mode) @safe @nogc pure nothrow
{
    import dui.color : applyPerceptualTint, contrastRatio, oklchTonalStop;
    ThemeTokens t = mode == ThemeMode.dark ? darkTokens() : lightTokens();
    const bool isDark = mode == ThemeMode.dark;
    const float cap = isDark ? 0.022f : 0.018f;
    t.colors.windowBackground = applyPerceptualTint(t.colors.windowBackground, seed, cap);
    t.colors.groupedBackground = applyPerceptualTint(t.colors.groupedBackground, seed, cap);
    t.colors.sidebarBackground = applyPerceptualTint(t.colors.sidebarBackground, seed, cap * 1.15f);
    t.colors.toolbarBackground = applyPerceptualTint(t.colors.toolbarBackground, seed, cap * 1.05f);
    t.colors.cardBackground = applyPerceptualTint(t.colors.cardBackground, seed, cap * 0.7f);
    t.colors.cardBorder = applyPerceptualTint(t.colors.cardBorder, seed, cap * 1.3f);
    t.colors.controlBorder = applyPerceptualTint(t.colors.controlBorder, seed, cap * 1.4f);
    t.colors.separator = applyPerceptualTint(t.colors.separator, seed, cap * 1.2f);
    t.colors.accent = oklchTonalStop(seed, isDark ? 0.72f : 0.48f, 0.9f);
    t.colors.accentPressed = oklchTonalStop(seed, isDark ? 0.64f : 0.40f, 0.95f);
    const whiteC = ColorRgba.rgb(255, 255, 255);
    const darkC = ColorRgba.rgb(16, 18, 22);
    t.colors.onAccent = contrastRatio(t.colors.accent, whiteC) >= contrastRatio(t.colors.accent, darkC)
        ? whiteC : darkC;
    t.colors.focusRing = oklchTonalStop(seed, isDark ? 0.74f : 0.52f, 1.0f);
    t.colors.switchTrackOn = t.colors.accent;
    t.colors.checkboxFill = t.colors.accent;
    t.chroma = ChromaAccent(true, seed, ChromaTarget.borderAndText, 0.65f);
    return t;
}

private DuiThemePair buildNeutralPack(ColorRgba) @safe nothrow
{
    return DuiThemePair(lightTokens(), darkTokens());
}

private DuiThemePair buildNeutralTintedPack(ColorRgba seed) @safe nothrow
{
    return DuiThemePair(
        neutralTintedTokens(seed, ThemeMode.light),
        neutralTintedTokens(seed, ThemeMode.dark));
}

private __gshared DuiThemePack[] gThemePacks;
private __gshared bool gBuiltinThemePacksInit;

private void ensureBuiltinThemePacks() @trusted nothrow
{
    if (gBuiltinThemePacksInit)
        return;
    gBuiltinThemePacksInit = true;
    gThemePacks ~= DuiThemePack(
        "neutral",
        "Neutral (Default)",
        "Refined alabaster/obsidian monochrome studio palette with crisp 1px borders.",
        "dui",
        ColorRgba.rgb(59, 130, 246),
        false,
        &buildNeutralPack);
    gThemePacks ~= DuiThemePack(
        "neutral-tinted",
        "Neutral Tinted",
        "Default neutral surfaces subtly tinted in OKLCH with a brand seed color.",
        "dui",
        ColorRgba.rgb(59, 130, 246),
        true,
        &buildNeutralTintedPack);
}

/// Register (or replace by `id`) a `DuiThemePack` in the process-wide catalog.
void registerDuiThemePack(DuiThemePack pack) @trusted nothrow
{
    ensureBuiltinThemePacks();
    if (!pack.id.length || pack.buildPair is null)
        return;
    foreach (ref existing; gThemePacks)
    {
        if (existing.id == pack.id)
        {
            existing = pack;
            return;
        }
    }
    gThemePacks ~= pack;
}

/// Return all registered theme packs (including built-in `"neutral"` and `"neutral-tinted"`).
const(DuiThemePack)[] registeredDuiThemePacks() @trusted nothrow
{
    ensureBuiltinThemePacks();
    return gThemePacks;
}

/// Look up a registered theme pack by canonical `id`.
bool findDuiThemePack(const(char)[] id, out DuiThemePack pack) @trusted nothrow
{
    ensureBuiltinThemePacks();
    foreach (ref existing; gThemePacks)
    {
        if (existing.id == id)
        {
            pack = existing;
            return true;
        }
    }
    return false;
}

struct ThemeController
{
    ThemeMode mode = ThemeMode.light;
    ThemeTokens current;
    bool animating;
    string activePackId = "neutral";
    ColorRgba activeSeedColor = ColorRgba.rgb(59, 130, 246);
    private ThemeTokens _from;
    private ThemeTokens _to;
    private float _progress;
    private float _durationMs = 225f;
    private MonoTime _startTime;
    private bool _hasWallClock;
    private bool _hasCustomPair;
    private ThemeTokens _customLight;
    private ThemeTokens _customDark;
    private bool _initialized;

    /// True once `reset`, `setThemePair`, `setTokens`, or `setMode` has configured this controller.
    bool initialized() const @safe @nogc pure nothrow
    {
        return _initialized;
    }

    void reset(ThemeMode m = ThemeMode.light) @safe @nogc nothrow
    {
        mode = m;
        current = tokensFor(m);
        _from = current;
        _to = current;
        animating = false;
        _progress = 1f;
        _hasWallClock = false;
        _initialized = true;
        registerActiveTheme(current, mode);
    }

    /// Final destination tokens (returns `_to` while animating, `current` once settled).
    ThemeTokens targetTokens() const @safe @nogc pure nothrow
    {
        return animating ? _to : current;
    }

    /// Install custom light/dark token pairs so `setMode` transitions between them instead of defaults.
    void setThemePair(ThemeTokens lightTokens, ThemeTokens darkTokens, bool snap = false) @safe @nogc nothrow
    {
        _customLight = lightTokens;
        _customDark = darkTokens;
        _hasCustomPair = true;
        _initialized = true;
        if (snap)
        {
            current = tokensFor(mode);
            animating = false;
            _progress = 1f;
            _hasWallClock = false;
            registerActiveTheme(current, mode);
        }
        else
        {
            setTokens(tokensFor(mode), _durationMs);
        }
    }

    /// Curate the default `MeterStyle` for this design system across both light & dark modes.
    void setMeterStyle(MeterStyle style) @safe @nogc nothrow
    {
        if (!_hasCustomPair)
        {
            _customLight = Theme.light().tokens;
            _customDark = Theme.dark().tokens;
            _hasCustomPair = true;
        }
        _customLight.meter = style;
        _customDark.meter = style;
        current.meter = style;
        _to.meter = style;
        _initialized = true;
        registerActiveTheme(current, mode);
    }

    /// Clear any custom light/dark token pair and revert to built-in `Theme.light()` / `Theme.dark()`.
    void clearThemePair() @safe @nogc nothrow
    {
        _hasCustomPair = false;
        activePackId = "neutral";
    }

    /// Apply a registered `DuiThemePack` by `id` (optionally overriding its seed color).
    bool useThemePack(const(char)[] packId, ColorRgba seed = ColorRgba.init, bool snap = false) @trusted nothrow
    {
        DuiThemePack pack;
        if (!findDuiThemePack(packId, pack) || pack.buildPair is null)
            return false;
        const effSeed = (seed.a > 0) ? seed : pack.defaultSeed;
        const pair = pack.buildPair(effSeed);
        activePackId = pack.id;
        activeSeedColor = effSeed;
        setThemePair(pair.light, pair.dark, snap);
        return true;
    }

    /// Snap immediately when `durationMs <= 0`, or animate smoothly to `target`.
    void setTokens(ThemeTokens target, float durationMs = 0f) @safe @nogc nothrow
    {
        _initialized = true;
        if (durationMs <= 0f)
        {
            current = target;
            _to = target;
            animating = false;
            _progress = 1f;
            _hasWallClock = false;
            registerActiveTheme(current, mode);
            return;
        }
        _from = current;
        _to = target;
        _durationMs = durationMs;
        _progress = 0f;
        _startTime = MonoTime.currTime;
        _hasWallClock = true;
        animating = true;
        registerActiveTheme(_to, mode);
    }

    /// Update both `mode` and tokens (snap when `durationMs <= 0`, else animate).
    void setTokens(ThemeTokens target, ThemeMode m, float durationMs = 0f) @safe @nogc nothrow
    {
        mode = m;
        setTokens(target, durationMs);
    }

    void setMode(ThemeMode m, float durationMs = 225f) @safe @nogc nothrow
    {
        if (m == mode && !animating && _initialized)
            return;
        _initialized = true;
        _from = current;
        _to = tokensFor(m);
        mode = m;
        if (durationMs <= 0f)
        {
            current = _to;
            _from = _to;
            animating = false;
            _progress = 1f;
            _hasWallClock = false;
            registerActiveTheme(current, mode);
            return;
        }
        _durationMs = durationMs;
        _progress = 0f;
        _startTime = MonoTime.currTime;
        _hasWallClock = true;
        animating = true;
        registerActiveTheme(_to, mode);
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
            registerActiveTheme(current, mode);
            return;
        }
        current = lerpThemeTokens(_from, _to, easeOutCubic(_progress));
        registerActiveTheme(current, mode);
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
            registerActiveTheme(current, mode);
            return;
        }
        current = lerpThemeTokens(_from, _to, easeOutCubic(_progress));
        registerActiveTheme(current, mode);
    }

    private ThemeTokens tokensFor(ThemeMode m) const @safe @nogc pure nothrow
    {
        if (_hasCustomPair)
            return m == ThemeMode.dark ? _customDark : _customLight;
        return themeFor(m).tokens;
    }

    private static Theme themeFor(ThemeMode m) @safe @nogc pure nothrow
    {
        return m == ThemeMode.dark ? Theme.dark() : Theme.light();
    }
}

private ThemeTokens lightTokens() @safe @nogc pure nothrow
{
    // Refined solid-ui inspired alabaster light palette with consistent chrome hierarchy
    // matching dark mode's lift (toolbar/sidebar slightly recessed below crisp white cards/controls).
    ThemeTokens t;
    t.colors.windowBackground = ColorRgba.rgb(246, 247, 249);
    t.colors.controlBackground = ColorRgba.rgb(255, 255, 255);
    t.colors.groupedBackground = ColorRgba.rgb(241, 242, 246);
    t.colors.sidebarBackground = ColorRgba.rgb(239, 241, 245);
    t.colors.toolbarBackground = ColorRgba.rgb(243, 244, 247);
    t.colors.label = ColorRgba.rgb(18, 18, 22);
    t.colors.settingLabel = ColorRgba.rgb(63, 63, 70);
    t.colors.secondaryLabel = ColorRgba.rgb(82, 82, 92);
    t.colors.tertiaryLabel = ColorRgba.rgb(98, 98, 112);
    t.colors.quaternaryLabel = ColorRgba.rgb(112, 112, 126);
    t.colors.separator = ColorRgba.rgb(226, 226, 232);
    t.colors.accent = ColorRgba.rgb(24, 24, 29);
    t.colors.accentPressed = ColorRgba.rgb(42, 42, 50);
    t.colors.onAccent = ColorRgba.rgb(250, 250, 252);
    t.colors.controlBorder = ColorRgba.rgb(224, 224, 232);
    t.colors.focusRing = ColorRgba.rgb(59, 130, 246);
    t.colors.destructive = ColorRgba.rgb(200, 32, 32);
    t.colors.onDestructive = ColorRgba.rgb(255, 255, 255);
    t.colors.textFieldBackground = ColorRgba.rgb(255, 255, 255);
    t.colors.searchFieldBackground = ColorRgba.rgb(241, 241, 245);
    t.colors.selectedContentBackground = ColorRgba.rgb(220, 223, 233);
    t.colors.selectedText = ColorRgba.rgb(18, 18, 22);
    t.colors.checkboxStroke = ColorRgba.rgb(130, 130, 144);
    t.colors.checkboxFill = ColorRgba.rgb(24, 24, 29);
    t.colors.switchTrackOff = ColorRgba.rgb(212, 212, 220);
    t.colors.switchTrackOn = ColorRgba.rgb(24, 24, 29);
    t.colors.switchThumb = ColorRgba.rgb(255, 255, 255);

    t.colors.cardBackground = ColorRgba.rgb(255, 255, 255);
    t.colors.cardBorder = ColorRgba.rgb(224, 224, 232);
    t.colors.popoverBackground = ColorRgba.rgb(255, 255, 255);
    t.colors.mutedBackground = ColorRgba.rgb(239, 239, 244);
    t.colors.secondaryControlBackground = ColorRgba.rgb(220, 222, 230);
    t.colors.hoverBackground = ColorRgba.rgb(226, 228, 236);
    t.colors.pressedBackground = ColorRgba.rgb(212, 215, 226);
    t.colors.disabledBackground = ColorRgba.rgb(241, 241, 245);
    t.colors.disabledLabel = ColorRgba.rgb(156, 156, 168);
    t.colors.success = ColorRgba.rgb(22, 163, 74);
    t.colors.warning = ColorRgba.rgb(217, 119, 6);
    t.colors.backdrop = ColorRgba(0, 0, 0, 110);
    t.colors.link = ColorRgba.rgb(37, 99, 235);
    t.colors.highlightTint = ColorRgba.rgba(59, 130, 246, 28);
    t.colors.meterTrackBackground = ColorRgba.rgb(218, 220, 228);
    t.colors.meterTrackBorder = ColorRgba.rgb(184, 188, 198);
    t.colors.alertInfoBg = ColorRgba.rgb(239, 246, 255);
    t.colors.alertSuccessBg = ColorRgba.rgb(240, 253, 244);
    t.colors.alertWarningBg = ColorRgba.rgb(255, 251, 235);
    t.colors.alertDestructiveBg = ColorRgba.rgb(254, 242, 242);
    t.colors.recordAccent = ColorRgba.rgb(225, 45, 72);
    t.colors.waveformBar = ColorRgba.rgb(148, 152, 166);
    t.colors.waveformPlayed = ColorRgba.rgb(24, 24, 29);
    t.colors.waveformGrid = ColorRgba.rgb(218, 220, 228);
    return t;
}

private ThemeTokens darkTokens() @safe @nogc pure nothrow
{
    // Refined obsidian-charcoal studio dark palette with crisp low-contrast borders.
    ThemeTokens t;
    t.metrics = lightTokens().metrics;
    t.colors.windowBackground = ColorRgba.rgb(15, 15, 18);
    t.colors.controlBackground = ColorRgba.rgb(32, 32, 38);
    t.colors.groupedBackground = ColorRgba.rgb(20, 20, 24);
    t.colors.sidebarBackground = ColorRgba.rgb(20, 20, 24);
    t.colors.toolbarBackground = ColorRgba.rgb(20, 20, 24);
    t.colors.label = darkModeContrastInk();
    t.colors.settingLabel = ColorRgba.rgb(184, 187, 193);
    t.colors.secondaryLabel = ColorRgba.rgb(160, 160, 172);
    t.colors.tertiaryLabel = ColorRgba.rgb(146, 146, 160);
    t.colors.quaternaryLabel = ColorRgba.rgb(132, 132, 146);
    t.colors.separator = ColorRgba.rgb(34, 34, 40);
    t.colors.accent = ColorRgba.rgb(242, 242, 246);
    t.colors.accentPressed = ColorRgba.rgb(214, 214, 222);
    t.colors.onAccent = ColorRgba.rgb(15, 15, 18);
    t.colors.controlBorder = ColorRgba.rgb(50, 50, 60);
    t.colors.focusRing = ColorRgba.rgb(96, 165, 250);
    t.colors.destructive = ColorRgba.rgb(208, 42, 42);
    t.colors.onDestructive = ColorRgba.rgb(255, 255, 255);
    t.colors.textFieldBackground = ColorRgba.rgb(24, 24, 29);
    t.colors.searchFieldBackground = ColorRgba.rgb(24, 24, 29);
    t.colors.selectedContentBackground = ColorRgba.rgb(46, 46, 56);
    t.colors.selectedText = ColorRgba.rgb(220, 220, 226);
    t.colors.checkboxStroke = ColorRgba.rgb(100, 100, 114);
    t.colors.checkboxFill = ColorRgba.rgb(242, 242, 246);
    t.colors.switchTrackOff = ColorRgba.rgb(46, 46, 56);
    t.colors.switchTrackOn = ColorRgba.rgb(242, 242, 246);
    t.colors.switchThumb = ColorRgba.rgb(15, 15, 18);

    t.colors.cardBackground = ColorRgba.rgb(25, 25, 30);
    t.colors.cardBorder = ColorRgba.rgb(34, 34, 40);
    t.colors.popoverBackground = ColorRgba.rgb(28, 28, 34);
    t.colors.mutedBackground = ColorRgba.rgb(30, 30, 36);
    t.colors.secondaryControlBackground = ColorRgba.rgb(22, 22, 27);
    t.colors.hoverBackground = ColorRgba.rgb(42, 42, 50);
    t.colors.pressedBackground = ColorRgba.rgb(52, 52, 62);
    t.colors.disabledBackground = ColorRgba.rgb(26, 26, 32);
    t.colors.disabledLabel = ColorRgba.rgb(90, 90, 104);
    t.colors.success = ColorRgba.rgb(52, 211, 153);
    t.colors.warning = ColorRgba.rgb(251, 191, 36);
    t.colors.backdrop = ColorRgba(0, 0, 0, 156);
    t.colors.link = ColorRgba.rgb(96, 165, 250);
    t.colors.highlightTint = ColorRgba.rgba(96, 165, 250, 38);
    t.colors.meterTrackBackground = ColorRgba.rgb(48, 50, 60);
    t.colors.meterTrackBorder = ColorRgba.rgb(72, 76, 88);
    t.colors.alertInfoBg = ColorRgba.rgb(22, 31, 48);
    t.colors.alertSuccessBg = ColorRgba.rgb(18, 36, 29);
    t.colors.alertWarningBg = ColorRgba.rgb(40, 32, 18);
    t.colors.alertDestructiveBg = ColorRgba.rgb(46, 22, 24);
    t.colors.recordAccent = ColorRgba.rgb(232, 58, 86);
    t.colors.waveformBar = ColorRgba.rgb(112, 114, 128);
    t.colors.waveformPlayed = ColorRgba.rgb(212, 212, 216);
    t.colors.waveformGrid = ColorRgba.rgb(36, 36, 44);
    return t;
}

private __gshared bool gHasActiveTheme;
private __gshared ThemeTokens gActiveThemeTokens;
private __gshared ThemeMode gActiveThemeMode = ThemeMode.light;
private __gshared bool gActiveThemePublishEnabled = true;

/// Independent apps publish into the process theme cache. Helper windows disable
/// this so they cannot overwrite the parent snapshot.
void setActiveThemePublishEnabled(bool enabled) @trusted @nogc nothrow
{
    gActiveThemePublishEnabled = enabled;
}

bool activeThemePublishEnabled() @trusted @nogc nothrow
{
    return gActiveThemePublishEnabled;
}

/// Record the process's active theme tokens & mode so spawned child windows
/// (such as What's New or detached Settings) automatically inherit preset and chroma tint.
void registerActiveTheme(const ref ThemeTokens tokens, ThemeMode mode) @trusted @nogc nothrow
{
    if (!gActiveThemePublishEnabled)
        return;
    gActiveThemeTokens = tokens;
    gActiveThemeMode = mode;
    gHasActiveTheme = true;
}

/// Read the last registered active theme tokens & mode if any `DuiApp` has initialized.
bool tryGetActiveTheme(out ThemeTokens tokens, out ThemeMode mode) @trusted @nogc nothrow
{
    if (!gHasActiveTheme)
        return false;
    tokens = gActiveThemeTokens;
    mode = gActiveThemeMode;
    return true;
}

/// Clear the process-level active theme cache (useful in isolated tests).
void clearActiveTheme() @trusted @nogc nothrow
{
    gHasActiveTheme = false;
    gActiveThemeTokens = ThemeTokens.init;
    gActiveThemeMode = ThemeMode.light;
}

unittest
{
    ThemeController ctrl;
    ctrl.reset(ThemeMode.light);
    assert(ctrl.current.colors.windowBackground.r == 246);
    assert(ctrl.current.colors.sidebarBackground.r < ctrl.current.colors.toolbarBackground.r);
    assert(ctrl.current.colors.toolbarBackground.r < ctrl.current.colors.windowBackground.r);
    assert(ctrl.current.colors.windowBackground.r < ctrl.current.colors.cardBackground.r);

    ctrl.setMode(ThemeMode.dark, 200f);
    ctrl.tick(100f);
    ctrl.tick(100f);
    assert(!ctrl.animating);
    assert(ctrl.current.colors.windowBackground.r == 15);
    assert(ctrl.current.colors.label.r <= darkModeTextCeiling);
    assert(ctrl.current.colors.label.g <= darkModeTextCeiling);
    assert(ctrl.current.colors.settingLabel.r < ctrl.current.colors.label.r);
    assert(ctrl.current.colors.selectedText.r > ctrl.current.colors.label.r);
    assert(ctrl.current.colors.separator.r <= 36);
    assert(ctrl.current.colors.cardBorder.r <= 36);
    assert(ctrl.current.colors.controlBorder.r < 56);
    const darkFrame = helperWindowFrameColor(ctrl.current.colors);
    assert(darkFrame != ctrl.current.colors.windowBackground);
    assert(darkFrame.r > ctrl.current.colors.windowBackground.r + 30);
    assert(darkFrame.r == darkFrame.g && darkFrame.g < darkFrame.b);
    ctrl.setMode(ThemeMode.light, 0f);
    ctrl.tick(0f);
    const lightFrame = helperWindowFrameColor(ctrl.current.colors);
    assert(lightFrame != ctrl.current.colors.windowBackground);
    assert(lightFrame.r < ctrl.current.colors.windowBackground.r);

    ctrl.setMeterStyle(MeterStyle.segmentedRounded);
    assert(ctrl.current.meter == MeterStyle.segmentedRounded);
    ctrl.setMode(ThemeMode.light, 0f);
    ctrl.tick(0f);
    assert(ctrl.current.meter == MeterStyle.segmentedRounded);
    ctrl.setMode(ThemeMode.dark, 0f);
    ctrl.tick(0f);
    assert(ctrl.current.meter == MeterStyle.segmentedRounded);

    // Built-in theme pack registry & OKLCH neutral-tinted switch.
    const packs = registeredDuiThemePacks();
    assert(packs.length >= 2);
    assert(ctrl.useThemePack("neutral-tinted", ColorRgba.rgb(103, 80, 164), true));
    assert(ctrl.activePackId == "neutral-tinted");
    assert(ctrl.current.chroma.enabled);
    assert(!ctrl.useThemePack("does-not-exist"));
}

unittest
{
    const magenta = ColorRgba.rgb(224, 36, 154);
    auto dark = Theme.dark().tokens;
    auto tinted = applyChromaAccent(dark,
        ChromaAccent(true, magenta, ChromaTarget.chromeOutline, 0.85f));
    assert(tinted.chroma.enabled);
    assert(tinted.colors.controlBorder == dark.colors.controlBorder);
    assert(tinted.colors.cardBorder == dark.colors.cardBorder);
    assert(tinted.colors.meterTrackBorder == dark.colors.meterTrackBorder);
    assert(chromaButtonBorder(dark.colors.controlBorder, tinted.chroma) != dark.colors.controlBorder);
    assert(chromaButtonBorder(dark.colors.controlBorder, ChromaAccent.init) == dark.colors.controlBorder);
}