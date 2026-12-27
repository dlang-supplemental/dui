/// Reusable window backdrop material settings card (`BackdropSettingsCard`).
module dui.backdrop_settings;

import dew;
import dui.controls.button : StyledButton;
import dui.controls.select : ButtonGroupCorners, CompoundModeToggle, CompoundToggleStyle, SegmentItem;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label;
import dui.layout.stack : ButtonWrap, Card, SectionHeader, Separator, SettingRow;
import dui.theme : ButtonVariant, LabelStyle;
import dui.theme_paint : SurfaceRole, hintSurface;
import dui.window.backdrop : BackdropMaterial, BackdropSettings, backdropMaterialDescription,
    backdropMaterialLabel, detectHostBackdropCapabilities, resolveEffectiveBackdrop;

/// Reusable Settings card letting users swap window backdrop styles and optionally launch live example windows.
Widget BackdropSettingsCard(BackdropSettings current,
    void delegate(BackdropSettings) @safe onChange,
    void delegate(BackdropMaterial) @safe onOpenExample = null,
    float maxWidth = 0f,
    ButtonGroupCorners corners = ButtonGroupCorners.roundedEnds) @trusted
{
    const caps = detectHostBackdropCapabilities();
    static immutable BackdropMaterial[5] materials = [
        BackdropMaterial.solid,
        BackdropMaterial.mica,
        BackdropMaterial.micaAlt,
        BackdropMaterial.acrylic,
        BackdropMaterial.glass,
    ];

    size_t activeIdx = 0;
    SegmentItem[] items;
    items.length = materials.length;
    foreach (i, m; materials)
    {
        items[i] = SegmentItem(backdropMaterialLabel(m), null, true);
        if (current.material == m)
            activeIdx = i;
    }

    CompoundToggleStyle style;
    style.maxWidth = maxWidth > 48f ? (maxWidth - 28f) : 0f;
    style.corners = corners;
    style.accentActiveFill = true;

    auto toggle = CompoundModeToggle("backdrop-material", items, activeIdx, (size_t idx) @safe {
        if (idx < materials.length && onChange !is null)
        {
            auto next = current;
            next.material = materials[idx];
            onChange(next);
        }
    }, style);

    const eff = resolveEffectiveBackdrop(current.material, caps);
    const bool fallback = eff != current.material;

    Widget[] body;
    body ~= SectionHeader("Window Backdrop",
        Badge(fallback ? ("Fallback: " ~ backdropMaterialLabel(eff)) : backdropMaterialLabel(eff),
            fallback ? BadgeVariant.outline : BadgeVariant.secondary));
    body ~= toggle;
    body ~= Label(backdropMaterialDescription(current.material), LabelStyle.secondary)
        .wrap(true).width(Length.percent(100));

    if (onChange !is null)
    {
        const bool active = current.inAppGlass;
        auto thumb = hintSurface(Container().width(14).height(14), SurfaceRole.switchThumb, false, 7);
        auto track = hintSurface(
            HStack(active ? Spacer() : Container().width(0), thumb, active ? Container().width(0) : Spacer())
                .padding(3)
                .width(36)
                .height(20)
                .alignItems(AlignItems.Center)
                .focusable()
                .cursor(CursorShape.Pointer)
                .onClick(() @safe {
                    auto next = current;
                    next.inAppGlass = !current.inAppGlass;
                    onChange(next);
                }),
            active ? SurfaceRole.switchTrackOn : SurfaceRole.switchTrackOff,
            false, 10);
        body ~= Separator(false);
        body ~= SettingRow(
            "In-app frosted glass pills",
            "Limit custom blur and refraction passes to shared surfaces to keep frame times steady.",
            track
        );
    }

    if (onOpenExample !is null)
    {
        ClickHandler makeOpen(BackdropMaterial mat) @safe
        {
            return () @safe { onOpenExample(mat); };
        }
        Widget[] btns;
        const(char)[][] labels;
        foreach (m; materials)
        {
            const lbl = backdropMaterialLabel(m);
            btns ~= StyledButton(lbl, ButtonVariant.bordered, makeOpen(m));
            labels ~= lbl;
        }
        body ~= Separator(false);
        body ~= Label("Pop out a standalone preview window for each backdrop material:", LabelStyle.caption)
            .wrap(true).width(Length.percent(100));
        body ~= ButtonWrap(btns, labels, maxWidth > 48f ? (maxWidth - 28f) : 0f, 6f);
    }

    return Card(body);
}
