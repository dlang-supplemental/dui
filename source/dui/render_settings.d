/// Reusable 2D vector and font smoothing settings component (`RenderingSettingsCard`).
module dui.render_settings;

import dew;
import dui.controls.select : CompoundModeToggle, SegmentItem;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label, VectorIcon;
import dui.icons_lucide;
import dui.layout.stack : Card, Separator, SettingRow;
import dui.navigation.deep_link;
import dui.state;
import dui.theme;
import dui.theme_paint;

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
        VectorSmoothingMode.linearAA,
        VectorSmoothingMode.srgbAA,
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

    auto fontToggle = CompoundModeToggle("render-font-smoothing", fontItems, fontActiveIdx, (size_t idx) @safe {
        if (idx < fontModes.length && onChange !is null)
        {
            auto next = current;
            next.fontSmoothing = fontModes[idx];
            onChange(next);
        }
    });

    auto vecToggle = CompoundModeToggle("render-vector-smoothing", vecItems, vecActiveIdx, (size_t idx) @safe {
        if (idx < vecModes.length && onChange !is null)
        {
            auto next = current;
            next.vectorSmoothing = vecModes[idx];
            onChange(next);
        }
    });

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
        SettingRow("Font Smoothing", describeFontMode(current.fontSmoothing), fontToggle),
        SettingRow("2D Vector & Icons", describeVectorMode(current.vectorSmoothing), vecToggle),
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
