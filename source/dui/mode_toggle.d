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

/// Option descriptor for an N-way `ModeThroggle` segmented slider control.
struct ModeOption
{
    string label;
    const(IconGlyph)* icon;
}

/// N-way rounded pill slider-throggle switching among named modes (e.g. Classic | Grid | Table).
Widget ModeThroggle(string toggleId, const(ModeOption)[] options, size_t activeIndex,
    void delegate(size_t) @safe onSelect, AnimationRegistry* anims = null) @safe
{
    if (anims !is null)
        anims.animateTo("throggle:" ~ toggleId, cast(float) activeIndex, 140f, cast(float) activeIndex);

    ClickHandler makePick(size_t idx) @safe nothrow
    {
        return () @safe {
            if (onSelect !is null)
                onSelect(idx);
        };
    }

    Widget[] pills;
    pills.length = options.length;
    foreach (i, ref opt; options)
    {
        const active = i == activeIndex;
        Widget[] kids;
        if (opt.icon !is null)
            kids ~= Icon(opt.icon, 13).width(13).height(13);
        kids ~= Label(opt.label, active ? LabelStyle.headline : LabelStyle.secondary);
        auto pill = HStack(kids)
            .spacing(4)
            .paddingXY(9, 3)
            .height(22)
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(makePick(i));
        pills[i] = hintSurface(pill, active ? SurfaceRole.tabActive : SurfaceRole.tabInactive, active, 11f);
    }

    return hintSurface(
        HStack(pills)
            .spacing(2)
            .padding(3)
            .height(28)
            .alignItems(AlignItems.Center),
        SurfaceRole.muted, true, 14f);
}

unittest
{
    import dui.icons_lucide : lucideLayoutGrid, lucideLayers, lucideList;

    size_t picked = 99;
    UiBuilder b;
    beginUi(b);
    auto opts = [
        ModeOption("Classic", lucideList()),
        ModeOption("Grid", lucideLayoutGrid()),
        ModeOption("Table", lucideLayers()),
    ];
    auto w = ModeThroggle("ws", opts, 1, (size_t idx) @safe { picked = idx; });
    auto first = b.store[w.id].firstChild;
    assert(first.valid);
    assert(b.store[first].onClick !is null);
    b.store[first].onClick();
    assert(picked == 0);
}
