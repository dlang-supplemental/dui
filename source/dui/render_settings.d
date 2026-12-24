/// Reusable 2D vector and font smoothing settings component (`RenderingSettingsCard`).
module dui.render_settings;

import dew;
import dui.controls.select : ButtonGroupCorners, CompoundModeToggle, CompoundToggleStyle, SegmentItem;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label, VectorIcon;
import dui.icons_lucide;
import dui.layout.stack : Card, SectionHeader, Separator;
import dui.navigation.deep_link;
import dui.state;
import dui.theme;
import dui.theme_paint;

private string describeFontMode(FontSmoothingMode m) @safe pure nothrow
{
    final switch (m)
    {
    case FontSmoothingMode.osDefault:
        return "Inherits your operating system ClearType / font smoothing policy.";
    case FontSmoothingMode.subpixel:
        return "ClearType (Natural) — modern browser norm (Chrome/Edge DirectWrite): RGB subpixel AA with natural letter spacing.";
    case FontSmoothingMode.subpixelGridFit:
        return "ClearType (Grid-Fit) — classic Windows GDI stem snapping: extra-crisp stems at 100% DPI with tighter spacing.";
    case FontSmoothingMode.grayscale:
        return "Grayscale — neutral monochrome AA (high-DPI / macOS style), no RGB color fringes.";
    case FontSmoothingMode.aliased:
        return "Aliased — sharp pixel-stepped glyphs with no smoothing.";
    }
}

private string describeVectorMode(VectorSmoothingMode m) @safe pure nothrow
{
    final switch (m)
    {
    case VectorSmoothingMode.osDefault:
        return "Standard sRGB (OS Default) — matches Chrome/Skia and Apple CoreGraphics UI compositing.";
    case VectorSmoothingMode.srgbAA:
        return "Standard sRGB — Chrome/Skia & Apple standard alpha blending for crisp, consistent UI icons and lines.";
    case VectorSmoothingMode.linearAA:
        return "Linear AA — gamma-correct linear-light blending preventing thin diagonal strokes from dimming.";
    case VectorSmoothingMode.crisp:
        return "Crisp — hard pixel-snapped edges without soft anti-aliasing halos.";
    }
}

/**
 * Reusable settings card exposing `dew.render_policy.RenderPolicy` controls, plain-language
 * explanations under each wrapping compound button group, and a live preview strip.
 */
Widget RenderingSettingsCard(RenderPolicy current, void delegate(RenderPolicy) @safe onChange,
    DeepLinkController* deepLink = null, string anchorKey = "settings.rendering",
    float maxWidth = 0f, ButtonGroupCorners corners = ButtonGroupCorners.roundedEnds) @trusted
{
    const hostCaps = detectHostRenderPolicy();

    static immutable FontSmoothingMode[5] fontModes = [
        FontSmoothingMode.osDefault,
        FontSmoothingMode.subpixel,
        FontSmoothingMode.subpixelGridFit,
        FontSmoothingMode.grayscale,
        FontSmoothingMode.aliased,
    ];
    size_t fontActiveIdx = 0;
    SegmentItem[] fontItems;
    fontItems.length = fontModes.length;
    foreach (i, fm; fontModes)
    {
        fontItems[i] = SegmentItem(fontSmoothingLabel(fm), null, true);
        if (current.fontSmoothing == fm)
            fontActiveIdx = i;
    }

    static immutable VectorSmoothingMode[4] vecModes = [
        VectorSmoothingMode.osDefault,
        VectorSmoothingMode.srgbAA,
        VectorSmoothingMode.linearAA,
        VectorSmoothingMode.crisp,
    ];
    size_t vecActiveIdx = 0;
    SegmentItem[] vecItems;
    vecItems.length = vecModes.length;
    foreach (i, vm; vecModes)
    {
        vecItems[i] = SegmentItem(vectorSmoothingLabel(vm), null, true);
        if (current.vectorSmoothing == vm)
            vecActiveIdx = i;
    }

    CompoundToggleStyle toggleStyle;
    toggleStyle.maxWidth = maxWidth > 48f ? (maxWidth - 28f) : 0f;
    toggleStyle.corners = corners;
    toggleStyle.accentActiveFill = true;

    auto fontToggle = CompoundModeToggle("render-font-smoothing", fontItems, fontActiveIdx, (size_t idx) @safe {
        if (idx < fontModes.length && onChange !is null)
        {
            auto next = current;
            next.fontSmoothing = fontModes[idx];
            onChange(next);
        }
    }, toggleStyle);

    auto vecToggle = CompoundModeToggle("render-vector-smoothing", vecItems, vecActiveIdx, (size_t idx) @safe {
        if (idx < vecModes.length && onChange !is null)
        {
            auto next = current;
            next.vectorSmoothing = vecModes[idx];
            onChange(next);
        }
    }, toggleStyle);

    auto previewStrip = hintSurface(
        HStack(
            VectorIcon(lucideSun(), 16),
            VectorIcon(lucideMoon(), 16),
            VectorIcon(lucideSettings(), 16),
            VectorIcon(lucidePaintbrush(), 16),
            VectorIcon(lucidePin(), 16),
            Separator(true).height(16),
            Label("AaBbCc 0123 — Crisp subpixel typography & icon stroke preview", LabelStyle.body).wrap(true).flexGrow(1).margin(0)
        ).spacing(10).paddingXY(12, 8).width(Length.percent(100)).alignItems(AlignItems.Center),
        SurfaceRole.muted, true, 6f);

    auto card = Card(
        SectionHeader("2D & Font Rendering"),
        HStack(
            Badge("Host: " ~ hostCaps.summary, BadgeVariant.outline),
            Spacer()
        ).width(Length.percent(100)).alignItems(AlignItems.Center),
        VStack(
            Label("Font Smoothing", LabelStyle.headline),
            fontToggle,
            Label(describeFontMode(current.fontSmoothing), LabelStyle.secondary).wrap(true).width(Length.percent(100)),
            Label("Natural ClearType is the modern Chrome/Edge norm on Windows; Grid-Fit snaps stems like classic GDI; Grayscale matches high-DPI & macOS.", LabelStyle.caption).wrap(true).width(Length.percent(100))
        ).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Start),
        VStack(
            Label("2D Vector & Icons", LabelStyle.headline),
            vecToggle,
            Label(describeVectorMode(current.vectorSmoothing), LabelStyle.secondary).wrap(true).width(Length.percent(100)),
            Label("Default is Standard sRGB (Chrome/Skia & Apple UI compositing). Linear AA boosts thin diagonal contrast; Crisp disables soft halos.", LabelStyle.caption).wrap(true).width(Length.percent(100))
        ).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Start),
        previewStrip,
    );

    if (deepLink !is null)
        return settingAnchor(*deepLink, anchorKey, card);
    return card;
}

unittest
{
    import dui.app;

    RenderPolicy policy;
    DuiApp app;
    app.init((ref UiBuilder ui) @safe {
        return RenderingSettingsCard(policy, (RenderPolicy next) @safe {
            policy = next;
            app.requestRebuild();
        });
    }, new SoftwareBackend(960, 420));

    app.dew.resize(960, 420);
    app.frame();

    bool clickLabel(string txt)
    {
        foreach (ref n; app.dew.ui.store.nodes)
            if ((n.kind == NodeKind.Button || n.kind == NodeKind.Text) && n.text == txt)
                return app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        return false;
    }

    assert(clickLabel("Grayscale"));
    assert(policy.fontSmoothing == FontSmoothingMode.grayscale);
    assert(clickLabel("Linear AA"));
    assert(policy.fontSmoothing == FontSmoothingMode.grayscale);
    assert(policy.vectorSmoothing == VectorSmoothingMode.linearAA);
}
