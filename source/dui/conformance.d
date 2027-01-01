/// UI conformance snapshot adapter exporting laid-out `DuiApp` scenes and `ThemeTokens`
/// to `dev-centr/ui-check` JSON snapshots (compatible with `--profile dui`).
module dui.conformance;

import dew;
import dew.inspect : auditLayout, LayoutIssue, LayoutIssueKind;
import dew.layout : measureText, wrapTextLines;
import dui.app : DuiApp;
import dui.color : applyChromaToLuma, contrastRatio;
import dui.theme : ButtonVariant, ChromaAccent, ChromaTarget, LabelStyle, Theme, ThemeColors, ThemeMode, ThemeTokens, tintedControlPaint;
import dui.theme_paint : NodePaintHint, paintThemedTree, PaintInteractionState, SurfaceRole;
import std.algorithm : max, min;
import std.array : Appender, appender;
import std.conv : to;
import std.format : format;
import std.math : ceil, isFinite, round;

/// Options controlling what `exportUiCheckSnapshotJson` emits into a `ui-check` snapshot.
struct UiCheckSnapshotOptions
{
    string page = "view";
    string scheme = "";
    string mode = "";
    string state = "default";
    string pageClass = "workspace";
    string[] declaredSchemes = ["light", "dark"];
    bool includeTokenPairs = true;
    bool includeDisplayListPairs = true;
    bool includeFocusChecks = true;
    bool includeHoverProbes = false;
}

/// Convert `ColorRgba` blended over an opaque `bg` to lowercase `#rrggbb`.
string toHexRgb(ColorRgba c, ColorRgba bg = ColorRgba.rgb(255, 255, 255)) @safe pure nothrow
{
    ColorRgba blended = c;
    if (c.a < 255)
    {
        const float a = cast(float) c.a / 255.0f;
        const float inv = 1.0f - a;
        blended.r = cast(ubyte) clampByte(c.r * a + bg.r * inv);
        blended.g = cast(ubyte) clampByte(c.g * a + bg.g * inv);
        blended.b = cast(ubyte) clampByte(c.b * a + bg.b * inv);
        blended.a = 255;
    }
    static immutable char[16] hex = "0123456789abcdef";
    char[7] buf;
    buf[0] = '#';
    buf[1] = hex[blended.r >> 4];
    buf[2] = hex[blended.r & 0x0F];
    buf[3] = hex[blended.g >> 4];
    buf[4] = hex[blended.g & 0x0F];
    buf[5] = hex[blended.b >> 4];
    buf[6] = hex[blended.b & 0x0F];
    return buf.idup;
}

private float clampByte(float v) @safe @nogc pure nothrow
{
    if (v < 0f)
        return 0f;
    if (v > 255f)
        return 255f;
    return v + 0.5f;
}

private ColorRgba blendOver(ColorRgba fg, ColorRgba bg) @safe @nogc pure nothrow
{
    if (fg.a == 255)
        return fg;
    if (fg.a == 0)
        return bg;
    const float a = cast(float) fg.a / 255.0f;
    const float inv = 1.0f - a;
    return ColorRgba(
        cast(ubyte) clampByte(fg.r * a + bg.r * inv),
        cast(ubyte) clampByte(fg.g * a + bg.g * inv),
        cast(ubyte) clampByte(fg.b * a + bg.b * inv),
        255);
}

private ColorRgba lerpRgb(ColorRgba a, ColorRgba b, float t) @safe @nogc pure nothrow
{
    if (t <= 0f)
        return a;
    if (t >= 1f)
        return b;
    return ColorRgba(
        cast(ubyte) clampByte(a.r + (b.r - a.r) * t),
        cast(ubyte) clampByte(a.g + (b.g - a.g) * t),
        cast(ubyte) clampByte(a.b + (b.b - a.b) * t),
        255);
}

private ChromaAccent effectiveChroma(const ref NodePaintHint h, const ref ThemeTokens tokens) @safe @nogc pure nothrow
{
    return h.chromaOverride.enabled ? h.chromaOverride : tokens.chroma;
}

private void appendEscaped(ref Appender!string buf, const(char)[] s) @safe
{
    buf ~= '"';
    foreach (char ch; s)
    {
        switch (ch)
        {
        case '"':
            buf ~= `\"`;
            break;
        case '\\':
            buf ~= `\\`;
            break;
        case '\n':
            buf ~= `\n`;
            break;
        case '\r':
            buf ~= `\r`;
            break;
        case '\t':
            buf ~= `\t`;
            break;
        default:
            if (cast(ubyte) ch < 0x20)
                buf ~= format(`\u%04x`, cast(ubyte) ch);
            else
                buf ~= ch;
            break;
        }
    }
    buf ~= '"';
}

private struct TokenPairDef
{
    string name;
    string fgToken;
    string bgToken;
    ColorRgba fg;
    ColorRgba bg;
    string kind;
    float fontSize = 13f;
    int fontWeight = 400;
}

/// Collect canonical semantic token pairs from `ThemeTokens` for contrast verification.
TokenPairDef[] collectThemeTokenPairs(const ref ThemeTokens tokens) @safe
{
    const c = tokens.colors;
    const bgWin = blendOver(c.windowBackground, ColorRgba.rgb(255, 255, 255));
    const bgCard = blendOver(c.cardBackground, bgWin);
    const bgGroup = blendOver(c.groupedBackground, bgWin);
    const bgSide = blendOver(c.sidebarBackground, bgWin);
    const bgBar = blendOver(c.toolbarBackground, bgWin);
    const bgCtrl = blendOver(c.controlBackground, bgWin);
    const bgAcc = blendOver(c.accent, bgWin);
    const bgDest = blendOver(c.destructive, bgWin);
    const bgSel = blendOver(c.selectedContentBackground, bgWin);

    return [
        // Primary text pairs
        TokenPairDef("label on windowBackground", "label", "windowBackground", c.label, bgWin, "text", 13f, 400),
        TokenPairDef("label on cardBackground", "label", "cardBackground", c.label, bgCard, "text", 13f, 400),
        TokenPairDef("label on groupedBackground", "label", "groupedBackground", c.label, bgGroup, "text", 13f, 400),
        TokenPairDef("label on sidebarBackground", "label", "sidebarBackground", c.label, bgSide, "text", 13f, 400),
        TokenPairDef("label on toolbarBackground", "label", "toolbarBackground", c.label, bgBar, "text", 13f, 400),
        TokenPairDef("label on controlBackground", "label", "controlBackground", c.label, bgCtrl, "text", 13f, 400),
        TokenPairDef("settingLabel on cardBackground", "settingLabel", "cardBackground", c.settingLabel, bgCard, "text", 13f, 600),
        TokenPairDef("secondaryLabel on windowBackground", "secondaryLabel", "windowBackground", c.secondaryLabel, bgWin, "text", 12f, 400),
        TokenPairDef("secondaryLabel on cardBackground", "secondaryLabel", "cardBackground", c.secondaryLabel, bgCard, "text", 12f, 400),
        TokenPairDef("secondaryLabel on sidebarBackground", "secondaryLabel", "sidebarBackground", c.secondaryLabel, bgSide, "text", 12f, 400),
        TokenPairDef("onAccent on accent", "onAccent", "accent", c.onAccent, bgAcc, "text", 13f, 700),
        TokenPairDef("onDestructive on destructive", "onDestructive", "destructive", c.onDestructive, bgDest, "text", 13f, 700),
        TokenPairDef("label on tinted accent control", "label", "tintedAccent", c.label,
            blendOver(tintedControlPaint(c, c.accent).bg, bgWin), "text", 13f, 700),
        TokenPairDef("label on tinted destructive control", "label", "tintedDestructive", c.label,
            blendOver(tintedControlPaint(c, c.destructive).bg, bgWin), "text", 13f, 700),
        TokenPairDef("selectedText on selectedContentBackground", "selectedText", "selectedContentBackground", c.selectedText, bgSel, "text", 13f, 400),
        TokenPairDef("link on windowBackground", "link", "windowBackground", c.link, bgWin, "text", 13f, 400),
        TokenPairDef("link on cardBackground", "link", "cardBackground", c.link, bgCard, "text", 13f, 400),
        // Non-text boundary pairs (3:1)
        TokenPairDef("focusRing on windowBackground", "focusRing", "windowBackground", c.focusRing, bgWin, "boundary", 0f, 400),
        TokenPairDef("focusRing on cardBackground", "focusRing", "cardBackground", c.focusRing, bgCard, "boundary", 0f, 400),
        TokenPairDef("checkboxStroke on windowBackground", "checkboxStroke", "windowBackground", c.checkboxStroke, bgWin, "boundary", 0f, 400),
        TokenPairDef("switchTrackOn on windowBackground", "switchTrackOn", "windowBackground", c.switchTrackOn, bgWin, "boundary", 0f, 400),
    ];
}

private void appendTokenPairsJson(ref Appender!string buf, const ref ThemeTokens tokens) @safe
{
    auto pairs = collectThemeTokenPairs(tokens);
    buf ~= `"tokens":[`;
    foreach (i, ref p; pairs)
    {
        if (i > 0)
            buf ~= ',';
        buf ~= `{"name":`;
        appendEscaped(buf, p.name);
        buf ~= `,"fgToken":`;
        appendEscaped(buf, p.fgToken);
        buf ~= `,"bgToken":`;
        appendEscaped(buf, p.bgToken);
        buf ~= `,"fg":`;
        appendEscaped(buf, toHexRgb(p.fg, p.bg));
        buf ~= `,"bg":`;
        appendEscaped(buf, toHexRgb(p.bg));
        buf ~= `,"kind":`;
        appendEscaped(buf, p.kind);
        if (p.fontSize > 0)
            buf ~= format(`,"fontSize":%.1f,"fontWeight":%d`, p.fontSize, p.fontWeight);
        buf ~= '}';
    }
    buf ~= ']';
}

/// Export a lightweight color/token-only `ui-check` JSON snapshot for auditing a `ThemeTokens` preset.
string exportThemeTokensSnapshotJson(const ref ThemeTokens tokens, string scheme, string mode,
    string page = "tokens", string[] declaredSchemes = ["light", "dark"]) @safe
{
    auto buf = appender!string();
    buf ~= `{"kind":"rendered","page":`;
    appendEscaped(buf, page);
    buf ~= `,"scheme":`;
    appendEscaped(buf, scheme);
    buf ~= `,"mode":`;
    appendEscaped(buf, mode);
    buf ~= `,"state":"default","width":1280,"height":800,"pageClass":"workspace","declaredSchemes":[`;
    foreach (i, s; declaredSchemes)
    {
        if (i > 0)
            buf ~= ',';
        appendEscaped(buf, s);
    }
    buf ~= `],"nodes":[],`;
    appendTokenPairsJson(buf, tokens);
    buf ~= '}';
    return buf.data;
}

private struct SurfaceFillResult
{
    bool opaque;
    ColorRgba color;
}

private SurfaceFillResult surfaceBgFor(const ref Node n, const ref NodePaintHint h,
    const ref ThemeTokens tokens, ColorRgba parentBg) @safe @nogc pure nothrow
{
    const c = tokens.colors;
    switch (h.surfaceRole)
    {
    case SurfaceRole.window:
        return SurfaceFillResult(true, blendOver(c.windowBackground, parentBg));
    case SurfaceRole.card:
    case SurfaceRole.dialogSurface:
        return SurfaceFillResult(true, blendOver(c.cardBackground, parentBg));
    case SurfaceRole.sidebar:
        return SurfaceFillResult(true, blendOver(c.sidebarBackground, parentBg));
    case SurfaceRole.toolbar:
    case SurfaceRole.titleBar:
        return SurfaceFillResult(true, blendOver(c.toolbarBackground, parentBg));
    case SurfaceRole.popover:
        return SurfaceFillResult(true, blendOver(c.popoverBackground, parentBg));
    case SurfaceRole.muted:
    case SurfaceRole.badge:
        return SurfaceFillResult(true, blendOver(c.mutedBackground, parentBg));
    case SurfaceRole.badgeAccent:
        return SurfaceFillResult(true, blendOver(tintedControlPaint(c, c.accent).bg, parentBg));
    case SurfaceRole.progressFill:
    case SurfaceRole.tooltip:
        return SurfaceFillResult(true, blendOver(c.accent, parentBg));
    case SurfaceRole.badgeDestructive:
        return SurfaceFillResult(true, blendOver(tintedControlPaint(c, c.destructive).bg, parentBg));
    case SurfaceRole.listRowSelected:
        {
            const effC = effectiveChroma(h, tokens);
            const selBg = (effC.enabled && (effC.targets & ChromaTarget.selection))
                ? applyChromaToLuma(c.selectedContentBackground, effC.chroma, effC.strength * 0.55f)
                : c.selectedContentBackground;
            return SurfaceFillResult(true, blendOver(selBg, parentBg));
        }
    case SurfaceRole.tabActive:
    case SurfaceRole.controlButton:
        return SurfaceFillResult(true, blendOver(c.controlBackground, parentBg));
    case SurfaceRole.switchTrackOff:
        return SurfaceFillResult(true, blendOver(c.switchTrackOff, parentBg));
    case SurfaceRole.switchTrackOn:
        return SurfaceFillResult(true, blendOver(c.switchTrackOn, parentBg));
    case SurfaceRole.switchThumb:
        return SurfaceFillResult(true, blendOver(c.switchThumb, parentBg));
    case SurfaceRole.alertInfo:
        return SurfaceFillResult(true, blendOver(c.alertInfoBg, parentBg));
    case SurfaceRole.alertSuccess:
        return SurfaceFillResult(true, blendOver(c.alertSuccessBg, parentBg));
    case SurfaceRole.alertWarning:
        return SurfaceFillResult(true, blendOver(c.alertWarningBg, parentBg));
    case SurfaceRole.alertDestructive:
        return SurfaceFillResult(true, blendOver(c.alertDestructiveBg, parentBg));
    case SurfaceRole.none:
        if (n.fillBackground)
            return SurfaceFillResult(true, blendOver(n.bgColor, parentBg));
        return SurfaceFillResult(false, parentBg);
    default:
        return SurfaceFillResult(false, parentBg);
    }
}

private ColorRgba labelColorForStyle(LabelStyle s, const ref ThemeColors c) @safe @nogc pure nothrow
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

private void resolveButtonColors(const ref Node n, const ref NodePaintHint h,
    const ref ThemeTokens tokens, ColorRgba parentBg, out ColorRgba fg, out ColorRgba bg, out bool hasBg) @safe @nogc pure nothrow
{
    const c = tokens.colors;
    const variant = h.hasButtonVariant ? h.buttonVariant : ButtonVariant.accent;
    if (h.disabled)
    {
        hasBg = variant != ButtonVariant.plain && variant != ButtonVariant.link;
        bg = hasBg ? blendOver(c.disabledBackground, parentBg) : parentBg;
        fg = blendOver(c.disabledLabel, bg);
        return;
    }
    final switch (variant)
    {
    case ButtonVariant.accent:
        {
            hasBg = true;
            ColorRgba tint = c.accent;
            const effAccent = effectiveChroma(h, tokens);
            if (effAccent.enabled && (effAccent.targets & ChromaTarget.fill))
                tint = applyChromaToLuma(tint, effAccent.chroma, effAccent.strength * 0.85f);
            auto paint = tintedControlPaint(c, tint);
            bg = paint.bg;
            fg = paint.fg;
        }
        break;
    case ButtonVariant.secondary:
        hasBg = true;
        bg = h.selected ? c.selectedContentBackground : c.mutedBackground;
        fg = h.selected ? c.selectedText : c.label;
        break;
    case ButtonVariant.destructive:
        {
            hasBg = true;
            auto paint = tintedControlPaint(c, c.destructive);
            bg = paint.bg;
            fg = paint.fg;
        }
        break;
    case ButtonVariant.plain:
        hasBg = h.selected;
        bg = h.selected ? c.selectedContentBackground : parentBg;
        fg = h.selected ? c.selectedText : c.label;
        break;
    case ButtonVariant.bordered:
        hasBg = true;
        bg = h.selected ? c.selectedContentBackground
            : (h.surfaceRole == SurfaceRole.card ? c.cardBackground : c.controlBackground);
        fg = h.selected ? c.selectedText : c.label;
        break;
    case ButtonVariant.segmented:
        hasBg = true;
        bg = h.selected ? c.controlBackground : c.mutedBackground;
        fg = h.selected ? c.label : c.secondaryLabel;
        break;
    case ButtonVariant.link:
        hasBg = false;
        bg = parentBg;
        fg = h.selected ? c.link : c.secondaryLabel;
        break;
    }
    const effC = effectiveChroma(h, tokens);
    if (effC.enabled)
    {
        if (effC.targets & ChromaTarget.text)
            fg = applyChromaToLuma(fg, effC.chroma, effC.strength * 0.85f);
        if (hasBg && (effC.targets & ChromaTarget.fill) && h.selected && variant != ButtonVariant.accent)
            bg = applyChromaToLuma(bg, effC.chroma, effC.strength * 0.85f);
    }
    bg = blendOver(bg, parentBg);
    fg = blendOver(fg, bg);
}

private struct ClipRect
{
    float x, y, r, b;
    bool active;
}

private ClipRect intersectClip(ClipRect cur, float x, float y, float w, float h) @safe @nogc pure nothrow
{
    if (!cur.active)
        return ClipRect(x, y, x + w, y + h, true);
    return ClipRect(
        max(cur.x, x),
        max(cur.y, y),
        min(cur.r, x + w),
        min(cur.b, y + h),
        true);
}

private bool isClippedOut(ClipRect clip, float x, float y, float w, float h) @safe @nogc pure nothrow
{
    if (!clip.active || w <= 0 || h <= 0)
        return false;
    return (x + w > clip.r + 1.5f) || (x < clip.x - 1.5f) || (y + h > clip.b + 1.5f) || (y < clip.y - 1.5f);
}

private string nodeIdStr(ref NodeStore store, NodeId id) @safe
{
    ref Node n = store[id];
    if (n.anchorId.length)
        return format("%s#%u", n.anchorId, id.index);
    if (n.focusKey.length)
        return format("%s#%u", n.focusKey, id.index);
    if (n.text.length)
    {
        auto t = n.text.length > 28 ? n.text[0 .. 28] : n.text;
        return format("%s\"%s\"#%u", to!string(n.kind), t, id.index);
    }
    return format("%s#%u", to!string(n.kind), id.index);
}

private bool isInteractiveNode(const ref Node n, const ref NodePaintHint h) @safe @nogc pure nothrow
{
    if (n.kind == NodeKind.Button || n.kind == NodeKind.CheckBox || n.kind == NodeKind.TextField)
        return true;
    return n.onClick !is null || h.disabled;
}

private bool isGroupChild(const ref Node n, const ref NodePaintHint h, bool parentIsGroup) @safe @nogc pure nothrow
{
    if (parentIsGroup)
        return true;
    if (h.hasButtonVariant && h.buttonVariant == ButtonVariant.segmented)
        return true;
    if (h.surfaceRole == SurfaceRole.tabActive || h.surfaceRole == SurfaceRole.tabInactive
        || h.surfaceRole == SurfaceRole.listRow || h.surfaceRole == SurfaceRole.listRowSelected)
        return true;
    return false;
}

private bool isGroupContainer(const ref Node n, const ref NodePaintHint h) @safe @nogc pure nothrow
{
    if (n.anchorId == "compound-toggle-group")
        return true;
    if (n.focusKey.length >= 4 && (n.focusKey == "theme-sync-mode" || n.focusKey == "segmented"))
        return true;
    if (h.surfaceRole == SurfaceRole.muted && n.kind == NodeKind.HStack && n.spacing <= 4.5f)
        return true;
    return false;
}

private long estimateIntrinsicWidth(ref NodeStore store, NodeId id, const ref ThemeTokens tokens) @safe
{
    ref Node n = store[id];
    const fam = n.fontFamily.length ? n.fontFamily : tokens.metrics.fontFamily;
    switch (n.kind)
    {
    case NodeKind.Button:
        {
            const float tw = ceil(measureText(n.text, n.fontSize, n.bold, fam));
            return cast(long) ceil(tw + n.padX * 2f + 16f);
        }
    case NodeKind.CheckBox:
        {
            const float tw = ceil(measureText(n.text, n.fontSize, n.bold, fam));
            return cast(long) ceil(22f + 8f + tw + n.padX * 2f);
        }
    case NodeKind.Text:
        return cast(long) ceil(measureText(n.text, n.fontSize, n.bold, fam) + n.padX * 2f);
    case NodeKind.Icon:
        return cast(long) ceil(n.iconSize + n.padX * 2f);
    case NodeKind.HStack:
        {
            if (n.width.kind != Length.Kind.Auto || n.flexGrow > 0)
                return -1;
            float sum = n.padX * 2f;
            size_t count = 0;
            for (auto c = n.firstChild; c.valid; c = store[c].nextSibling)
            {
                auto cw = estimateIntrinsicWidth(store, c, tokens);
                if (cw <= 0)
                    cw = cast(long) ceil(max(0f, store[c].w));
                sum += cw;
                count++;
            }
            if (count > 1)
                sum += n.spacing * (count - 1);
            return count > 0 ? cast(long) ceil(sum) : -1;
        }
    default:
        return -1;
    }
}

private string roleForNode(const ref Node n, const ref NodePaintHint h, bool interactive) @safe @nogc pure nothrow
{
    if (interactive)
    {
        if (h.hasButtonVariant && h.buttonVariant == ButtonVariant.link)
            return "link";
        if (n.kind == NodeKind.Button || n.kind == NodeKind.CheckBox || n.kind == NodeKind.TextField)
            return "control";
        return "control";
    }
    switch (n.kind)
    {
    case NodeKind.Text:
        return "text";
    case NodeKind.Icon:
        return "icon";
    default:
        return "container";
    }
}

private struct FilledRectCmd
{
    float x, y, r, b;
    ColorRgba color;
}

private void collectDisplayListColorPairs(const ref DisplayList list, ColorRgba clearBg,
    ref Appender!string buf, ref bool needComma) @safe
{
    FilledRectCmd[] fills;
    fills.reserve(list.cmds.length);
    size_t idx = 0;
    foreach (ref cmd; list.cmds)
    {
        if (cmd.op == DrawOp.FillRect || cmd.op == DrawOp.FillRoundedRect)
        {
            if (cmd.color.a > 0 && cmd.w > 4f && cmd.h > 4f)
            {
                const bgBase = fills.length ? fills[$ - 1].color : clearBg;
                auto resolved = blendOver(cmd.color, bgBase);
                // Find the tightest enclosing rect underneath for alpha compositing accuracy.
                foreach_reverse (ref f; fills)
                {
                    if (cmd.x >= f.x - 1f && cmd.y >= f.y - 1f && cmd.x + cmd.w <= f.r + 1f && cmd.y + cmd.h <= f.b + 1f)
                    {
                        resolved = blendOver(cmd.color, f.color);
                        break;
                    }
                }
                fills ~= FilledRectCmd(cmd.x, cmd.y, cmd.x + cmd.w, cmd.y + cmd.h, resolved);
            }
        }
        else if (cmd.op == DrawOp.TextRun && cmd.text.length)
        {
            ColorRgba bg = clearBg;
            foreach_reverse (ref f; fills)
            {
                if (cmd.x >= f.x - 2f && cmd.y >= f.y - 2f && cmd.x <= f.r + 2f && cmd.y <= f.b + 2f)
                {
                    bg = f.color;
                    break;
                }
            }
            const fg = blendOver(cmd.color, bg);
            if (needComma)
                buf ~= ',';
            needComma = true;
            auto snippet = cmd.text.length > 24 ? cmd.text[0 .. 24] : cmd.text;
            buf ~= `{"kind":"text","selector":`;
            appendEscaped(buf, format("textrun#%u:\"%s\"", idx, snippet));
            buf ~= `,"fg":`;
            appendEscaped(buf, toHexRgb(fg));
            buf ~= `,"bg":`;
            appendEscaped(buf, toHexRgb(bg));
            buf ~= format(`,"fontSize":%.1f,"fontWeight":%d,"isLargeText":%s}`,
                cmd.fontSize, cmd.bold ? 700 : 400,
                (cmd.fontSize >= 24f || (cmd.bold && cmd.fontSize >= 18.66f)) ? "true" : "false");
            idx++;
        }
    }
}

private struct IssueIndex
{
    bool childOverflow;
    string childOverflowDetail;
    bool tightPadding;
    string tightPaddingDetail;
    bool zeroSized;
    bool textOverflowRight;
    bool textOverflowBottom;
}

/// Export a complete `ui-check` JSON snapshot from a laid-out `DuiApp`.
string exportUiCheckSnapshotJson(ref DuiApp app, UiCheckSnapshotOptions opts = UiCheckSnapshotOptions.init) @trusted
{
    const tokens = app.theme.current;
    const mode = opts.mode.length ? opts.mode : (app.theme.mode == ThemeMode.dark ? "dark" : "light");
    const scheme = opts.scheme.length ? opts.scheme : (app.theme.activePackId.length ? app.theme.activePackId : mode);
    const auto issues = auditLayout(app.dew.ui.store, app.dew.root, app.dew.list);

    IssueIndex[uint] issueMap;
    foreach (ref iss; issues)
    {
        auto slot = iss.node.index in issueMap;
        if (slot is null)
        {
            issueMap[iss.node.index] = IssueIndex.init;
            slot = iss.node.index in issueMap;
        }
        final switch (iss.kind)
        {
        case LayoutIssueKind.childOverflowParent:
            slot.childOverflow = true;
            slot.childOverflowDetail = iss.detail;
            break;
        case LayoutIssueKind.tightHorizontalPadding:
            slot.tightPadding = true;
            slot.tightPaddingDetail = iss.detail;
            break;
        case LayoutIssueKind.zeroSizedVisible:
            slot.zeroSized = true;
            break;
        case LayoutIssueKind.textOverflowRight:
            slot.textOverflowRight = true;
            break;
        case LayoutIssueKind.textOverflowBottom:
            slot.textOverflowBottom = true;
            break;
        }
    }

    auto buf = appender!string();
    buf ~= `{"kind":"rendered","page":`;
    appendEscaped(buf, opts.page);
    buf ~= `,"scheme":`;
    appendEscaped(buf, scheme);
    buf ~= `,"mode":`;
    appendEscaped(buf, mode);
    buf ~= `,"state":`;
    appendEscaped(buf, opts.state);
    buf ~= `,"pageClass":`;
    appendEscaped(buf, opts.pageClass);
    buf ~= format(`,"width":%d,"height":%d,"viewport":{"width":%d,"height":%d},"canScrollX":false,"declaredSchemes":[`,
        cast(long) round(app.dew.width), cast(long) round(app.dew.height),
        cast(long) round(app.dew.width), cast(long) round(app.dew.height));
    foreach (i, s; opts.declaredSchemes)
    {
        if (i > 0)
            buf ~= ',';
        appendEscaped(buf, s);
    }
    buf ~= `],"nodes":[`;

    bool firstNode = true;
    const winBg = blendOver(tokens.colors.windowBackground, ColorRgba.rgb(255, 255, 255));

    void walk(NodeId id, string parentId, ColorRgba parentBg, bool inScroll, ClipRect clip, bool parentIsGroup,
        bool parentDisabled, SurfaceRole parentSurface)
    {
        if (!id.valid || id.index >= app.dew.ui.store.length)
            return;
        ref Node n = app.dew.ui.store[id];
        const hint = app.paintHints.lookup(id);
        const idStr = nodeIdStr(app.dew.ui.store, id);
        const bool isScroll = n.kind == NodeKind.ScrollView;
        const bool interactive = isInteractiveNode(n, hint);
        const bool disabled = hint.disabled || parentDisabled;
        const bool grpChild = isGroupChild(n, hint, parentIsGroup);
        const bool grpHere = parentIsGroup || isGroupContainer(n, hint);
        const auto iss = id.index in issueMap;

        const surf = surfaceBgFor(n, hint, tokens, parentBg);
        ColorRgba nodeBg = surf.color;
        ColorRgba fg = tokens.colors.label;
        bool emitColors = false;
        bool hasBgFill = surf.opaque;

        if (n.kind == NodeKind.Button)
        {
            resolveButtonColors(n, hint, tokens, parentBg, fg, nodeBg, hasBgFill);
            emitColors = n.text.length > 0;
        }
        else if (n.kind == NodeKind.Text && n.text.length)
        {
            if (n.fgColorSet)
                fg = blendOver(n.fgColor, nodeBg);
            else if (parentSurface == SurfaceRole.badgeAccent || parentSurface == SurfaceRole.badgeDestructive)
                fg = blendOver(tokens.colors.label, nodeBg);
            else if (parentSurface == SurfaceRole.tooltip || parentSurface == SurfaceRole.progressFill)
                fg = blendOver(tokens.colors.onAccent, nodeBg);
            else if (parentSurface == SurfaceRole.listRowSelected)
                fg = blendOver(tokens.colors.selectedText, nodeBg);
            else if (disabled)
                fg = blendOver(tokens.colors.disabledLabel, nodeBg);
            else if (hint.hasLabelStyle)
                fg = blendOver(labelColorForStyle(hint.labelStyle, tokens.colors), nodeBg);
            else
                fg = blendOver(tokens.colors.label, nodeBg);
            emitColors = true;
        }
        else if (n.kind == NodeKind.CheckBox && n.text.length)
        {
            fg = disabled ? blendOver(tokens.colors.disabledLabel, nodeBg) : blendOver(tokens.colors.label, nodeBg);
            emitColors = true;
        }

        const bool visible = (n.w > 0 && n.h > 0) || (iss !is null && iss.zeroSized);
        const bool clipped = !inScroll && isClippedOut(clip, n.x, n.y, n.w, n.h);
        const string role = roleForNode(n, hint, interactive);
        const fam = n.fontFamily.length ? n.fontFamily : tokens.metrics.fontFamily;

        // Skip zero-sized invisible containers/spacers unless flagged by auditLayout.
        if (visible && (n.kind != NodeKind.Spacer || (iss !is null && iss.zeroSized)))
        {
            if (!firstNode)
                buf ~= ',';
            firstNode = false;

            const long x = cast(long) round(n.x);
            const long y = cast(long) round(n.y);
            const long w = cast(long) round(n.w);
            const long h = cast(long) round(n.h);

            buf ~= `{"id":`;
            appendEscaped(buf, idStr);
            if (parentId.length)
            {
                buf ~= `,"parentId":`;
                appendEscaped(buf, parentId);
            }
            buf ~= `,"role":`;
            appendEscaped(buf, role);
            buf ~= `,"tag":`;
            appendEscaped(buf, to!string(n.kind));
            buf ~= format(`,"x":%d,"y":%d,"width":%d,"height":%d,"visible":true,"interactive":%s`,
                x, y, w, h, interactive ? "true" : "false");

            if (inScroll || isScroll)
                buf ~= `,"scrollContainer":true`;
            if (clipped)
                buf ~= `,"clipped":true`;
            if (grpChild)
                buf ~= `,"inGroup":true`;
            if (disabled)
                buf ~= format(`,"disabled":true,"hasTooltipOrHint":%s`,
                    hint.tooltipText.length ? "true" : "false");
            if (interactive && n.kind == NodeKind.Button)
                buf ~= format(`,"accessibleName":%s`, n.text.length ? `"ok"` : `""`);

            // Stretch detection for compact interactive controls.
            if (interactive && n.kind != NodeKind.TextField)
            {
                const bool allowStretch = (n.width.kind == Length.Kind.Percent
                    || n.flexGrow > 0
                    || hint.surfaceRole == SurfaceRole.listRow
                    || hint.surfaceRole == SurfaceRole.listRowSelected
                    || hint.surfaceRole == SurfaceRole.card
                    || parentSurface == SurfaceRole.listRow
                    || parentSurface == SurfaceRole.listRowSelected
                    || (n.kind == NodeKind.Button && hint.hasButtonVariant && hint.buttonVariant == ButtonVariant.segmented));
                if (allowStretch)
                    buf ~= `,"allowStretch":true`;
                else
                {
                    const long iw = estimateIntrinsicWidth(app.dew.ui.store, id, tokens);
                    if (iw > 0)
                        buf ~= format(`,"intrinsicWidth":%d`, iw);
                }
            }

            // Text / layout overflow measurements.
            if (n.kind == NodeKind.Text && n.text.length && n.w > 0)
            {
                if (!n.wrap)
                {
                    const float tw = measureText(n.text, n.fontSize, n.bold, fam);
                    const float innerW = max(0f, n.w - n.padX * 2f);
                    if (tw > innerW + 1f || (iss !is null && iss.textOverflowRight))
                        buf ~= format(`,"truncated":true,"scrollWidth":%d,"clientWidth":%d`,
                            cast(long) ceil(tw), cast(long) round(innerW));
                }
                else
                {
                    auto lines = wrapTextLines(n.text, max(0f, n.w - n.padX * 2f), n.fontSize, n.bold, fam);
                    const float lineH = n.fontSize * (n.bold ? 1.4f : 1.3f);
                    const float needH = lines.length * lineH + n.padY * 2f;
                    if (needH > n.h + 1f || (iss !is null && iss.textOverflowBottom))
                        buf ~= format(`,"scrollHeight":%d,"clientHeight":%d`,
                            cast(long) ceil(needH), cast(long) round(n.h));
                }
            }
            else if (n.kind == NodeKind.Button && n.text.length && n.w > 0)
            {
                const float tw = measureText(n.text, n.fontSize, n.bold, fam);
                const float innerW = max(0f, n.w - n.padX * 2f);
                if (tw > n.w + 1f || (iss !is null && iss.textOverflowRight))
                    buf ~= format(`,"truncated":true,"scrollWidth":%d,"clientWidth":%d`,
                        cast(long) ceil(tw), cast(long) round(n.w));
            }

            if (iss !is null)
            {
                const bool verticalScrollOverflow = inScroll
                    && iss.childOverflowDetail.length >= 12
                    && iss.childOverflowDetail[0 .. 12] == "Child bottom";
                if (iss.childOverflow && !verticalScrollOverflow)
                {
                    buf ~= `,"childOverflow":true,"childOverflowDetail":`;
                    appendEscaped(buf, iss.childOverflowDetail);
                }
                if (iss.tightPadding)
                {
                    buf ~= `,"tightPadding":true,"tightPaddingDetail":`;
                    appendEscaped(buf, iss.tightPaddingDetail);
                }
                if (iss.zeroSized)
                    buf ~= `,"zeroSized":true`;
            }

            if (emitColors && n.kind != NodeKind.Container)
            {
                buf ~= `,"fg":`;
                appendEscaped(buf, toHexRgb(fg, nodeBg));
                buf ~= `,"bg":`;
                appendEscaped(buf, toHexRgb(nodeBg));
                buf ~= format(`,"fontSize":%.1f,"fontWeight":%d,"isLargeText":%s`,
                    n.fontSize, n.bold ? 700 : 400,
                    (n.fontSize >= 24f || (n.bold && n.fontSize >= 18.66f)) ? "true" : "false");
            }

            if (opts.includeFocusChecks && interactive && !disabled && (n.focusable || n.kind == NodeKind.Button
                || n.kind == NodeKind.CheckBox || n.kind == NodeKind.TextField))
            {
                const ringCol = hint.hasOutlineOverride && hint.outlineOverride.enabled
                    ? hint.outlineOverride.color : tokens.colors.focusRing;
                const float ringW = hint.hasOutlineOverride && hint.outlineOverride.enabled
                    ? hint.outlineOverride.width : 1.5f;
                buf ~= format(`,"focusIndicator":{"bg":`);
                appendEscaped(buf, toHexRgb(parentBg));
                buf ~= `,"outlineColor":`;
                appendEscaped(buf, toHexRgb(ringCol, parentBg));
                buf ~= format(`,"outlineWidth":%.1f,"outlineStyle":"solid"}`, ringW);
            }

            buf ~= '}';
        }

        const bool childScroll = inScroll || isScroll;
        const ClipRect childClip = (!childScroll && n.clipContent)
            ? intersectClip(clip, n.x, n.y, n.w, n.h)
            : clip;
        const SurfaceRole childSurf = hint.surfaceRole != SurfaceRole.none ? hint.surfaceRole : parentSurface;
        for (auto c = n.firstChild; c.valid; c = app.dew.ui.store[c].nextSibling)
            walk(c, idStr, nodeBg, childScroll, childClip, grpHere, disabled, childSurf);
    }

    walk(app.dew.root, "", winBg, false, ClipRect.init, false, false, SurfaceRole.window);
    buf ~= ']';

    if (opts.includeTokenPairs)
    {
        buf ~= ',';
        appendTokenPairsJson(buf, tokens);
    }

    if (opts.includeDisplayListPairs)
    {
        buf ~= `,"colorPairs":[`;
        bool needComma = false;
        collectDisplayListColorPairs(app.dew.list, winBg, buf, needComma);
        buf ~= ']';
    }

    if (opts.includeHoverProbes)
    {
        buf ~= `,"hoverChecks":[`;
        bool needComma = false;
        auto savedHover = app.hoveredNode;
        auto savedList = app.dew.list;
        scope (exit)
        {
            app.hoveredNode = savedHover;
            app.dew.list = savedList;
        }
        foreach (i, ref n; app.dew.ui.store.nodes)
        {
            const nid = NodeId(cast(uint) i);
            const h = app.paintHints.lookup(nid);
            if (!isInteractiveNode(n, h) || h.disabled || n.w <= 0 || n.h <= 0)
                continue;
            // Sample center pixel color from resting vs hovered display list.
            ColorRgba restColor = winBg;
            foreach (ref cmd; savedList.cmds)
                if ((cmd.op == DrawOp.FillRect || cmd.op == DrawOp.FillRoundedRect)
                    && n.x >= cmd.x - 1f && n.y >= cmd.y - 1f && n.x + n.w <= cmd.x + cmd.w + 1f && n.y + n.h <= cmd.y + cmd.h + 1f)
                    restColor = blendOver(cmd.color, restColor);

            DisplayList scratch;
            PaintInteractionState st;
            st.hovered = nid;
            paintThemedTree(app.dew.ui.store, app.dew.root, scratch, tokens, app.paintHints, st);
            ColorRgba hovColor = winBg;
            foreach (ref cmd; scratch.cmds)
                if ((cmd.op == DrawOp.FillRect || cmd.op == DrawOp.FillRoundedRect)
                    && n.x >= cmd.x - 1f && n.y >= cmd.y - 1f && n.x + n.w <= cmd.x + cmd.w + 1f && n.y + n.h <= cmd.y + cmd.h + 1f)
                    hovColor = blendOver(cmd.color, hovColor);

            const bool changed = restColor != hovColor;
            if (needComma)
                buf ~= ',';
            needComma = true;
            buf ~= `{"selector":`;
            appendEscaped(buf, nodeIdStr(app.dew.ui.store, nid));
            buf ~= `,"beforeBg":`;
            appendEscaped(buf, toHexRgb(restColor));
            buf ~= `,"afterBg":`;
            appendEscaped(buf, toHexRgb(hovColor));
            buf ~= format(`,"changed":%s}`, changed ? "true" : "false");
        }
        buf ~= ']';
    }

    buf ~= '}';
    return buf.data;
}

unittest
{
    import std.json : parseJSON;

    auto backend = new SoftwareBackend(800, 600);
    DuiApp app;
    app.theme.setMode(ThemeMode.light, 0f);
    app.init((ref UiBuilder ui) {
        import dui.controls.button : StyledButton;
        import dui.controls.toggle : SwitchControl;
        import dui.display.text : Label;
        import dui.state : State;
        import dui.theme : ButtonVariant, LabelStyle;

        State!bool sw = State!bool(true);
        auto content = VStack(
            Label("DUI Conformance", LabelStyle.title2),
            HStack(
                StyledButton("Primary", ButtonVariant.accent),
                StyledButton("Secondary", ButtonVariant.bordered),
            ).spacing(8).alignItems(AlignItems.Center),
            SwitchControl(sw, "Enable alerts"),
        ).spacing(12).padding(16).width(Length.percent(100)).alignItems(AlignItems.Start);
        return content;
    }, backend);
    app.dew.resize(800, 600);
    app.frame();

    UiCheckSnapshotOptions opts;
    opts.page = "dui-smoke";
    opts.mode = "light";
    opts.scheme = "neutral";
    const jsonStr = exportUiCheckSnapshotJson(app, opts);
    auto j = parseJSON(jsonStr);
    assert(j["kind"].str == "rendered");
    assert(j["mode"].str == "light");
    assert(j["nodes"].array.length > 0);
    assert(j["tokens"].array.length >= 15);
    assert(j["colorPairs"].array.length > 0);

    // Optional gallery export when UI_CHECK_OUT_DIR is set.
    import std.file : mkdirRecurse, write;
    import std.path : buildPath;
    import std.process : environment;

    const outDir = environment.get("UI_CHECK_OUT_DIR", "");
    if (outDir.length)
    {
        mkdirRecurse(outDir);
        import dui.controls.button : StyledButton, IconLabelButton;
        import dui.controls.select : Chip, SegmentedControl;
        import dui.controls.text : SearchField;
        import dui.controls.toggle : RadioButton, SwitchControl, boundCheckBox;
        import dui.display.badge : Badge, BadgeVariant;
        import dui.display.text : Label;
        import dui.icons_lucide : lucideCheck, lucideSettings;
        import dui.layout.stack : SectionHeader;
        import dui.settings_shell : SettingsCategorySpec, SettingsChromeActions, SettingsShell, SettingsShellState;
        import dui.state : State;
        import dui.theme : ButtonVariant, LabelStyle;

        State!bool swA = State!bool(true);
        State!bool chkA = State!bool(false);
        State!size_t seg = State!size_t(0);
        SettingsShellState shellSt;
        shellSt.activeCategoryId = "general";
        SettingsCategorySpec[] cats = [
            SettingsCategorySpec("general", "General", "Core app preferences.", lucideSettings()),
            SettingsCategorySpec("appearance", "Appearance", "Themes and colors.", lucideCheck()),
        ];

        foreach (modeEnum; [ThemeMode.light, ThemeMode.dark])
        {
            const mStr = modeEnum == ThemeMode.dark ? "dark" : "light";
            foreach (vp; [[800, 600], [1280, 800]])
            {
                auto b = new SoftwareBackend(vp[0], vp[1]);
                DuiApp ga;
                ga.theme.setMode(modeEnum, 0f);
                ga.init((ref UiBuilder ui) {
                    auto bodyCard = VStack(
                        SectionHeader("Controls"),
                        HStack(
                            StyledButton("Save", ButtonVariant.accent),
                            StyledButton("Cancel", ButtonVariant.bordered),
                            IconLabelButton(lucideCheck(), "Verify", null, ButtonVariant.secondary),
                            Badge("v1.0", BadgeVariant.outline),
                        ).spacing(8).alignItems(AlignItems.Center),
                        HStack(
                            SwitchControl(swA, "Auto-sync"),
                            boundCheckBox(chkA, "Verbose logs"),
                            Chip("Filter", true),
                        ).spacing(12).alignItems(AlignItems.Center),
                        SegmentedControl(["Day", "Week", "Month"], seg),
                        RadioButton("Option A", true),
                        VStack(
                            StyledButton("Compact in Stretch", ButtonVariant.bordered),
                            IconLabelButton(lucideCheck(), "Icon in Stretch", null, ButtonVariant.plain),
                            boundCheckBox(chkA, "Check in Stretch"),
                        ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Stretch),
                    ).spacing(10).padding(16).width(Length.percent(100)).alignItems(AlignItems.Start);

                    SettingsChromeActions actions;
                    actions.title = "Settings";
                    actions.isDark = modeEnum == ThemeMode.dark;
                    return SettingsShell(cats, shellSt, bodyCard, actions);
                }, b);
                ga.dew.resize(vp[0], vp[1]);
                ga.frame();
                UiCheckSnapshotOptions gOpts;
                gOpts.page = format("dui-gallery-%dx%d", vp[0], vp[1]);
                gOpts.mode = mStr;
                gOpts.scheme = "neutral";
                write(buildPath(outDir, format("gallery-%s-%dx%d.json", mStr, vp[0], vp[1])),
                    exportUiCheckSnapshotJson(ga, gOpts));
            }
            const tTokens = modeEnum == ThemeMode.dark ? Theme.dark().tokens : Theme.light().tokens;
            write(buildPath(outDir, format("tokens-neutral-%s.json", mStr)),
                exportThemeTokensSnapshotJson(tTokens, "neutral", mStr, "dui-tokens"));
        }
    }
}
