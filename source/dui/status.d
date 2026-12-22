/// Status visuals for dui: text-height circular checks, status icon system, status tags
/// (colored backgrounds, no icons), and LED indicators.
module dui.status;

import dew;
import dui.components : Label;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max, min;

// ---------------------------------------------------------------------------
// Text metrics used to size indicators to the adjacent text
// ---------------------------------------------------------------------------

/// Approximate capital-letter height as a fraction of the em size (typical UI sans).
enum float capHeightRatio = 0.70f;
/// Approximate lowercase x-height as a fraction of the em size.
enum float xHeightRatio = 0.52f;
/// Approximate baseline offset below the em-box top, as a fraction of font size.
enum float baselineRatio = 0.80f;

// ---------------------------------------------------------------------------
// Circular check
// ---------------------------------------------------------------------------

/// How a `CircularCheck` is sized and aligned against its neighbouring text.
enum CircularCheckAlign : ubyte
{
    /// Diameter equals the capital-letter height; the circle bottom sits on the text baseline.
    capHeight,
    /// Diameter equals the lowercase x-height; the circle is centered on the text line.
    xHeight,
}

/// Green used for the checked state.
enum ColorRgba circularCheckGreen = ColorRgba(34, 197, 94, 255);
/// Dark checkmark drawn on the green circle.
enum ColorRgba circularCheckMark = ColorRgba(6, 40, 20, 255);

/// Diameter in px of a circular check for `fontSize`.
float circularCheckDiameter(CircularCheckAlign align_, float fontSize) @safe @nogc pure nothrow
{
    return fontSize * (align_ == CircularCheckAlign.capHeight ? capHeightRatio : xHeightRatio);
}

/// Stand-alone circular check glyph. Checked: green disc with a dark checkmark.
/// Unchecked: thin muted ring.
Widget CircularCheckGlyph(bool checked, CircularCheckAlign align_ = CircularCheckAlign.capHeight,
    float fontSize = 13f) @safe
{
    const d = circularCheckDiameter(align_, fontSize);
    auto g = Container().width(d).height(d);
    return hintCustomPaint(g, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        const cx = x + w * 0.5f;
        const cy = y + h * 0.5f;
        const r = min(w, h) * 0.5f;
        if (checked)
        {
            list.fillCircle(cx, cy, r, circularCheckGreen);
            const sw = max(1.25f, r * 0.28f);
            list.pathBegin();
            list.pathMoveTo(cx - r * 0.48f, cy + r * 0.02f);
            list.pathLineTo(cx - r * 0.12f, cy + r * 0.38f);
            list.pathLineTo(cx + r * 0.50f, cy - r * 0.34f);
            list.pathStroke(sw, circularCheckMark);
        }
        else
        {
            list.strokeCircle(cx, cy, max(0.5f, r - 0.6f), 1.2f, tokens.colors.checkboxStroke);
        }
    });
}

/// Name followed (on its right) by a circular check sized to the text.
/// `capHeight`: circle bottom aligned to the text baseline.
/// `xHeight`: circle centered on the text line.
Widget CircularCheck(const(char)[] name, bool checked,
    CircularCheckAlign align_ = CircularCheckAlign.capHeight,
    LabelStyle style = LabelStyle.body, float fontSize = 13f, float gap = 6f) @safe
{
    const d = circularCheckDiameter(align_, fontSize);
    const lineH = fontSize * 1.25f;
    const baseline = (lineH - fontSize) * 0.5f + fontSize * baselineRatio;
    float top;
    if (align_ == CircularCheckAlign.capHeight)
        top = baseline - d; // bottom of circle on the baseline
    else
    {
        // Center of the text line ~ midpoint between the cap top and the baseline.
        const capTop = baseline - fontSize * capHeightRatio;
        top = (capTop + baseline) * 0.5f - d * 0.5f;
    }
    top = max(0f, top);
    auto glyph = Container(Spacer(0).height(top), CircularCheckGlyph(checked, align_, fontSize))
        .width(d);
    return HStack(Label(name, style), glyph)
        .spacing(gap)
        .alignItems(AlignItems.Start);
}

// ---------------------------------------------------------------------------
// Status system
// ---------------------------------------------------------------------------

/// Common semantic statuses used across Helpers, Tool Status, and standalone apps.
enum UiStatus : ubyte
{
    neutral,   /// No particular state / unknown.
    active,    /// Enabled and currently doing its job.
    running,   /// Process/service is running.
    ready,     /// Installed and usable.
    success,   /// Completed successfully / healthy.
    info,      /// Informational note.
    warning,   /// Needs attention, still functional.
    error,     /// Failed / broken.
    stopped,   /// Installed but not running / hook inactive.
    disabled,  /// Turned off by the user.
    pending,   /// Waiting / in progress.
}

/// Human label for a status.
string uiStatusLabel(UiStatus s) @safe pure nothrow
{
    final switch (s)
    {
    case UiStatus.neutral: return "Neutral";
    case UiStatus.active: return "Active";
    case UiStatus.running: return "Running";
    case UiStatus.ready: return "Ready";
    case UiStatus.success: return "OK";
    case UiStatus.info: return "Info";
    case UiStatus.warning: return "Warning";
    case UiStatus.error: return "Error";
    case UiStatus.stopped: return "Stopped";
    case UiStatus.disabled: return "Disabled";
    case UiStatus.pending: return "Pending";
    }
}

/// Semantic hue (theme token) for a status.
ColorRgba uiStatusColor(UiStatus s, const ref ThemeColors c) @safe @nogc pure nothrow
{
    final switch (s)
    {
    case UiStatus.neutral:
        return c.secondaryLabel;
    case UiStatus.active:
    case UiStatus.running:
    case UiStatus.ready:
    case UiStatus.success:
        return c.success;
    case UiStatus.info:
        return c.accent;
    case UiStatus.warning:
        return c.warning;
    case UiStatus.error:
        return c.destructive;
    case UiStatus.stopped:
        return c.warning;
    case UiStatus.disabled:
        return c.tertiaryLabel;
    case UiStatus.pending:
        return c.accent;
    }
}

private ColorRgba withAlpha(ColorRgba c, ubyte a) @safe @nogc pure nothrow
{
    return ColorRgba(c.r, c.g, c.b, a);
}

/// Tinted tag background for a status (translucent status hue over the surface).
ColorRgba uiStatusTagBackground(UiStatus s, const ref ThemeColors c) @safe @nogc pure nothrow
{
    if (s == UiStatus.neutral || s == UiStatus.disabled)
        return c.mutedBackground;
    return withAlpha(uiStatusColor(s, c), 48);
}

private void strokeCheck(ref DisplayList list, float cx, float cy, float r, float sw, ColorRgba col) @safe nothrow
{
    list.pathBegin();
    list.pathMoveTo(cx - r * 0.48f, cy + r * 0.02f);
    list.pathLineTo(cx - r * 0.12f, cy + r * 0.38f);
    list.pathLineTo(cx + r * 0.50f, cy - r * 0.34f);
    list.pathStroke(sw, col);
}

/// Status icon: a shape-coded glyph (not only color) for a `UiStatus`.
/// active/running/ready/success: disc + check; warning/stopped: triangle + bang;
/// error: disc + cross; info: disc + i; pending: ring + clock hands; disabled/neutral: ring + dash.
Widget StatusIcon(UiStatus status, float size = 16f) @safe
{
    auto g = Container().width(size).height(size);
    return hintCustomPaint(g, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        const c = tokens.colors;
        const col = uiStatusColor(status, c);
        const cx = x + w * 0.5f;
        const cy = y + h * 0.5f;
        const r = min(w, h) * 0.5f;
        const sw = max(1.3f, r * 0.2f);
        const onCol = c.windowBackground;
        final switch (status)
        {
        case UiStatus.active:
        case UiStatus.running:
        case UiStatus.ready:
        case UiStatus.success:
            list.fillCircle(cx, cy, r, col);
            strokeCheck(list, cx, cy, r, sw, onCol);
            if (status == UiStatus.active || status == UiStatus.running)
                list.strokeCircle(cx, cy, r + 1.5f, 1f, withAlpha(col, 110));
            break;
        case UiStatus.warning:
        case UiStatus.stopped:
            list.pathBegin();
            list.pathMoveTo(cx, cy - r);
            list.pathLineTo(cx + r, cy + r * 0.85f);
            list.pathLineTo(cx - r, cy + r * 0.85f);
            list.pathClose();
            if (status == UiStatus.warning)
                list.pathFill(col);
            else
                list.pathStroke(sw, col);
            const bang = status == UiStatus.warning ? onCol : col;
            list.line(cx, cy - r * 0.35f, cx, cy + r * 0.22f, sw, bang);
            list.fillCircle(cx, cy + r * 0.55f, sw * 0.55f, bang);
            break;
        case UiStatus.error:
            list.fillCircle(cx, cy, r, col);
            list.line(cx - r * 0.4f, cy - r * 0.4f, cx + r * 0.4f, cy + r * 0.4f, sw, onCol);
            list.line(cx + r * 0.4f, cy - r * 0.4f, cx - r * 0.4f, cy + r * 0.4f, sw, onCol);
            break;
        case UiStatus.info:
            list.fillCircle(cx, cy, r, col);
            list.fillCircle(cx, cy - r * 0.42f, sw * 0.55f, onCol);
            list.line(cx, cy - r * 0.1f, cx, cy + r * 0.48f, sw, onCol);
            break;
        case UiStatus.pending:
            list.strokeCircle(cx, cy, r - sw * 0.5f, sw, col);
            list.line(cx, cy, cx, cy - r * 0.5f, sw * 0.8f, col);
            list.line(cx, cy, cx + r * 0.38f, cy + r * 0.1f, sw * 0.8f, col);
            break;
        case UiStatus.neutral:
        case UiStatus.disabled:
            list.strokeCircle(cx, cy, r - sw * 0.5f, sw, col);
            list.line(cx - r * 0.42f, cy, cx + r * 0.42f, cy, sw, col);
            break;
        }
    });
}

/// Icon + label pair for inline status text (icon left of the text).
Widget StatusLabel(UiStatus status, const(char)[] text = null, float iconSize = 14f) @safe
{
    return HStack(StatusIcon(status, iconSize), Label(text.length ? text : uiStatusLabel(status), LabelStyle.secondary))
        .spacing(6)
        .alignItems(AlignItems.Center);
}

/// Status tag/pill that communicates status through its background color (no icon).
Widget StatusTag(const(char)[] text, UiStatus status) @safe
{
    auto tag = HStack(Label(text, LabelStyle.tertiary))
        .paddingXY(10, 4)
        .alignItems(AlignItems.Center);
    return hintCustomPaint(tag, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        // Painted before children, so the label stays on top.
        list.fillRoundedRect(x, y, w, h, h * 0.5f, uiStatusTagBackground(status, tokens.colors));
    });
}

// ---------------------------------------------------------------------------
// LED indicator
// ---------------------------------------------------------------------------

enum LedState : ubyte
{
    off,
    on,
    blinking,
}

/// Small round LED. `on` draws a lit lens with a soft glow; `off` draws a dim lens.
/// `blinking` alternates using the wall clock.
Widget LedIndicator(ColorRgba color, LedState state = LedState.on, float diameter = 8f) @safe
{
    import dui.anim : AnimationRegistry;
    LedState st = state;
    if (st == LedState.blinking)
        st = AnimationRegistry.shimmerPhase(1000f) < 0.5f ? LedState.on : LedState.off;
    const lit = st == LedState.on;
    const box = diameter + 4f; // room for glow
    auto g = Container().width(box).height(box);
    return hintCustomPaint(g, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        const cx = x + w * 0.5f;
        const cy = y + h * 0.5f;
        const r = diameter * 0.5f;
        if (lit)
        {
            list.fillCircle(cx, cy, r + 2f, withAlpha(color, 50));
            list.fillCircle(cx, cy, r, color);
            list.fillCircle(cx - r * 0.3f, cy - r * 0.3f, r * 0.32f, ColorRgba(255, 255, 255, 150));
        }
        else
        {
            list.fillCircle(cx, cy, r, withAlpha(color, 60));
            list.strokeCircle(cx, cy, r, 1f, tokens.colors.controlBorder);
        }
    });
}

/// LED colored by status, lit unless the status is neutral/disabled/stopped.
Widget StatusLed(UiStatus status, float diameter = 8f) @safe
{
    const off = status == UiStatus.neutral || status == UiStatus.disabled || status == UiStatus.stopped;
    auto led = Container().width(diameter + 4f).height(diameter + 4f);
    const st = status;
    return hintCustomPaint(led, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        const col = uiStatusColor(st, tokens.colors);
        const cx = x + w * 0.5f;
        const cy = y + h * 0.5f;
        const r = diameter * 0.5f;
        const isOff = st == UiStatus.neutral || st == UiStatus.disabled || st == UiStatus.stopped;
        if (!isOff)
        {
            list.fillCircle(cx, cy, r + 2f, withAlpha(col, 50));
            list.fillCircle(cx, cy, r, col);
            list.fillCircle(cx - r * 0.3f, cy - r * 0.3f, r * 0.32f, ColorRgba(255, 255, 255, 150));
        }
        else
        {
            list.fillCircle(cx, cy, r, withAlpha(col, 60));
            list.strokeCircle(cx, cy, r, 1f, tokens.colors.controlBorder);
        }
    });
}

/// One status readout: LED + "3 conditions" text. Clickable when `onClick` is set
/// (e.g. smooth-scroll to the matching section).
Widget LedStatusItem(UiStatus status, const(char)[] text, ClickHandler onClick = null) @safe
{
    auto item = HStack(StatusLed(status), Label(text, LabelStyle.secondary))
        .spacing(4)
        .paddingXY(8, 3)
        .alignItems(AlignItems.Center);
    if (onClick !is null)
        item = item.onClick(onClick).focusable(true).touchFriendly(true).cursor(CursorShape.Pointer);
    return hintSurface(item, SurfaceRole.muted, false, 10f);
}

/// Row of LED status items placed one after another (replaces a single grouped "a | b | c" tag).
Widget LedStatusStrip(Widget[] items...) @safe
{
    return HStack(items).spacing(6).alignItems(AlignItems.Center).flexWrap(FlexWrap.Wrap);
}

unittest
{
    assert(circularCheckDiameter(CircularCheckAlign.capHeight, 13f) > circularCheckDiameter(CircularCheckAlign.xHeight, 13f));
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;
    foreach (mode; [ThemeMode.light, ThemeMode.dark])
    {
        DuiApp app;
        app.init((ref UiBuilder ui) => VStack(
            CircularCheck("PATH cliff", true),
            CircularCheck("PATH cliff", false, CircularCheckAlign.xHeight),
            StatusIcon(UiStatus.warning),
            StatusLabel(UiStatus.active),
            StatusTag("Warning", UiStatus.warning),
            LedIndicator(circularCheckGreen, LedState.off),
            LedStatusStrip(LedStatusItem(UiStatus.warning, "1 condition"), LedStatusItem(UiStatus.active, "1 running"))
        ).spacing(6).padding(12), new SoftwareBackend(400, 300));
        app.theme.reset(mode);
        app.frame();
        bool sawGreen = false;
        foreach (ref cmd; app.dew.list.cmds)
            if (cmd.op == DrawOp.FillCircle && cmd.color == circularCheckGreen)
                sawGreen = true;
        assert(sawGreen, "checked circular check should paint a green disc");
    }
    auto light = Theme.light();
    assert(uiStatusColor(UiStatus.warning, light.tokens.colors) == light.tokens.colors.warning);
    assert(uiStatusTagBackground(UiStatus.warning, light.tokens.colors).a == 48);
}
