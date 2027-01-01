/// Stock DUI chrome icons copied from the DevHome sidebar set.
/// Every layer uses `IconColorSlot.fg` so the glyphs stay monochrome.
module dui.icons;

import dew.display_list : ColorRgba;
import dew.icon;

static immutable IconGlyph duiIconHome = IconGlyph("dui-home", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.8f, true, ColorRgba.init, [
        IconPrim.moveTo(3.5f, 11.2f),
        IconPrim.lineTo(12f, 4f),
        IconPrim.lineTo(20.5f, 11.2f),
        IconPrim.moveTo(6f, 9.5f),
        IconPrim.lineTo(6f, 20f),
        IconPrim.lineTo(18f, 20f),
        IconPrim.lineTo(18f, 9.5f),
    ]),
    IconLayer(IconColorSlot.fg, false, 1.7f, true, ColorRgba.init, [
        IconPrim.moveTo(10f, 20f),
        IconPrim.lineTo(10f, 14.2f),
        IconPrim.lineTo(14f, 14.2f),
        IconPrim.lineTo(14f, 20f),
    ]),
]);

static immutable IconGlyph duiIconProjects = IconGlyph("dui-projects", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.moveTo(3f, 6.5f),
        IconPrim.lineTo(9.2f, 6.5f),
        IconPrim.lineTo(11.2f, 8.8f),
        IconPrim.lineTo(20.5f, 8.8f),
        IconPrim.lineTo(20.5f, 19f),
        IconPrim.lineTo(3f, 19f),
        IconPrim.close(),
    ]),
    IconLayer(IconColorSlot.fg, false, 1.6f, true, ColorRgba.init, [
        IconPrim.line(7f, 13.8f, 17f, 13.8f),
    ]),
]);

static immutable IconGlyph duiIconTools = IconGlyph("dui-tools", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.line(5f, 19f, 14f, 10f),
        IconPrim.moveTo(13.5f, 6.5f),
        IconPrim.lineTo(17.5f, 10.5f),
        IconPrim.lineTo(19.5f, 8.5f),
        IconPrim.lineTo(15.5f, 4.5f),
        IconPrim.close(),
    ]),
    IconLayer(IconColorSlot.fg, false, 1.7f, true, ColorRgba.init, [
        IconPrim.line(16.5f, 13.5f, 19.5f, 19f),
    ]),
]);

static immutable IconGlyph duiIconEnvironments = IconGlyph("dui-environments", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.moveTo(12f, 4f),
        IconPrim.lineTo(20f, 8.5f),
        IconPrim.lineTo(12f, 13f),
        IconPrim.lineTo(4f, 8.5f),
        IconPrim.close(),
    ]),
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.moveTo(4f, 13.5f),
        IconPrim.lineTo(12f, 18f),
        IconPrim.lineTo(20f, 13.5f),
    ]),
]);

static immutable IconGlyph duiIconStorage = IconGlyph("dui-storage", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.rect(4f, 4.5f, 16f, 6f, 2f),
        IconPrim.rect(4f, 13.5f, 16f, 6f, 2f),
    ]),
    IconLayer(IconColorSlot.fg, true, 0f, true, ColorRgba.init, [
        IconPrim.circle(16.5f, 7.5f, 1.2f),
        IconPrim.circle(16.5f, 16.5f, 1.2f),
    ]),
]);

static immutable IconGlyph duiIconDependencies = IconGlyph("dui-dependencies", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.circle(6f, 6.5f, 2.5f),
        IconPrim.circle(18f, 6.5f, 2.5f),
        IconPrim.circle(12f, 17.5f, 2.5f),
    ]),
    IconLayer(IconColorSlot.fg, false, 1.6f, true, ColorRgba.init, [
        IconPrim.line(8.2f, 7.6f, 10.6f, 15.2f),
        IconPrim.line(15.8f, 7.6f, 13.4f, 15.2f),
        IconPrim.line(8.5f, 6.5f, 15.5f, 6.5f),
    ]),
]);

static immutable IconGlyph duiIconFolder = IconGlyph("dui-folder", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.moveTo(3f, 6.5f),
        IconPrim.lineTo(9.5f, 6.5f),
        IconPrim.lineTo(11.5f, 8.8f),
        IconPrim.lineTo(20.5f, 8.8f),
        IconPrim.lineTo(20.5f, 19f),
        IconPrim.lineTo(3f, 19f),
        IconPrim.close(),
    ]),
]);

static immutable IconGlyph duiIconInspect = IconGlyph("dui-inspect", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.rect(3.5f, 4.5f, 17f, 15f, 2f),
        IconPrim.line(3.5f, 9f, 20.5f, 9f),
    ]),
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.moveTo(9f, 12.5f),
        IconPrim.lineTo(6.8f, 14.5f),
        IconPrim.lineTo(9f, 16.5f),
        IconPrim.moveTo(15f, 12.5f),
        IconPrim.lineTo(17.2f, 14.5f),
        IconPrim.lineTo(15f, 16.5f),
        IconPrim.line(13f, 12f, 11f, 17f),
    ]),
]);

static immutable IconGlyph duiIconSettings = IconGlyph("dui-settings", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.circle(12f, 12f, 2.9f),
        IconPrim.moveTo(10.6f, 2.5f),
        IconPrim.lineTo(13.4f, 2.5f),
        IconPrim.lineTo(13.9f, 4.9f),
        IconPrim.lineTo(15.7f, 5.6f),
        IconPrim.lineTo(17.7f, 4.3f),
        IconPrim.lineTo(19.7f, 6.3f),
        IconPrim.lineTo(18.4f, 8.3f),
        IconPrim.lineTo(19.1f, 10.1f),
        IconPrim.lineTo(21.5f, 10.6f),
        IconPrim.lineTo(21.5f, 13.4f),
        IconPrim.lineTo(19.1f, 13.9f),
        IconPrim.lineTo(18.4f, 15.7f),
        IconPrim.lineTo(19.7f, 17.7f),
        IconPrim.lineTo(17.7f, 19.7f),
        IconPrim.lineTo(15.7f, 18.4f),
        IconPrim.lineTo(13.9f, 19.1f),
        IconPrim.lineTo(13.4f, 21.5f),
        IconPrim.lineTo(10.6f, 21.5f),
        IconPrim.lineTo(10.1f, 19.1f),
        IconPrim.lineTo(8.3f, 18.4f),
        IconPrim.lineTo(6.3f, 19.7f),
        IconPrim.lineTo(4.3f, 17.7f),
        IconPrim.lineTo(5.6f, 15.7f),
        IconPrim.lineTo(4.9f, 13.9f),
        IconPrim.lineTo(2.5f, 13.4f),
        IconPrim.lineTo(2.5f, 10.6f),
        IconPrim.lineTo(4.9f, 10.1f),
        IconPrim.lineTo(5.6f, 8.3f),
        IconPrim.lineTo(4.3f, 6.3f),
        IconPrim.lineTo(6.3f, 4.3f),
        IconPrim.lineTo(8.3f, 5.6f),
        IconPrim.lineTo(10.1f, 4.9f),
        IconPrim.close(),
    ]),
]);

static immutable IconGlyph duiIconBook = IconGlyph("dui-book", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.moveTo(5f, 5f),
        IconPrim.lineTo(11.2f, 5f),
        IconPrim.lineTo(12f, 6.4f),
        IconPrim.lineTo(12.8f, 5f),
        IconPrim.lineTo(19f, 5f),
        IconPrim.lineTo(19f, 19f),
        IconPrim.lineTo(12.8f, 19f),
        IconPrim.lineTo(12f, 17.6f),
        IconPrim.lineTo(11.2f, 19f),
        IconPrim.lineTo(5f, 19f),
        IconPrim.close(),
        IconPrim.line(12f, 6.4f, 12f, 17.6f),
    ]),
]);

static immutable IconGlyph duiIconGlobe = IconGlyph("dui-globe", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.circle(12f, 12f, 8.2f),
        IconPrim.line(3.8f, 12f, 20.2f, 12f),
        IconPrim.moveTo(12f, 3.8f),
        IconPrim.cubicTo(9.2f, 6.6f, 9.2f, 17.4f, 12f, 20.2f),
        IconPrim.moveTo(12f, 3.8f),
        IconPrim.cubicTo(14.8f, 6.6f, 14.8f, 17.4f, 12f, 20.2f),
    ]),
]);

static immutable IconGlyph duiIconSliders = IconGlyph("dui-sliders", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.line(4f, 7f, 20f, 7f),
        IconPrim.line(4f, 12f, 20f, 12f),
        IconPrim.line(4f, 17f, 20f, 17f),
    ]),
    IconLayer(IconColorSlot.fg, true, 0f, true, ColorRgba.init, [
        IconPrim.circle(9f, 7f, 1.7f),
        IconPrim.circle(15f, 12f, 1.7f),
        IconPrim.circle(11f, 17f, 1.7f),
    ]),
]);

static immutable IconGlyph duiIconType = IconGlyph("dui-type", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.line(6f, 6f, 18f, 6f),
        IconPrim.line(12f, 6f, 12f, 18.5f),
        IconPrim.line(8.5f, 18.5f, 15.5f, 18.5f),
    ]),
]);

static immutable IconGlyph duiIconActivity = IconGlyph("dui-activity", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.moveTo(3.5f, 13f),
        IconPrim.lineTo(7.5f, 13f),
        IconPrim.lineTo(10f, 6.5f),
        IconPrim.lineTo(14f, 18f),
        IconPrim.lineTo(16.5f, 13f),
        IconPrim.lineTo(20.5f, 13f),
    ]),
]);

static immutable IconGlyph duiIconChart = IconGlyph("dui-chart", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.moveTo(4f, 18.5f),
        IconPrim.lineTo(4f, 5.5f),
        IconPrim.moveTo(4f, 18.5f),
        IconPrim.lineTo(20f, 18.5f),
        IconPrim.moveTo(7f, 14.5f),
        IconPrim.lineTo(11f, 10f),
        IconPrim.lineTo(14f, 13f),
        IconPrim.lineTo(19f, 7.5f),
    ]),
]);

static immutable IconGlyph duiIconGrid = IconGlyph("dui-grid", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.rect(4f, 4f, 6.5f, 6.5f, 1.2f),
        IconPrim.rect(13.5f, 4f, 6.5f, 6.5f, 1.2f),
        IconPrim.rect(4f, 13.5f, 6.5f, 6.5f, 1.2f),
        IconPrim.rect(13.5f, 13.5f, 6.5f, 6.5f, 1.2f),
    ]),
]);

static immutable IconGlyph duiIconCheck = IconGlyph("dui-check", 24f, [
    IconLayer(IconColorSlot.fg, false, 1.75f, true, ColorRgba.init, [
        IconPrim.rect(4.5f, 4.5f, 15f, 15f, 2.2f),
        IconPrim.moveTo(8f, 12.2f),
        IconPrim.lineTo(10.8f, 15.2f),
        IconPrim.lineTo(16.2f, 8.8f),
    ]),
]);

unittest
{
    const(IconGlyph)*[] glyphs = [
        &duiIconHome, &duiIconProjects, &duiIconTools, &duiIconEnvironments,
        &duiIconStorage, &duiIconDependencies, &duiIconSettings,
    ];
    foreach (g; glyphs)
    {
        assert(g.layers.length >= 1);
        foreach (layer; g.layers)
            assert(layer.slot == IconColorSlot.fg);
    }
}
