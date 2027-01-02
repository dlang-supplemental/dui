/// Inline live preview widget for `dui.window.launch_splash` overlays.
/// Shows the transparent geometric silhouette, metallic sheen, drop shadow, artwork,
/// version pill, and loading bar over an optional transparency checkerboard.
module dui.display.splash_preview;

import core.time : MonoTime;
import dew;
import dui.theme : ThemeTokens;
import dui.theme_paint : hintCustomPaint, hintLiveAnimation;
import dew.display_list : ColorRgba;
import dui.window.launch_splash : LaunchSplashConfig, renderSplashFrameRgba, SplashArtworkFn,
    SplashFinish, SplashShape, SplashShapeSdfFn;
import std.algorithm : max, min;
import std.string : toLower;

private __gshared MonoTime gPreviewStart;
private __gshared bool gPreviewStartInit;

private float livePreviewElapsedSec() @trusted nothrow
{
    if (!gPreviewStartInit)
    {
        gPreviewStartInit = true;
        gPreviewStart = MonoTime.currTime;
        return 0.35f;
    }
    return cast(float)(MonoTime.currTime - gPreviewStart).total!"usecs" / 1_000_000.0f;
}

/// Parse a string name into `SplashShape` (default: `SplashShape.puzzleTile`).
SplashShape parseSplashShape(string name) @safe pure nothrow
{
    switch (name)
    {
    case "chamferOctagon":
    case "chamfer":
    case "octagon":
        return SplashShape.chamferOctagon;
    case "squircle":
        return SplashShape.squircle;
    case "diamondCrest":
    case "diamond":
        return SplashShape.diamondCrest;
    case "custom":
        return SplashShape.custom;
    default:
        return SplashShape.puzzleTile;
    }
}

/// Parse a string name into `SplashFinish` (default: `SplashFinish.brushedObsidian`).
SplashFinish parseSplashFinish(string name) @safe pure nothrow
{
    switch (name)
    {
    case "liquidTitanium":
    case "titanium":
        return SplashFinish.liquidTitanium;
    case "moltenCrimson":
    case "crimson":
        return SplashFinish.moltenCrimson;
    case "prismChrome":
    case "chrome":
    case "prism":
        return SplashFinish.prismChrome;
    default:
        return SplashFinish.brushedObsidian;
    }
}

/// Canonical display names for `SplashShape` selectors.
static immutable string[4] splashShapeIds = ["puzzleTile", "chamferOctagon", "squircle", "diamondCrest"];
static immutable string[4] splashShapeLabels = ["Puzzle Tile", "Chamfer Octagon", "Squircle", "Diamond Crest"];

/// Canonical display names for `SplashFinish` selectors.
static immutable string[4] splashFinishIds = ["brushedObsidian", "liquidTitanium", "moltenCrimson", "prismChrome"];
static immutable string[4] splashFinishLabels = ["Obsidian", "Titanium", "Molten Crimson", "Prism Chrome"];

/// Build an inline widget rendering a live preview of `cfg` over an optional transparency checkerboard.
/// Pass `fixedTimeSec >= 0` for deterministic screenshots or static thumbnails.
Widget LaunchSplashPreview(LaunchSplashConfig cfg, float previewW = 300f, float previewH = 300f,
    bool showCheckerboard = true, float fixedTimeSec = -1.0f) @trusted
{
    const uint texW = cast(uint) max(128.0f, min(380.0f, previewW));
    const uint texH = cast(uint) max(128.0f, min(380.0f, previewH));

    auto box = Container().width(previewW).height(previewH);
    hintCustomPaint(box, (ref DisplayList list, const ref ThemeTokens tokens, float x, float y, float w, float h) @trusted {
        const c = tokens.colors;
        const bool isDark = c.windowBackground.r < 128;

        if (showCheckerboard)
        {
            list.fillRoundedRect(x, y, w, h, 10f, isDark ? ColorRgba.rgb(26, 28, 34) : ColorRgba.rgb(232, 235, 240));
            list.clipPush(x + 1, y + 1, max(1f, w - 2), max(1f, h - 2));
            const float cell = 12f;
            const ColorRgba alt = isDark ? ColorRgba.rgb(34, 37, 45) : ColorRgba.rgb(218, 222, 230);
            for (float gy = 0; gy < h; gy += cell)
            {
                const int ri = cast(int)(gy / cell);
                for (float gx = 0; gx < w; gx += cell)
                {
                    const int ci = cast(int)(gx / cell);
                    if (((ri + ci) & 1) == 0)
                        list.fillRect(x + gx, y + gy, min(cell, w - gx), min(cell, h - gy), alt);
                }
            }
            list.clipPop();
            list.strokeRoundedRect(x, y, w, h, 10f, c.controlBorder, 1.0f);
        }

        const float t = (fixedTimeSec >= 0.0f) ? fixedTimeSec : livePreviewElapsedSec();
        auto rgba = cachedSplashPreviewFrame(cfg, t, texW, texH, fixedTimeSec >= 0.0f);
        list.imageBlit(x, y, w, h, texW, texH, snapshotSplashPreviewBlit(rgba), 1.0f, ImageFit.contain);
    });

    if (cfg.animated && fixedTimeSec < 0.0f)
        hintLiveAnimation(box);
    return box;
}

private struct SplashPreviewCache
{
    uint w, h;
    float timeQ;
    bool frozen;
    SplashShape shape;
    SplashFinish finish;
    ColorRgba accent;
    float progress;
    bool animated;
    SplashArtworkFn customArtwork;
    SplashShapeSdfFn customSdf;
    string appName;
    string editionTag;
    string versionText;
    string statusText;
    ubyte[] rgba;
}

private SplashPreviewCache gSplashPreviewCache;

private const(ubyte)[] cachedSplashPreviewFrame(LaunchSplashConfig cfg, float t, uint texW, uint texH, bool frozen) @trusted
{
    const float timeQ = frozen ? t : (cast(int)(t * 60.0f + 0.5f) / 60.0f);
    if (gSplashPreviewCache.rgba.length == cast(size_t) texW * texH * 4
        && gSplashPreviewCache.w == texW && gSplashPreviewCache.h == texH
        && gSplashPreviewCache.timeQ == timeQ && gSplashPreviewCache.frozen == frozen
        && gSplashPreviewCache.shape == cfg.shape && gSplashPreviewCache.finish == cfg.finish
        && gSplashPreviewCache.accent == cfg.accent
        && gSplashPreviewCache.customArtwork is cfg.customArtwork
        && gSplashPreviewCache.customSdf is cfg.customSdf
        && gSplashPreviewCache.progress == cfg.progress && gSplashPreviewCache.animated == cfg.animated
        && gSplashPreviewCache.appName == cfg.appName && gSplashPreviewCache.editionTag == cfg.editionTag
        && gSplashPreviewCache.versionText == cfg.versionText && gSplashPreviewCache.statusText == cfg.statusText)
        return gSplashPreviewCache.rgba;

    renderSplashFrameRgba(cfg, t, texW, texH, gSplashPreviewCache.rgba);
    gSplashPreviewCache.w = texW;
    gSplashPreviewCache.h = texH;
    gSplashPreviewCache.timeQ = timeQ;
    gSplashPreviewCache.frozen = frozen;
    gSplashPreviewCache.shape = cfg.shape;
    gSplashPreviewCache.finish = cfg.finish;
    gSplashPreviewCache.accent = cfg.accent;
    gSplashPreviewCache.customArtwork = cfg.customArtwork;
    gSplashPreviewCache.customSdf = cfg.customSdf;
    gSplashPreviewCache.progress = cfg.progress;
    gSplashPreviewCache.animated = cfg.animated;
    gSplashPreviewCache.appName = cfg.appName;
    gSplashPreviewCache.editionTag = cfg.editionTag;
    gSplashPreviewCache.versionText = cfg.versionText;
    gSplashPreviewCache.statusText = cfg.statusText;
    return gSplashPreviewCache.rgba;
}

private ubyte[][3] gSplashPreviewBlit;
private uint gSplashPreviewBlitSlot;

private const(ubyte)[] snapshotSplashPreviewBlit(const(ubyte)[] src) @trusted
{
    gSplashPreviewBlitSlot = (gSplashPreviewBlitSlot + 1) % gSplashPreviewBlit.length;
    auto dst = gSplashPreviewBlit[gSplashPreviewBlitSlot];
    if (dst.length != src.length)
        dst.length = src.length;
    dst[] = src[];
    gSplashPreviewBlit[gSplashPreviewBlitSlot] = dst;
    return dst;
}
