/// Reusable Wide-Gamut & Color Management settings card (`ColorManagementSettingsCard`).
module dui.color_settings;

import dew;
import dui.controls.select : ButtonGroupCorners, CompoundModeToggle, CompoundToggleStyle, SegmentItem;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label;
import dui.layout.stack : Card, SectionHeader;
import dui.navigation.deep_link;
import dui.state;
import dui.theme;
import dui.theme_paint;
import dui.window.color_profile : DisplayColorProfile;

private string describeColorMode(ColorManagementMode m) @safe pure nothrow
{
    final switch (m)
    {
    case ColorManagementMode.autoManaged:
        return "OS-aware: targets sRGB when Windows ACM/HDR manages SDR-to-panel (zero double transforms), or maps through the monitor ICC on unmanaged displays.";
    case ColorManagementMode.forceMonitorIcc:
        return "Always transforms app colors through the detected monitor ICC matrix+TRC profile (use for hardware-calibrated legacy workflows).";
    case ColorManagementMode.forceTargetSpace:
        return "Locks/soft-proofs output to the chosen Target Display Space (ideal for previewing sRGB apps on P3 monitors or P3 apps on sRGB displays).";
    case ColorManagementMode.unmanaged:
        return "Passthrough: sends raw RGB values directly to the surface (reproduces unmanaged neon stretching on wide-gamut displays).";
    }
}

private string describeGamutMapping(GamutMapping gm) @safe pure nothrow
{
    final switch (gm)
    {
    case GamutMapping.inherit:
    case GamutMapping.oklchCss4:
        return "CSS Color 4 OKLCH binary search with deltaEOK JND=0.02 — preserves perceptual hue & lightness with minimal desaturation.";
    case GamutMapping.perceptualSoft:
        return "Smooth hyperbolic knee compression (C_knee = 0.80 * C_max) — preserves gradient separation between distinct wide-gamut colors.";
    case GamutMapping.relativeColorimetric:
        return "Exact constant-(L, H) OKLCH clipping to the gamut boundary (JND = 0) for faithful colorimetric reproduction.";
    case GamutMapping.saturation:
        return "Gently pulls lightness toward the cusp mid-point to retain vividness on charts, badges, and UI accents.";
    case GamutMapping.clip:
        return "Naive per-channel [0, 1] clamp — fastest, but shifts hues on bright reds, blues, and yellows.";
    }
}

/**
 * Reusable settings card exposing `dew.color.ColorManagementPolicy`, detected monitor
 * ACM/HDR/ICC badges, gamut-mapping algorithm picker, out-of-gamut soft-proof toggle,
 * and a live wide-gamut swatch preview strip.
 */
Widget ColorManagementSettingsCard(ColorManagementPolicy current,
    const ref DisplayColorProfile monitor,
    void delegate(ColorManagementPolicy) @safe onChange,
    DeepLinkController* deepLink = null,
    string anchorKey = "settings.color",
    float maxWidth = 0f,
    ButtonGroupCorners corners = ButtonGroupCorners.roundedEnds) @trusted
{
    static immutable ColorManagementMode[4] modes = [
        ColorManagementMode.autoManaged,
        ColorManagementMode.forceMonitorIcc,
        ColorManagementMode.forceTargetSpace,
        ColorManagementMode.unmanaged,
    ];
    size_t modeIdx = 0;
    SegmentItem[] modeItems;
    modeItems.length = modes.length;
    foreach (i, m; modes)
    {
        modeItems[i] = SegmentItem(colorManagementModeLabel(m), null, true);
        if (current.mode == m)
            modeIdx = i;
    }

    static immutable ColorSpace[4] spaces = [
        ColorSpace.srgb,
        ColorSpace.displayP3,
        ColorSpace.adobeRgb,
        ColorSpace.rec2020,
    ];
    size_t srcIdx = 0;
    size_t tgtIdx = 0;
    SegmentItem[] spaceItems;
    spaceItems.length = spaces.length;
    foreach (i, cs; spaces)
    {
        spaceItems[i] = SegmentItem(colorSpaceLabel(cs), null, true);
        if (current.appSourceSpace == cs)
            srcIdx = i;
        if (current.targetSpaceOverride == cs)
            tgtIdx = i;
    }

    static immutable GamutMapping[5] gmList = [
        GamutMapping.oklchCss4,
        GamutMapping.perceptualSoft,
        GamutMapping.relativeColorimetric,
        GamutMapping.saturation,
        GamutMapping.clip,
    ];
    size_t gmIdx = 0;
    SegmentItem[] gmItems;
    gmItems.length = gmList.length;
    foreach (i, gm; gmList)
    {
        gmItems[i] = SegmentItem(gamutMappingLabel(gm), null, true);
        if (current.gamutMapping == gm)
            gmIdx = i;
    }

    CompoundToggleStyle toggleStyle;
    toggleStyle.maxWidth = maxWidth > 48f ? (maxWidth - 28f) : 0f;
    toggleStyle.corners = corners;
    toggleStyle.accentActiveFill = true;

    auto modeToggle = CompoundModeToggle("color-mgmt-mode", modeItems, modeIdx, (size_t idx) @safe {
        if (idx < modes.length && onChange !is null)
        {
            auto next = current;
            next.mode = modes[idx];
            onChange(next);
        }
    }, toggleStyle);

    auto srcToggle = CompoundModeToggle("color-mgmt-src", spaceItems, srcIdx, (size_t idx) @safe {
        if (idx < spaces.length && onChange !is null)
        {
            auto next = current;
            next.appSourceSpace = spaces[idx];
            onChange(next);
        }
    }, toggleStyle);

    auto tgtToggle = CompoundModeToggle("color-mgmt-tgt", spaceItems, tgtIdx, (size_t idx) @safe {
        if (idx < spaces.length && onChange !is null)
        {
            auto next = current;
            next.targetSpaceOverride = spaces[idx];
            onChange(next);
        }
    }, toggleStyle);

    auto gmToggle = CompoundModeToggle("color-mgmt-gm", gmItems, gmIdx, (size_t idx) @safe {
        if (idx < gmList.length && onChange !is null)
        {
            auto next = current;
            next.gamutMapping = gmList[idx];
            onChange(next);
        }
    }, toggleStyle);

    // Inline toggle switch for out-of-gamut soft-proof highlight
    auto oogSwitch = hintSurface(
        HStack(
            hintSurface(Container().width(14).height(14), SurfaceRole.switchThumb, false, 7f)
        ).padding(3).width(36).height(20)
         .justifyContent(current.softProofOutOfGamutWarning ? JustifyContent.End : JustifyContent.Start)
         .alignItems(AlignItems.Center),
        current.softProofOutOfGamutWarning ? SurfaceRole.switchTrackOn : SurfaceRole.switchTrackOff,
        false, 10f
    ).cursor(CursorShape.Pointer).onClick(() @safe {
        if (onChange !is null)
        {
            auto next = current;
            next.softProofOutOfGamutWarning = !current.softProofOutOfGamutWarning;
            onChange(next);
        }
    });

    // Live wide-gamut swatch preview strip (renders sRGB, Display P3, and Rec.2020 pure primaries).
    Widget swatchStrip = hintCustomPaint(
        Container().width(Length.percent(100)).height(36),
        (ref DisplayList list, const ref ThemeTokens, float x, float y, float w, float h) @safe
        {
            const float gap = 8f;
            const float sw = (w - gap * 2f) / 3f;
            if (sw < 16f) return;
            list.fillGradientRoundedRectWide(x, y, sw, h, 6f,
                ColorF.srgb(1.0f, 0.14f, 0.14f), ColorF.srgb(0.12f, 0.90f, 0.25f), 90f);
            list.fillGradientRoundedRectWide(x + sw + gap, y, sw, h, 6f,
                ColorF.displayP3(1.0f, 0.08f, 0.12f), ColorF.displayP3(0.05f, 0.96f, 0.22f), 90f);
            list.fillGradientRoundedRectWide(x + (sw + gap) * 2f, y, sw, h, 6f,
                ColorF.rec2020(1.0f, 0.05f, 0.10f), ColorF.rec2020(0.02f, 0.98f, 0.18f), 90f);
        }
    );

    Widget[] kids = [
        SectionHeader("Wide Gamut & Color Management"),
        HStack(
            Badge(monitor.statusBadge(), monitor.osManagesSdrToPanel ? BadgeVariant.accent : BadgeVariant.secondary),
            Badge("Gamut: " ~ monitor.gamutSummary, BadgeVariant.outline),
            Spacer()
        ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center),
        Label(monitor.detailSummary(), LabelStyle.caption).wrap(true).width(Length.percent(100)),
        VStack(
            Label("Color Management Mode", LabelStyle.headline),
            modeToggle,
            Label(describeColorMode(current.mode), LabelStyle.secondary).wrap(true).width(Length.percent(100))
        ).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Start),
        VStack(
            Label("App Authoring Color Space", LabelStyle.headline),
            srcToggle,
            Label("Default interpretation of untagged RGB colors, surfaces, and images across the app.", LabelStyle.caption).wrap(true).width(Length.percent(100))
        ).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Start),
    ];

    if (current.mode == ColorManagementMode.forceTargetSpace)
    {
        kids ~= VStack(
            Label("Target Display Space (Proof / Override)", LabelStyle.headline),
            tgtToggle
        ).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Start);
    }

    kids ~= VStack(
        Label("Gamut Mapping Algorithm", LabelStyle.headline),
        gmToggle,
        Label(describeGamutMapping(current.gamutMapping), LabelStyle.secondary).wrap(true).width(Length.percent(100))
    ).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Start);

    kids ~= HStack(
        VStack(
            Label("Out-of-gamut highlight (soft proof)", LabelStyle.headline).margin(0),
            Label("Overlays diagnostic magenta on wide-gamut colors exceeding the destination gamut.", LabelStyle.caption).wrap(true).width(Length.percent(100)).margin(0)
        ).spacing(2).flexGrow(1).alignItems(AlignItems.Start),
        oogSwitch
    ).spacing(12).width(Length.percent(100)).alignItems(AlignItems.Center);

    kids ~= VStack(
        HStack(
            Label("sRGB", LabelStyle.caption).flexGrow(1),
            Label("Display P3", LabelStyle.caption).flexGrow(1),
            Label("Rec. 2020", LabelStyle.caption).flexGrow(1)
        ).spacing(8).width(Length.percent(100)),
        swatchStrip
    ).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    auto card = Card(kids);
    if (deepLink !is null)
        return settingAnchor(*deepLink, anchorKey, card);
    return card;
}

unittest
{
    import dui.app;

    ColorManagementPolicy pol;
    DisplayColorProfile mon;
    DuiApp app;
    app.init((ref UiBuilder ui) @safe {
        return ColorManagementSettingsCard(pol, mon, (ColorManagementPolicy next) @safe {
            pol = next;
            app.requestRebuild();
        }, null, "settings.color", 720f);
    });
    app.dew.resize(800, 600);
    app.frame();
    assert(app.dew.list.cmds.length > 0);
}
