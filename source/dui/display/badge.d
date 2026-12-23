/// Badge pills and contrast diagnostic badges.
module dui.display.badge;

import dew;
import dui.caret : CaretContrastReport;
import dui.display.text : Label, VectorIcon;
import dui.icons_lucide : lucideShield;
import dui.theme : LabelStyle;
import dui.theme_paint : SurfaceRole, hintSurface;
import std.format : format;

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
