/// Reusable 2D vector and font smoothing settings component (`RenderingSettingsCard`).
module dui.render_settings;

import dew;
import dui.components;
import dui.deep_link;
import dui.icons_lucide;
import dui.state;
import dui.theme;
import dui.theme_paint;

private ClickHandler makeFontModeClick(RenderPolicy cur, FontSmoothingMode mode,
    void delegate(RenderPolicy) @safe onChange) @safe
{
    return () @safe {
        auto next = cur;
        next.fontSmoothing = mode;
        if (onChange !is null)
            onChange(next);
    };
}

private ClickHandler makeVectorModeClick(RenderPolicy cur, VectorSmoothingMode mode,
    void delegate(RenderPolicy) @safe onChange) @safe
{
    return () @safe {
        auto next = cur;
        next.vectorSmoothing = mode;
        if (onChange !is null)
            onChange(next);
    };
}

private string describeFontMode(FontSmoothingMode m) @safe pure nothrow
{
    final switch (m)
    {
    case FontSmoothingMode.osDefault:
        return "Inherits the host operating system ClearType / subpixel font smoothing setting.";
    case FontSmoothingMode.subpixel:
        return "Forces Windows ClearType Natural subpixel LCD filtering across UI labels and notes.";
    case FontSmoothingMode.subpixelGridFit:
        return "Uses ClearType subpixel rendering with crisp grid-fitted horizontal glyph stems.";
    case FontSmoothingMode.grayscale:
        return "Uses neutral grayscale anti-aliasing without RGB subpixel color fringes.";
    case FontSmoothingMode.aliased:
        return "Renders sharp bi-level aliased bitmap glyphs without smoothing.";
    }
}

private string describeVectorMode(VectorSmoothingMode m) @safe pure nothrow
{
    final switch (m)
    {
    case VectorSmoothingMode.osDefault:
        return "Uses the engine default gamma-linear edge blending tuned for crisp thin strokes.";
    case VectorSmoothingMode.linearAA:
        return "Gamma-correct linear-light anti-aliasing preventing washed-out thin lines and curves.";
    case VectorSmoothingMode.srgbAA:
        return "Standard sRGB-space alpha blending for smooth 2D edges and icons.";
    case VectorSmoothingMode.crisp:
        return "Snaps vector edge coverage without soft anti-aliasing halos.";
    }
}

/**
 * Reusable settings card exposing `dew.render_policy.RenderPolicy` controls and a live
 * typography + Lucide icon preview strip. Drop into any `dui` app's Settings page.
 */
Widget RenderingSettingsCard(RenderPolicy current, void delegate(RenderPolicy) @safe onChange,
    DeepLinkController* deepLink = null, string anchorKey = "settings.rendering") @trusted
{
    const hostCaps = detectHostRenderPolicy();

    static immutable FontSmoothingMode[5] fontModes = [
        FontSmoothingMode.osDefault,
        FontSmoothingMode.subpixel,
        FontSmoothingMode.subpixelGridFit,
        FontSmoothingMode.grayscale,
        FontSmoothingMode.aliased,
    ];
    Widget[] fontBtns;
    foreach (fm; fontModes)
    {
        const sel = current.fontSmoothing == fm;
        fontBtns ~= StyledButton(fontSmoothingLabel(fm),
            sel ? ButtonVariant.accent : ButtonVariant.bordered,
            makeFontModeClick(current, fm, onChange), false, sel);
    }

    static immutable VectorSmoothingMode[4] vecModes = [
        VectorSmoothingMode.osDefault,
        VectorSmoothingMode.linearAA,
        VectorSmoothingMode.srgbAA,
        VectorSmoothingMode.crisp,
    ];
    Widget[] vecBtns;
    foreach (vm; vecModes)
    {
        const sel = current.vectorSmoothing == vm;
        vecBtns ~= StyledButton(vectorSmoothingLabel(vm),
            sel ? ButtonVariant.accent : ButtonVariant.bordered,
            makeVectorModeClick(current, vm, onChange), false, sel);
    }

    auto previewStrip = hintSurface(
        HStack(
            VectorIcon(lucideSun(), 16),
            VectorIcon(lucideMoon(), 16),
            VectorIcon(lucideSettings(), 16),
            VectorIcon(lucidePaintbrush(), 16),
            VectorIcon(lucidePin(), 16),
            Separator(true).height(16),
            Label("AaBbCc 0123 — Crisp subpixel typography & icon stroke preview", LabelStyle.body).wrap(true).flexGrow(1)
        ).spacing(10).paddingXY(12, 8).width(Length.percent(100)).alignItems(AlignItems.Center),
        SurfaceRole.muted, true, 6f);

    auto card = Card(
        HStack(
            Label("2D & Font Rendering", LabelStyle.title3),
            Spacer(),
            Badge("Host: " ~ hostCaps.summary, BadgeVariant.outline)
        ).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center),
        Label("Font Smoothing", LabelStyle.headline),
        HStack(fontBtns).spacing(6).flexWrap(FlexWrap.Wrap).width(Length.percent(100)).alignItems(AlignItems.Center),
        Label(describeFontMode(current.fontSmoothing), LabelStyle.caption).wrap(true),
        Label("2D Vector & Icons", LabelStyle.headline),
        HStack(vecBtns).spacing(6).flexWrap(FlexWrap.Wrap).width(Length.percent(100)).alignItems(AlignItems.Center),
        Label(describeVectorMode(current.vectorSmoothing), LabelStyle.caption).wrap(true),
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
    }, new SoftwareBackend(720, 420));

    app.dew.resize(720, 420);
    app.frame();

    bool clickLabel(string txt)
    {
        foreach (ref n; app.dew.ui.store.nodes)
            if (n.kind == NodeKind.Button && n.text == txt)
                return app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        return false;
    }

    assert(clickLabel("Grayscale"));
    assert(policy.fontSmoothing == FontSmoothingMode.grayscale);
    assert(clickLabel("Linear AA"));
    assert(policy.fontSmoothing == FontSmoothingMode.grayscale);
    assert(policy.vectorSmoothing == VectorSmoothingMode.linearAA);
}
