/// Status visuals, alerts, message cards, KPI stat cards, LEDs, circular checks, and step-flow arrows.
module dui.display.status;

import dew;
import dui.controls.button : IconLabelButton, StyledButton;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label;
import dui.icons_lucide : lucideExternalLink;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max, min;
import std.format : format;
import std.path : baseName;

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

enum AlertVariant : ubyte
{
    info,
    success,
    warning,
    destructive,
}

/// Inline status callout banner.
Widget Alert(const(char)[] title, const(char)[] message, AlertVariant variant = AlertVariant.info) @safe
{
    SurfaceRole role;
    final switch (variant)
    {
    case AlertVariant.info:
        role = SurfaceRole.alertInfo;
        break;
    case AlertVariant.success:
        role = SurfaceRole.alertSuccess;
        break;
    case AlertVariant.warning:
        role = SurfaceRole.alertWarning;
        break;
    case AlertVariant.destructive:
        role = SurfaceRole.alertDestructive;
        break;
    }
    return hintSurface(
        VStack(
            Label(title, LabelStyle.headline).wrap(true).width(Length.percent(100)),
            Label(message, LabelStyle.secondary).wrap(true).width(Length.percent(100))
        ).spacing(4).paddingXY(14, 10).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        role, true);
}

/// A button placed in a `MessageCard` footer.
struct MessageCardAction
{
    string label;
    ClickHandler onClick;
    bool primary = false;
}

private SurfaceRole roleFor(UiStatus s) @safe @nogc pure nothrow
{
    switch (s)
    {
    case UiStatus.warning:
    case UiStatus.stopped:
        return SurfaceRole.alertWarning;
    case UiStatus.error:
        return SurfaceRole.alertDestructive;
    case UiStatus.success:
    case UiStatus.active:
    case UiStatus.ready:
    case UiStatus.running:
        return SurfaceRole.alertSuccess;
    default:
        return SurfaceRole.alertInfo;
    }
}

/// Small colored message card with a status icon, wrapping text, and optional action buttons.
/// Replaces plaintext "[warning] ..." / "[info] ..." lines. `width` fixes the card width
/// (use at least `minWidth`); pass 0 to stretch. Cards in a wrapping row keep `minWidth`.
Widget MessageCard(UiStatus status, const(char)[] title, const(char)[] detail = null,
    MessageCardAction[] actions = null, float width = 280f, float minWidth = 220f) @trusted
{
    import dui.theme : ButtonVariant;
    Widget[] head = [
        StatusIcon(status, 16),
        Label(title, LabelStyle.headline).wrap(true).flexGrow(1),
    ];
    Widget[] k = [
        HStack(head).spacing(8).alignItems(AlignItems.Start).width(Length.percent(100)),
    ];
    if (detail.length)
        k ~= Label(detail, LabelStyle.secondary).wrap(true).width(Length.percent(100));
    if (actions.length)
    {
        Widget[] btns;
        foreach (a; actions)
            btns ~= StyledButton(a.label, a.primary ? ButtonVariant.secondary : ButtonVariant.bordered, a.onClick);
        k ~= HStack(btns).spacing(6).alignItems(AlignItems.Center).flexWrap(FlexWrap.Wrap);
    }
    auto body = VStack(k).spacing(6).padding(12).alignItems(AlignItems.Stretch);
    if (width > 0)
        body = body.width(width);
    else
        body = body.width(Length.percent(100));
    body = body.minWidth(minWidth);
    return hintSurface(body, roleFor(status), true, 8f).clipContent(true);
}

/// Scannable KPI metric card with label, prominent value, and optional detail line.
Widget MetricStatCard(
    const(char)[] label,
    const(char)[] value,
    const(char)[] detail = null,
    SurfaceRole surfaceRole = SurfaceRole.card
) @safe
{
    Widget[] kids = [
        Label(label, LabelStyle.tertiary),
        Label(value, LabelStyle.title1),
    ];
    if (detail.length)
        kids ~= Label(detail, LabelStyle.caption);
    return hintSurface(
        VStack(kids).spacing(4).padding(12).alignItems(AlignItems.Stretch),
        // No width 100% here: a percent width resolves against the whole row, so in an HStack each
        // card became as wide as the row and later cards were pushed out of view. Without it, a card
        // in a stretched VStack still fills the width, and in an HStack callers add .flexGrow(1).
        surfaceRole,
        true,
        10f
    );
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

    // Alert wraps long title/message cleanly inside narrow containers without overflowing right
    import dew.inspect : auditLayout, LayoutIssueKind;
    import dew.layout : layoutTree;
    DuiApp alertApp;
    alertApp.init((ref UiBuilder ui) => Alert(
        "Long diagnostic status heading that should wrap cleanly",
        "Detailed explanation with a very long URL https://example.com/some/very/deep/path/to/resource/report.html that must wrap inside its card.",
        AlertVariant.info
    ), new SoftwareBackend(260, 300));
    alertApp.dew.resize(260, 300);
    alertApp.frame();
    auto iss = auditLayout(alertApp.dew.ui.store, alertApp.dew.root, alertApp.dew.list);
    foreach (ref item; iss)
        assert(item.kind != LayoutIssueKind.textOverflowRight, item.detail);

    // Regression: Alert left accent bar must be clipped to the rounded corner (no corner bleed).
    auto sw = new SoftwareBackend(260, 120);
    DuiApp clipApp;
    NodeId alertNodeId;
    clipApp.init((ref UiBuilder ui) {
        auto card = Alert("WinGet Queue", "21 pending", AlertVariant.info);
        alertNodeId = card.id;
        return VStack(card).padding(10).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    }, sw);
    clipApp.theme.reset(ThemeMode.dark);
    clipApp.dew.resize(260, 120);
    clipApp.frame();
    const an = clipApp.dew.ui.store[alertNodeId];
    const int cardX = cast(int)(an.x + 0.5f);
    const int cardY = cast(int)(an.y + 0.5f);
    const int cardMidY = cast(int)(an.y + an.h * 0.5f);
    ColorRgba sample(int px, int py)
    {
        const size_t off = (cast(size_t) py * 260 + cast(size_t) px) * 4;
        return ColorRgba(sw.pixels[off], sw.pixels[off + 1], sw.pixels[off + 2], sw.pixels[off + 3]);
    }
    const bgCol = clipApp.theme.current.colors.windowBackground;
    const accentCol = clipApp.theme.current.colors.focusRing;
    const pCorner = sample(cardX, cardY);
    const pOldSpill = sample(cardX, cardY + 3);
    const pInsideBar = sample(cardX + 1, cardMidY);
    assert(pCorner.r == bgCol.r && pCorner.g == bgCol.g && pCorner.b == bgCol.b,
        "Alert top-left corner pixel must remain window background");
    assert(pOldSpill.r == bgCol.r && pOldSpill.g == bgCol.g && pOldSpill.b == bgCol.b,
        "Alert left bar must not bleed outside rounded corner at (cardX, cardY + 3)");
    assert(pInsideBar.r == accentCol.r && pInsideBar.g == accentCol.g && pInsideBar.b == accentCol.b,
        "Alert left accent bar must render inside the card edge");

    // Hosts such as PkgPublish apply ClipPush as a rectangle and ignore cornerRadius.
    foreach (ref cmd; clipApp.dew.list.cmds)
        if (cmd.op == DrawOp.ClipPush)
            cmd.cornerRadius = 0;
    auto swRect = new SoftwareBackend(260, 120);
    swRect.present(clipApp.dew.list, 260, 120);
    ColorRgba sampleRect(int px, int py)
    {
        const size_t off = (cast(size_t) py * 260 + cast(size_t) px) * 4;
        return ColorRgba(swRect.pixels[off], swRect.pixels[off + 1], swRect.pixels[off + 2], swRect.pixels[off + 3]);
    }
    const pRectCorner = sampleRect(cardX, cardY);
    const pRectSpill = sampleRect(cardX, cardY + 3);
    const pRectBar = sampleRect(cardX + 1, cardMidY);
    assert(pRectCorner.r == bgCol.r && pRectCorner.g == bgCol.g && pRectCorner.b == bgCol.b,
        "Alert top-left corner must stay clear when the host clip is rectangular");
    assert(pRectSpill.r == bgCol.r && pRectSpill.g == bgCol.g && pRectSpill.b == bgCol.b,
        "Alert left bar must stay inside the rounded corner when the host clip is rectangular");
    assert(pRectBar.r == accentCol.r && pRectBar.g == accentCol.g && pRectBar.b == accentCol.b,
        "Alert left accent bar must still render inside the card when the host clip is rectangular");
}

// ---------------------------------------------------------------------------
// Config validation status alerts (pure UI — no RPC/SHM/editor launching here)
// ---------------------------------------------------------------------------

/// Plain UI display data for an invalid config entry notice.
/// Transport, file watching, SQLite storage, and editor launching live outside DUI (e.g. `uniconfig-core`).
struct ConfigIssueNotice
{
    string filePath;
    string fieldPath;
    uint lineNumber;
    uint columnNumber;
    string code;
    string message;
    string severity = "error";
}

/// Compact error status alert placed under an invalid setting row.
/// Invokes `onOpenLine` when the user clicks to open the flagged file/line in their editor.
Widget ConfigFieldInvalidAlert(const ref ConfigIssueNotice notice, ClickHandler onOpenLine = null) @trusted
{
    const bool hasLine = notice.lineNumber > 0;
    const title = hasLine
        ? format("Invalid configuration (line %u)", notice.lineNumber)
        : "Invalid configuration";
    const btnLabel = hasLine
        ? format("Open line %u in editor", notice.lineNumber)
        : "Open file in editor";

    Widget[] hdr = [
        StatusIcon(UiStatus.error, 14),
        Label(title, LabelStyle.headline).margin(0),
        notice.code.length ? Badge(notice.code, BadgeVariant.destructive) : Spacer(0),
        Spacer(),
    ];
    if (onOpenLine !is null)
        hdr ~= IconLabelButton(lucideExternalLink(), btnLabel, onOpenLine, ButtonVariant.bordered).margin(0);

    Widget[] kids = [
        HStack(hdr).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center),
    ];
    if (notice.message.length)
        kids ~= Label(notice.message, LabelStyle.caption).wrap(true).width(Length.percent(100)).margin(0);

    return hintSurface(
        VStack(kids).spacing(4).paddingXY(10, 8)
            .width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);
}

/// Top-of-Settings status alert banner listing all invalid config entries with click-to-open callbacks.
Widget ConfigInvalidSummaryBanner(const(ConfigIssueNotice)[] notices,
    void delegate(const ref ConfigIssueNotice) @safe onOpenNotice = null) @trusted
{
    if (!notices.length)
        return Spacer(0);

    const header = notices.length == 1
        ? "1 invalid configuration entry was ignored — last valid value remains active."
        : format("%u invalid configuration entries were ignored — last valid values remain active.", notices.length);

    Widget[] rows = [
        HStack(
            StatusIcon(UiStatus.error, 16),
            Label(header, LabelStyle.headline).wrap(true).flexGrow(1).margin(0),
            Badge("Invalid Config", BadgeVariant.destructive)
        ).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center),
    ];

    foreach (ref item; notices)
    {
        const copyItem = item;
        const fieldText = copyItem.fieldPath.length ? copyItem.fieldPath : baseName(copyItem.filePath);
        const lineText = copyItem.lineNumber > 0 ? format("line %u", copyItem.lineNumber) : "file";
        const btnLabel = copyItem.lineNumber > 0 ? format("Open line %u", copyItem.lineNumber) : "Open file";
        Widget[] rowKids = [
            Badge(lineText, BadgeVariant.outline),
            Label(fieldText ~ ": " ~ copyItem.message, LabelStyle.caption).wrap(true).flexGrow(1).margin(0),
        ];
        if (onOpenNotice !is null)
        {
            ClickHandler onClick = () @trusted { onOpenNotice(copyItem); };
            rowKids ~= StyledButton(btnLabel, ButtonVariant.bordered, onClick).margin(0);
        }
        rows ~= HStack(rowKids).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center);
    }

    return hintSurface(
        VStack(rows).spacing(6).padding(12)
            .width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);
}

/// Wrap any setting row so invalid-config notices appear automatically directly beneath it.
Widget SettingRowWithValidation(Widget settingRow, const(ConfigIssueNotice)[] notices,
    ClickHandler onOpenLine = null) @trusted
{
    if (!notices.length)
        return settingRow;
    Widget[] kids = [settingRow];
    foreach (ref n; notices)
        kids ~= ConfigFieldInvalidAlert(n, onOpenLine);
    return VStack(kids).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

unittest
{
    import dew.dsl : beginUi, UiBuilder;

    UiBuilder b;
    beginUi(b);
    ConfigIssueNotice n = ConfigIssueNotice(
        `C:\demo\settings.json`, "window.opacity", 4, 5, "below_minimum", "Value below minimum", "error");
    bool clicked = false;
    auto alertW = ConfigFieldInvalidAlert(n, () @safe { clicked = true; });
    assert(alertW.id.valid);
    auto bannerW = ConfigInvalidSummaryBanner([n], (const ref ConfigIssueNotice x) @safe {
        assert(x.lineNumber == 4);
    });
    assert(bannerW.id.valid);
    auto wrapped = SettingRowWithValidation(Label("Opacity", LabelStyle.body), [n]);
    assert(wrapped.id.valid);
    auto clean = SettingRowWithValidation(Label("Opacity", LabelStyle.body), null);
    assert(clean.id.valid);
    assert(!clicked);
}
