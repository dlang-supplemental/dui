/// Two-mode pill slider toggle (e.g., Note <-> Checklist) with icons and animated active state.
module dui.mode_toggle;

import dew;
import dui.anim;
import dui.components;
import dui.theme;
import dui.theme_paint;

/// Pill toggle slider switching between two named modes (`leftLabel` / `rightLabel`).
Widget ModeToggleSlider(string toggleId,
    string leftLabel, const(IconGlyph)* leftIcon,
    string rightLabel, const(IconGlyph)* rightIcon,
    bool isRightActive, void delegate(bool) @safe onToggle,
    AnimationRegistry* anims = null) @safe
{
    if (anims !is null)
        anims.animateTo("toggle:" ~ toggleId, isRightActive ? 1.0f : 0.0f, 140f, isRightActive ? 1.0f : 0.0f);

    Widget buildHalf(string label, const(IconGlyph)* ic, bool active, bool targetRight) @safe
    {
        Widget[] kids;
        if (ic !is null)
            kids ~= Icon(ic, 13).width(13).height(13);
        kids ~= Label(label, active ? LabelStyle.headline : LabelStyle.secondary);
        auto pill = HStack(kids)
            .spacing(4)
            .paddingXY(8, 3)
            .height(22)
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @safe {
                if (onToggle !is null)
                    onToggle(targetRight);
            });
        return hintSurface(pill, active ? SurfaceRole.tabActive : SurfaceRole.tabInactive, active, 11f);
    }

    return hintSurface(
        HStack(
            buildHalf(leftLabel, leftIcon, !isRightActive, false),
            buildHalf(rightLabel, rightIcon, isRightActive, true)
        )
        .spacing(2)
        .padding(3)
        .height(28)
        .alignItems(AlignItems.Center),
        SurfaceRole.muted, true, 14f);
}
