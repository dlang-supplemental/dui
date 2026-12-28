/// Badge pills and contrast diagnostic badges.
module dui.display.badge;

import dew;
import dui.caret : CaretContrastReport;
import dui.display.text : Label, VectorIcon;
import dui.icons_lucide : lucideShield;
import dui.theme : LabelStyle;
import dui.theme_paint : SurfaceRole, hintSurface;
import std.format : format;
import std.string : split, strip;

enum BadgeVariant : ubyte
{
    default_,
    secondary,
    accent,
    destructive,
    outline,
}

/// Compact pill/tag badge with comfortable horizontal padding.
Widget Badge(const(char)[] text, BadgeVariant variant = BadgeVariant.secondary) @safe
{
    SurfaceRole role;
    final switch (variant)
    {
    case BadgeVariant.default_:
    case BadgeVariant.secondary:
        role = SurfaceRole.badge;
        break;
    case BadgeVariant.accent:
        role = SurfaceRole.badgeAccent;
        break;
    case BadgeVariant.destructive:
        role = SurfaceRole.badgeDestructive;
        break;
    case BadgeVariant.outline:
        role = SurfaceRole.badgeOutline;
        break;
    }
    auto lbl = hintSurface(Label(text, LabelStyle.tertiary), role);
    return hintSurface(
        HStack(lbl).paddingXY(10, 4).alignItems(AlignItems.Center),
        role, variant == BadgeVariant.outline, 10);
}

/// Reusable warning badge surfaced in Settings when a user-chosen caret color fails WCAG contrast.
Widget CaretContrastBadge(const ref CaretContrastReport report) @safe
{
    if (report.passesUiComponent)
        return Badge(format("Contrast %.1f:1 (OK)", report.ratio), BadgeVariant.outline);
    return HStack(
        VectorIcon(lucideShield(), 14),
        Badge(format("Low contrast %.1f:1", report.ratio), BadgeVariant.destructive),
        Label(report.warning, LabelStyle.caption)
    ).spacing(6).alignItems(AlignItems.Center);
}

/// Compact non-focusable keyboard shortcut hint badge (`[Ctrl]` `[F]`).
/// Splits `combo` on `+` (preserving a literal trailing `+` key).
Widget KeyCombo(const(char)[] combo) @safe
{
    const trimmed = combo.strip;
    if (!trimmed.length)
        return Container().width(0).height(0);
    const(char)[][] parts;
    size_t start = 0;
    foreach (i, char c; trimmed)
    {
        if (c == '+' && i > start)
        {
            const seg = trimmed[start .. i].strip;
            if (seg.length)
                parts ~= seg;
            start = i + 1;
        }
    }
    if (start < trimmed.length)
    {
        const tail = trimmed[start .. $].strip;
        if (tail.length)
            parts ~= tail;
    }
    if (!parts.length)
        parts ~= trimmed;
    return KeyCombo(parts);
}

/// Render an explicit sequence of keycap tokens as compact outlined badges.
Widget KeyCombo(const(char)[][] keys...) @safe
{
    Widget[] caps;
    caps.reserve(keys.length);
    foreach (k; keys)
    {
        const tok = k.strip;
        if (!tok.length)
            continue;
        auto lbl = Label(tok, LabelStyle.caption).margin(0);
        caps ~= hintSurface(
            HStack(lbl)
                .height(19)
                .paddingXY(5, 1)
                .alignItems(AlignItems.Center)
                .justifyContent(JustifyContent.Center),
            SurfaceRole.badgeOutline, true, 4f);
    }
    if (!caps.length)
        return Container().width(0).height(0);
    return HStack(caps)
        .spacing(2)
        .alignItems(AlignItems.Center)
        .margin(0);
}

unittest
{
    import dew : AlignItems, beginUi, endUi, NodeKind, UiBuilder;
    UiBuilder ui;
    beginUi(ui);
    scope (exit) endUi();
    auto kc = KeyCombo("Ctrl+Shift+F");
    size_t count = 0;
    for (auto c = ui.store[kc.id].firstChild; c.valid; c = ui.store[c].nextSibling)
        count++;
    assert(count == 3);
    auto single = KeyCombo("Esc");
    count = 0;
    for (auto c = ui.store[single.id].firstChild; c.valid; c = ui.store[c].nextSibling)
        count++;
    assert(count == 1);
}
