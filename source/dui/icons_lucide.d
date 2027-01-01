/// Standard MIT-licensed Lucide SVG icons parsed via `dew.svg` into themed `IconGlyph*`.
module dui.icons_lucide;

import dew.icon : IconGlyph, IconColorSlot;
import dew.svg : parseSvgIcon;

private const(IconGlyph)* loadIcon(ref const(IconGlyph)* slot, string svgXml, string name,
    IconColorSlot colorSlot = IconColorSlot.fg) @trusted
{
    if (slot is null)
    {
        auto parsed = new IconGlyph[1];
        // parseSvgIcon returns immutable(IconGlyph); copy fields into mutable array then expose const*
        immutable g = parseSvgIcon(svgXml, name, colorSlot);
        parsed[0] = IconGlyph(g.name, g.viewBox, g.layers);
        slot = &parsed[0];
    }
    return slot;
}

private __gshared const(IconGlyph)*[string] gLucideCache;

private const(IconGlyph)* getCached(string name, string svgXml, IconColorSlot colorSlot = IconColorSlot.fg) @trusted
{
    if (auto p = name in gLucideCache)
        return *p;
    const(IconGlyph)* slot;
    auto ptr = loadIcon(slot, svgXml, name, colorSlot);
    gLucideCache[name] = ptr;
    return ptr;
}

const(IconGlyph)* lucideSun() @safe { return getCached("sun", import("lucide/sun.svg")); }
const(IconGlyph)* lucideMoon() @safe { return getCached("moon", import("lucide/moon.svg")); }
const(IconGlyph)* lucideSettings() @safe { return getCached("settings", import("lucide/settings.svg")); }
const(IconGlyph)* lucideX() @safe { return getCached("x", import("lucide/x.svg")); }
const(IconGlyph)* lucideExternalLink() @safe { return getCached("external-link", import("lucide/external-link.svg")); }
const(IconGlyph)* lucideDownload() @safe { return getCached("download", import("lucide/download.svg")); }
const(IconGlyph)* lucideChevronDown() @safe { return getCached("chevron-down", import("lucide/chevron-down.svg")); }
const(IconGlyph)* lucideChevronRight() @safe { return getCached("chevron-right", import("lucide/chevron-right.svg")); }
const(IconGlyph)* lucideChevronLeft() @safe { return getCached("chevron-left", import("lucide/chevron-left.svg")); }
const(IconGlyph)* lucideArrowLeft() @safe { return getCached("arrow-left", `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m12 19-7-7 7-7"/><path d="M19 12H5"/></svg>`); }
const(IconGlyph)* lucidePanelLeft() @safe { return getCached("panel-left", `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect width="18" height="18" x="3" y="3" rx="2"/><path d="M9 3v18"/></svg>`); }
const(IconGlyph)* lucideEllipsisVertical() @safe { return getCached("ellipsis-vertical", import("lucide/ellipsis-vertical.svg")); }
const(IconGlyph)* lucideSearch() @safe { return getCached("search", import("lucide/search.svg")); }
const(IconGlyph)* lucideFolder() @safe { return getCached("folder", import("lucide/folder.svg")); }
const(IconGlyph)* lucideFolderOpen() @safe { return getCached("folder-open", import("lucide/folder-open.svg")); }
const(IconGlyph)* lucidePin() @safe { return getCached("pin", import("lucide/pin.svg")); }
const(IconGlyph)* lucidePinOff() @safe { return getCached("pin-off", import("lucide/pin-off.svg")); }
const(IconGlyph)* lucideTrash() @safe { return getCached("trash", import("lucide/trash.svg")); }
const(IconGlyph)* lucideCopy() @safe { return getCached("copy", import("lucide/copy.svg")); }
const(IconGlyph)* lucideCheck() @safe { return getCached("check", import("lucide/check.svg")); }
const(IconGlyph)* lucidePlus() @safe { return getCached("plus", import("lucide/plus.svg")); }
const(IconGlyph)* lucideHouse() @safe { return getCached("house", import("lucide/house.svg")); }
const(IconGlyph)* lucideWrench() @safe { return getCached("wrench", import("lucide/wrench.svg")); }
const(IconGlyph)* lucideTerminal() @safe { return getCached("terminal", import("lucide/terminal.svg")); }
const(IconGlyph)* lucideSparkles() @safe { return getCached("sparkles", import("lucide/sparkles.svg")); }
const(IconGlyph)* lucideLayers() @safe { return getCached("layers", import("lucide/layers.svg")); }
const(IconGlyph)* lucideType() @safe { return getCached("type", import("lucide/type.svg")); }
const(IconGlyph)* lucideMessageSquare() @safe { return getCached("message-square", import("lucide/message-square.svg")); }
const(IconGlyph)* lucideBookOpen() @safe { return getCached("book-open", import("lucide/book-open.svg")); }
const(IconGlyph)* lucideSlidersHorizontal() @safe { return getCached("sliders-horizontal", import("lucide/sliders-horizontal.svg")); }
const(IconGlyph)* lucideLayoutGrid() @safe { return getCached("layout-grid", import("lucide/layout-grid.svg")); }
const(IconGlyph)* lucideList() @safe { return getCached("list", import("lucide/list.svg")); }
const(IconGlyph)* lucidePalette() @safe { return getCached("palette", import("lucide/palette.svg")); }
const(IconGlyph)* lucidePaintbrush() @safe { return getCached("paintbrush", import("lucide/paintbrush.svg")); }
const(IconGlyph)* lucideFileText() @safe { return getCached("file-text", import("lucide/file-text.svg")); }
const(IconGlyph)* lucideTextAlignStart() @safe { return getCached("text-align-start", import("lucide/text-align-start.svg")); }
const(IconGlyph)* lucideSquareCheck() @safe { return getCached("square-check", import("lucide/square-check.svg")); }
const(IconGlyph)* lucideHeading() @safe { return getCached("heading-1", import("lucide/heading-1.svg")); }
const(IconGlyph)* lucideListTodo() @safe { return getCached("list-todo", import("lucide/list-todo.svg")); }
const(IconGlyph)* lucideCode() @safe { return getCached("code", import("lucide/code.svg")); }
const(IconGlyph)* lucideBold() @safe { return getCached("a-large-small", import("lucide/a-large-small.svg")); }
const(IconGlyph)* lucideItalic() @safe { return getCached("italic", import("lucide/italic.svg")); }
const(IconGlyph)* lucideUnderline() @safe { return getCached("underline", import("lucide/underline.svg")); }
const(IconGlyph)* lucideStrikethrough() @safe { return getCached("strikethrough", import("lucide/strikethrough.svg")); }
const(IconGlyph)* lucideQuote() @safe { return getCached("quote", import("lucide/quote.svg")); }
const(IconGlyph)* lucideLink() @safe { return getCached("link", import("lucide/link.svg")); }
const(IconGlyph)* lucideUndo2() @safe { return getCached("undo-2", import("lucide/undo-2.svg")); }
const(IconGlyph)* lucideRedo2() @safe { return getCached("redo-2", import("lucide/redo-2.svg")); }
const(IconGlyph)* lucideSave() @safe { return getCached("save", import("lucide/save.svg")); }
const(IconGlyph)* lucideStickyNote() @safe { return getCached("sticky-note", import("lucide/sticky-note.svg")); }
const(IconGlyph)* lucideCpu() @safe { return getCached("cpu", import("lucide/cpu.svg")); }
const(IconGlyph)* lucideGlobe() @safe { return getCached("globe", import("lucide/globe.svg")); }
const(IconGlyph)* lucideShield() @safe { return getCached("shield", import("lucide/shield.svg")); }
const(IconGlyph)* lucideBug() @safe { return getCached("bug", import("lucide/bug.svg")); }
const(IconGlyph)* lucideInfo() @safe { return getCached("info", import("lucide/info.svg")); }
const(IconGlyph)* lucideRefreshCw() @safe { return getCached("refresh-cw", import("lucide/refresh-cw.svg")); }
const(IconGlyph)* lucideCircleArrowUp() @safe { return getCached("circle-arrow-up", import("lucide/circle-arrow-up.svg")); }
const(IconGlyph)* lucideVideo() @safe { return getCached("video", import("lucide/video.svg")); }
const(IconGlyph)* lucideChartLine() @safe { return getCached("chart-line", import("lucide/chart-line.svg")); }
const(IconGlyph)* lucideChartColumn() @safe { return getCached("chart-column", import("lucide/chart-column.svg")); }
const(IconGlyph)* lucideActivity() @safe { return getCached("activity", import("lucide/activity.svg")); }
const(IconGlyph)* lucideMonitor() @safe { return getCached("monitor", import("lucide/monitor.svg")); }
const(IconGlyph)* lucideGauge() @safe { return getCached("gauge", import("lucide/gauge.svg")); }

unittest
{
    assert(lucideSun() !is null && lucideSun().layers.length > 0);
    assert(lucidePin() !is null && lucidePin().layers.length > 0);
    assert(lucideTrash() !is null && lucideTrash().layers.length > 0);
    assert(lucidePaintbrush() !is null && lucidePaintbrush().layers.length > 0);
    assert(lucideExternalLink() !is null && lucideExternalLink().layers.length > 0);
    assert(lucideDownload() !is null && lucideDownload().layers.length > 0);
    assert(lucideRefreshCw() !is null && lucideRefreshCw().layers.length > 0);
    assert(lucideCircleArrowUp() !is null && lucideCircleArrowUp().layers.length >= 3);
    assert(lucideVideo() !is null && lucideVideo().layers.length > 0);
    assert(lucideChartLine() !is null && lucideActivity() !is null && lucideMonitor() !is null);
    assert(lucideChartColumn() !is null && lucideGauge() !is null);
}
