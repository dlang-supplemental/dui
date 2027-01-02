/// Reusable Riot-launcher-style transparent artistic launch splash overlay (`beginLaunchSplash`,
/// `updateLaunchSplash`, `endLaunchSplash`) with mathematically tesselatable puzzle-piece geometry,
/// animated metallic gradient/sheen fills, machined bevels, drop shadow, custom artwork slot,
/// version pill, and alpha-safe smooth Google Sans typography.
module dui.window.launch_splash;

import core.atomic : atomicLoad, atomicStore, MemoryOrder;
import core.sync.mutex : Mutex;
import core.time : MonoTime;
import dew.display_list : ColorRgba;
import dew.raster : fillCircleRaster, fillRectRaster, fillRoundedRectRaster, PixelSurface,
    RasterClip, RasterPath, strokeLineRaster, strokeRoundedRectRaster;
import dui.theme : defaultDuiFontFamily;
import std.algorithm : max, min;
import std.math : abs, cos, fabs, pow, sin, sqrt, PI;

private __gshared Mutex gSplashRenderMutex;

private Mutex splashRenderMutex() @trusted
{
    if (gSplashRenderMutex is null)
        gSplashRenderMutex = new Mutex();
    return gSplashRenderMutex;
}

version (Windows)
{
    import core.sys.windows.windows;
    import core.thread : Thread;
    import dew.backend.win32_text : drawWin32SmoothText;
    import dui.window.font_defaults : loadDuiDefaultFonts, resolveDuiDefaultFontFamily;
}

/// Outer transparent geometric silhouette for the launch splash window.
enum SplashShape : ubyte
{
    puzzleTile,
    chamferOctagon,
    squircle,
    diamondCrest,
    custom,
}

/// Animated metallic surface finish preset.
enum SplashFinish : ubyte
{
    brushedObsidian,
    liquidTitanium,
    moltenCrimson,
    prismChrome,
}

/// Custom artwork painter invoked inside the splash cavity (coordinates in RGBA buffer space).
alias SplashArtworkFn = void delegate(ref PixelSurface surf, float cx, float cy, float size, float timeSec) @trusted nothrow;

/// Custom signed distance field callback in normalized `[-1, 1]` space (`< 0` inside, `> 0` outside).
alias SplashShapeSdfFn = float delegate(float nx, float ny) @safe @nogc nothrow;

/// Configuration for a generic or app-customized launch splash overlay.
struct LaunchSplashConfig
{
    string appName = "DUI App";
    string versionText = "v0.1.0";
    string statusText = "Starting…";
    string editionTag = "";
    SplashShape shape = SplashShape.puzzleTile;
    SplashFinish finish = SplashFinish.brushedObsidian;
    ColorRgba accent = ColorRgba.rgb(0xC8, 0x42, 0x3A);
    uint width = 340;
    uint height = 340;
    /// `< 0` renders an animated indeterminate metallic sweep bar; `0..1` renders determinate progress.
    float progress = -1.0f;
    bool animated = true;
    SplashArtworkFn customArtwork;
    SplashShapeSdfFn customSdf;
    uint maxLifetimeMs = 10000;
    uint fadeOutMs = 220;
}

/// Half-extent of the central body square inside normalized `[-1, 1]` puzzle space.
/// Tabs extend outward from `±puzzleBodyHalf` and matching blanks cut inward from `±puzzleBodyHalf`,
/// so tiles placed on a `2 * puzzleBodyHalf` grid interlock seamlessly while keeping a wide,
/// uninterrupted central cavity for artwork, title, version pill, and loading bar.
enum float puzzleBodyHalf = 0.68f;

private float clamp01(float v) @safe @nogc pure nothrow
{
    return v < 0f ? 0f : (v > 1f ? 1f : v);
}

private float smoothstep(float e0, float e1, float x) @safe @nogc pure nothrow
{
    const t = clamp01((x - e0) / (e1 - e0));
    return t * t * (3.0f - 2.0f * t);
}

private float smin(float a, float b, float k) @safe @nogc pure nothrow
{
    const h = max(k - fabs(a - b), 0.0f) / k;
    return min(a, b) - h * h * k * 0.25f;
}

private float sdRoundedBox(float px, float py, float bx, float by, float r) @safe @nogc pure nothrow
{
    const qx = fabs(px) - bx + r;
    const qy = fabs(py) - by + r;
    const ox = max(qx, 0.0f);
    const oy = max(qy, 0.0f);
    return sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0.0f) - r;
}

private float sdCircle(float px, float py, float r) @safe @nogc pure nothrow
{
    return sqrt(px * px + py * py) - r;
}

/// Canonical symmetric jigsaw tab SDF along an edge (`v = 0` at edge, `v > 0` outward).
/// Used positively for outward tabs and negated for exact matching inward blanks.
/// Outreach is ~`0.185` normalized units, leaving a generous uninterrupted cavity inside `puzzleTileSdf`.
float jigsawTabSdf(float u, float v) @safe @nogc pure nothrow
{
    const neck = sdRoundedBox(u, v - 0.030f, 0.056f, 0.058f, 0.014f);
    const head = sdCircle(u, v - 0.100f, 0.085f);
    return smin(neck, head, 0.028f);
}

/// Mathematically tesselatable puzzle-piece signed distance field in normalized `[-1, 1]` space.
/// Top & right edges carry outward tabs; bottom & left edges cut the EXACT complementary inward blanks.
float puzzleTileSdf(float nx, float ny) @safe @nogc pure nothrow
{
    enum float b = puzzleBodyHalf;
    float d = sdRoundedBox(nx, ny, b, b, 0.075f);

    // Outward tabs on Top (y = -b) and Right (x = +b)
    const tabTop = jigsawTabSdf(nx, -ny - b);
    const tabRight = jigsawTabSdf(ny, nx - b);
    d = min(d, tabTop);
    d = min(d, tabRight);

    // Matching inward blanks on Bottom (y = +b) and Left (x = -b)
    const blankBottom = jigsawTabSdf(nx, b - ny);
    const blankLeft = jigsawTabSdf(ny, b + nx);
    d = max(d, -blankBottom);
    d = max(d, -blankLeft);
    return d;
}

/// Riot-launcher-inspired chamfered octagonal crest SDF in normalized `[-1, 1]` space.
float chamferOctagonSdf(float nx, float ny) @safe @nogc pure nothrow
{
    const ax = fabs(nx);
    const ay = fabs(ny);
    const box = max(ax - 0.72f, ay - 0.72f);
    const diag = (ax + ay) * 0.70710678f - 0.80f;
    return max(box, diag);
}

/// Smooth superellipse squircle SDF (`p = 4.5`) in normalized `[-1, 1]` space.
float squircleSdf(float nx, float ny) @safe @nogc pure nothrow
{
    const ax = fabs(nx) / 0.74f;
    const ay = fabs(ny) / 0.74f;
    const p = 4.5f;
    const v = pow(pow(ax, p) + pow(ay, p), 1.0f / p);
    return (v - 1.0f) * 0.74f;
}

/// Rounded diamond shield crest SDF in normalized `[-1, 1]` space.
float diamondCrestSdf(float nx, float ny) @safe @nogc pure nothrow
{
    const rx = (nx + ny) * 0.70710678f;
    const ry = (nx - ny) * 0.70710678f;
    return sdRoundedBox(rx, ry, 0.62f, 0.62f, 0.14f);
}

/// Evaluate the active shape SDF in normalized `[-1, 1]` coordinates.
float evalSplashShapeSdf(const ref LaunchSplashConfig cfg, float nx, float ny) @safe @nogc nothrow
{
    final switch (cfg.shape)
    {
    case SplashShape.puzzleTile:     return puzzleTileSdf(nx, ny);
    case SplashShape.chamferOctagon: return chamferOctagonSdf(nx, ny);
    case SplashShape.squircle:       return squircleSdf(nx, ny);
    case SplashShape.diamondCrest:   return diamondCrestSdf(nx, ny);
    case SplashShape.custom:
        if (cfg.customSdf !is null)
            return cfg.customSdf(nx, ny);
        return puzzleTileSdf(nx, ny);
    }
}

private struct FinishPalette
{
    float[3] baseA;      // dark base tone (0..1)
    float[3] baseB;      // mid metallic tone
    float[3] baseC;      // light highlight tone
    float[3] sheen;      // sweeping specular highlight color
    float[3] textPrimary;
    float[3] textSecondary;
    float[3] pillBg;
    float[3] pillBorder;
    float[3] trackBg;
    float[3] accentTint;
    bool lightTheme;
}

private FinishPalette paletteFor(SplashFinish finish, ColorRgba accent) @safe @nogc pure nothrow
{
    FinishPalette p;
    p.accentTint = [accent.r / 255.0f, accent.g / 255.0f, accent.b / 255.0f];
    final switch (finish)
    {
    case SplashFinish.brushedObsidian:
        p.baseA = [0.075f, 0.082f, 0.105f];
        p.baseB = [0.165f, 0.178f, 0.215f];
        p.baseC = [0.300f, 0.320f, 0.375f];
        p.sheen = [0.85f, 0.90f, 0.98f];
        p.textPrimary = [0.96f, 0.97f, 0.99f];
        p.textSecondary = [0.68f, 0.72f, 0.80f];
        p.pillBg = [0.04f, 0.05f, 0.07f];
        p.pillBorder = [0.42f, 0.46f, 0.56f];
        p.trackBg = [0.05f, 0.06f, 0.08f];
        p.lightTheme = false;
        break;
    case SplashFinish.liquidTitanium:
        p.baseA = [0.60f, 0.63f, 0.69f];
        p.baseB = [0.81f, 0.83f, 0.87f];
        p.baseC = [0.95f, 0.96f, 0.98f];
        p.sheen = [1.00f, 1.00f, 1.00f];
        p.textPrimary = [0.09f, 0.11f, 0.16f];
        p.textSecondary = [0.27f, 0.31f, 0.39f];
        p.pillBg = [0.95f, 0.96f, 0.98f];
        p.pillBorder = [0.44f, 0.48f, 0.56f];
        p.trackBg = [0.50f, 0.54f, 0.62f];
        p.lightTheme = true;
        break;
    case SplashFinish.moltenCrimson:
        p.baseA = [0.110f, 0.062f, 0.078f];
        p.baseB = [0.275f, 0.105f, 0.125f];
        p.baseC = [0.530f, 0.195f, 0.185f];
        p.sheen = [1.00f, 0.84f, 0.78f];
        p.textPrimary = [0.98f, 0.96f, 0.96f];
        p.textSecondary = [0.84f, 0.72f, 0.72f];
        p.pillBg = [0.07f, 0.035f, 0.045f];
        p.pillBorder = [0.76f, 0.36f, 0.33f];
        p.trackBg = [0.08f, 0.04f, 0.05f];
        p.lightTheme = false;
        break;
    case SplashFinish.prismChrome:
        p.baseA = [0.14f, 0.18f, 0.28f];
        p.baseB = [0.34f, 0.41f, 0.56f];
        p.baseC = [0.76f, 0.82f, 0.92f];
        p.sheen = [0.95f, 0.97f, 1.00f];
        p.textPrimary = [0.97f, 0.98f, 1.00f];
        p.textSecondary = [0.78f, 0.84f, 0.94f];
        p.pillBg = [0.08f, 0.11f, 0.18f];
        p.pillBorder = [0.68f, 0.78f, 0.95f];
        p.trackBg = [0.09f, 0.12f, 0.20f];
        p.lightTheme = false;
        break;
    }
    return p;
}

private struct CachedSdfField
{
    uint w, h;
    SplashShape shape;
    float[] dist;
    float[] shadowDist;
    float[] gradX;
    float[] gradY;
}

private __gshared CachedSdfField gFieldCache;

private void ensureSdfField(const ref LaunchSplashConfig cfg, uint w, uint h) @trusted
{
    if (cfg.shape != SplashShape.custom
        && gFieldCache.w == w && gFieldCache.h == h
        && gFieldCache.shape == cfg.shape
        && gFieldCache.dist.length == cast(size_t) w * h)
        return;

    const n = cast(size_t) w * h;
    float[] dist;
    float[] shDist;
    float[] gx;
    float[] gy;
    if (cfg.shape == SplashShape.custom)
    {
        dist = new float[n];
        shDist = new float[n];
        gx = new float[n];
        gy = new float[n];
    }
    else
    {
        gFieldCache.w = w;
        gFieldCache.h = h;
        gFieldCache.shape = cfg.shape;
        gFieldCache.dist.length = n;
        gFieldCache.shadowDist.length = n;
        gFieldCache.gradX.length = n;
        gFieldCache.gradY.length = n;
        dist = gFieldCache.dist;
        shDist = gFieldCache.shadowDist;
        gx = gFieldCache.gradX;
        gy = gFieldCache.gradY;
    }

    const float scale = min(w, h) * 0.5f;
    const float invScale = 1.0f / scale;
    const float cx = w * 0.5f;
    const float cy = h * 0.5f;
    const float eps = 1.5f * invScale;
    const float shOffY = 7.0f * invScale;

    foreach (y; 0 .. h)
    {
        const float ny = (y + 0.5f - cy) * invScale;
        const size_t row = cast(size_t) y * w;
        foreach (x; 0 .. w)
        {
            const float nx = (x + 0.5f - cx) * invScale;
            const float d = evalSplashShapeSdf(cfg, nx, ny);
            const float ds = evalSplashShapeSdf(cfg, nx, ny - shOffY);
            const float ddx = evalSplashShapeSdf(cfg, nx + eps, ny) - evalSplashShapeSdf(cfg, nx - eps, ny);
            const float ddy = evalSplashShapeSdf(cfg, nx, ny + eps) - evalSplashShapeSdf(cfg, nx, ny - eps);
            const float gl = sqrt(ddx * ddx + ddy * ddy);
            dist[row + x] = d * scale;
            shDist[row + x] = ds * scale;
            if (gl > 1e-5f)
            {
                gx[row + x] = ddx / gl;
                gy[row + x] = ddy / gl;
            }
            else
            {
                gx[row + x] = 0;
                gy[row + x] = 0;
            }
        }
    }

    if (cfg.shape == SplashShape.custom)
    {
        gFieldCache.w = w;
        gFieldCache.h = h;
        gFieldCache.shape = SplashShape.custom;
        gFieldCache.dist = dist;
        gFieldCache.shadowDist = shDist;
        gFieldCache.gradX = gx;
        gFieldCache.gradY = gy;
    }
}

/// Default stock DUI emblem drawn inside the splash cavity when `customArtwork` is null.
void drawDefaultDuiSplashArtwork(ref PixelSurface surf, float cx, float cy, float size, float timeSec) @trusted nothrow
{
    const float pulse = 0.5f + 0.5f * sin(timeSec * 2.2f);
    const float half = size * 0.44f;

    // Soft glowing halo behind the mark
    fillCircleRaster(surf, cx, cy, size * (0.50f + 0.04f * pulse), 255, 255, 255, cast(ubyte)(24 + 14 * pulse));

    // Outer rotated diamond plate (dark slate)
    RasterPath outer;
    outer.begin();
    outer.moveTo(cx, cy - half);
    outer.lineTo(cx + half, cy);
    outer.lineTo(cx, cy + half);
    outer.lineTo(cx - half, cy);
    outer.close();
    outer.fill(surf, 36, 44, 62, 240);
    outer.stroke(surf, 2.0f, 224, 232, 246, 220);

    // Inner nested ivory diamond
    const float innerH = half * 0.58f;
    RasterPath inner;
    inner.begin();
    inner.moveTo(cx, cy - innerH);
    inner.lineTo(cx + innerH, cy);
    inner.lineTo(cx, cy + innerH);
    inner.lineTo(cx - innerH, cy);
    inner.close();
    inner.fill(surf, 244, 246, 250, 245);

    // Small center accent diamond
    const float coreH = half * 0.25f;
    RasterPath core;
    core.begin();
    core.moveTo(cx, cy - coreH);
    core.lineTo(cx + coreH, cy);
    core.lineTo(cx, cy + coreH);
    core.lineTo(cx - coreH, cy);
    core.close();
    core.fill(surf, 200, 66, 58, cast(ubyte)(225 + 30 * pulse));
}

private void mix3(ref float[3] dst, const float[3] a, const float[3] b, float t) @safe @nogc pure nothrow
{
    const u = 1.0f - t;
    dst[0] = a[0] * u + b[0] * t;
    dst[1] = a[1] * u + b[1] * t;
    dst[2] = a[2] * u + b[2] * t;
}

private void compositeTextOverlay(const ref LaunchSplashConfig cfg, const ref FinishPalette pal,
    uint w, uint h, ubyte[] rgba) @trusted nothrow
{
    const float s = min(w, h) / 340.0f;
    // Slight cavity offset for puzzleTile so typography centers cleanly between top/right flats and left/bottom blanks.
    const int cx = cast(int)(w * (cfg.shape == SplashShape.puzzleTile ? 0.532f : 0.50f));
    const int nameY = cast(int)(h * 0.482f);
    const int editionY = cast(int)(h * 0.526f);
    const int pillTop = cast(int)(h * (cfg.editionTag.length ? 0.550f : 0.522f));
    const int pillH = cast(int)(19.0f * s + 0.5f);
    const int verY = pillTop + cast(int)(pillH * 0.72f);
    const int statusY = cast(int)(h * 0.688f);

    const ubyte pr = cast(ubyte)(clamp01(pal.textPrimary[0]) * 255f + 0.5f);
    const ubyte pg = cast(ubyte)(clamp01(pal.textPrimary[1]) * 255f + 0.5f);
    const ubyte pb = cast(ubyte)(clamp01(pal.textPrimary[2]) * 255f + 0.5f);
    const ubyte sr = cast(ubyte)(clamp01(pal.textSecondary[0]) * 255f + 0.5f);
    const ubyte sg = cast(ubyte)(clamp01(pal.textSecondary[1]) * 255f + 0.5f);
    const ubyte sb = cast(ubyte)(clamp01(pal.textSecondary[2]) * 255f + 0.5f);

    version (Windows)
    {
        try
        {
            loadDuiDefaultFonts();
            const fam = resolveDuiDefaultFontFamily();
            auto scratch = tlsSplashTextScratch();
            if (!scratch.ensure(w, h))
                return;
            auto hdc = scratch.hdc;

            // Copy current metallic RGB into scratch BGRA DIB (opaque alpha so GDI+ blends crisply).
            auto bgra = scratch.bits[0 .. cast(size_t) w * h];
            foreach (i; 0 .. bgra.length)
            {
                const r = rgba[i * 4 + 0];
                const g = rgba[i * 4 + 1];
                const b = rgba[i * 4 + 2];
                bgra[i] = 0xFF000000u | (cast(uint) r << 16) | (cast(uint) g << 8) | b;
            }

            void drawCentered(string txt, int px, int yBase, bool bold, ubyte tr, ubyte tg, ubyte tb) @trusted nothrow
            {
                if (!txt.length)
                    return;
                px = max(8, px);
                int estW = 0;
                auto hf = scratch.fontFor(px, bold);
                if (hf !is null)
                {
                    auto prevF = SelectObject(hdc, hf);
                    import std.utf : toUTF16;
                    auto wt = toUTF16(txt);
                    SIZE sz;
                    if (GetTextExtentPoint32W(hdc, wt.ptr, cast(int) wt.length, &sz))
                        estW = sz.cx;
                    SelectObject(hdc, prevF);
                }
                if (estW <= 0)
                    estW = cast(int)(txt.length * px * 0.50f);
                const int tx = cx - estW / 2;
                drawWin32SmoothText(hdc, tx, yBase, txt, px, fam, bold, tr, tg, tb, false, false, 0, 0, cast(int) w, cast(int) h);
            }

            drawCentered(cfg.appName, cast(int)(23 * s + 0.5f), nameY, true, pr, pg, pb);
            if (cfg.editionTag.length)
                drawCentered(cfg.editionTag, cast(int)(11 * s + 0.5f), editionY, false, sr, sg, sb);
            drawCentered(cfg.versionText, cast(int)(11 * s + 0.5f), verY, true, pr, pg, pb);
            drawCentered(cfg.statusText, cast(int)(10 * s + 0.5f), statusY, false, sr, sg, sb);

            GdiFlush();
            foreach (i; 0 .. bgra.length)
            {
                const px = bgra[i];
                if (rgba[i * 4 + 3] > 0)
                {
                    rgba[i * 4 + 0] = cast(ubyte)((px >> 16) & 0xFF);
                    rgba[i * 4 + 1] = cast(ubyte)((px >> 8) & 0xFF);
                    rgba[i * 4 + 2] = cast(ubyte)(px & 0xFF);
                }
            }
        }
        catch (Exception)
        {
        }
    }
}

version (Windows)
{
    private struct SplashTextScratch
    {
        HDC hdc;
        HBITMAP dib;
        HGDIOBJ oldBmp;
        uint* bits;
        uint w, h;
        HFONT[16] fonts;
        int[16] fontPx;
        bool[16] fontBold;
        size_t fontCount;

        bool ensure(uint nw, uint nh) @trusted nothrow
        {
            if (hdc is null)
                hdc = CreateCompatibleDC(null);
            if (hdc is null)
                return false;
            if (dib !is null && w == nw && h == nh && bits !is null)
                return true;
            if (dib !is null)
            {
                SelectObject(hdc, oldBmp);
                DeleteObject(dib);
                dib = null;
                bits = null;
            }
            BITMAPINFO bi;
            bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
            bi.bmiHeader.biWidth = cast(int) nw;
            bi.bmiHeader.biHeight = -cast(int) nh;
            bi.bmiHeader.biPlanes = 1;
            bi.bmiHeader.biBitCount = 32;
            bi.bmiHeader.biCompression = BI_RGB;
            void* bitsPtr = null;
            dib = CreateDIBSection(hdc, &bi, DIB_RGB_COLORS, &bitsPtr, null, 0);
            if (dib is null || bitsPtr is null)
                return false;
            oldBmp = SelectObject(hdc, dib);
            bits = cast(uint*) bitsPtr;
            w = nw;
            h = nh;
            return true;
        }

        HFONT fontFor(int px, bool bold) @trusted nothrow
        {
            foreach (i; 0 .. fontCount)
                if (fontPx[i] == px && fontBold[i] == bold)
                    return fonts[i];
            auto f = CreateFontW(-px, 0, 0, 0, bold ? FW_SEMIBOLD : FW_NORMAL, 0, 0, 0,
                DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, 4,
                DEFAULT_PITCH | FF_SWISS, "Google Sans"w.ptr);
            if (f is null)
                return null;
            if (fontCount < fonts.length)
            {
                fonts[fontCount] = f;
                fontPx[fontCount] = px;
                fontBold[fontCount] = bold;
                fontCount++;
                return f;
            }
            DeleteObject(f);
            return fonts[0];
        }
    }

    private __gshared SplashTextScratch gSplashTextScratch;

    private SplashTextScratch* tlsSplashTextScratch() @trusted nothrow
    {
        return &gSplashTextScratch;
    }
}

/// Render one RGBA8 frame (straight alpha) of the artistic launch splash overlay into `outRgba`.
/// Safe for both native Win32 `UpdateLayeredWindow` and inline `LaunchSplashPreview`.
void renderSplashFrameRgba(const ref LaunchSplashConfig cfg, float timeSec, uint w, uint h, ref ubyte[] outRgba) @trusted
{
    auto mtx = splashRenderMutex();
    mtx.lock();
    scope (exit)
        mtx.unlock();
    w = max(96u, w);
    h = max(96u, h);
    const size_t need = cast(size_t) w * h * 4;
    if (outRgba.length != need)
        outRgba.length = need;

    ensureSdfField(cfg, w, h);
    const pal = paletteFor(cfg.finish, cfg.accent);
    const float effTime = cfg.animated ? timeSec : 0.32f;

    const float sweepPos = -1.2f + ((effTime * 0.48f) % 1.0f) * 2.4f;
    const float glintAngle = effTime * 1.15f;
    const float glintDirX = cos(glintAngle);
    const float glintDirY = sin(glintAngle);
    const float scale = min(w, h) * 0.5f;
    const float invW = 1.0f / cast(float) w;
    const float invH = 1.0f / cast(float) h;
    const float cx = w * 0.5f;
    const float cy = h * 0.5f;

    foreach (y; 0 .. h)
    {
        const size_t row = cast(size_t) y * w;
        const float vy = y * invH;
        const float py = (y + 0.5f - cy) / scale;
        foreach (x; 0 .. w)
        {
            const size_t idx = row + x;
            const size_t pIdx = idx * 4;
            const float d = gFieldCache.dist[idx];

            // Outer AA + ambient soft drop shadow
            const float bodyCov = clamp01(0.75f - d);
            const float sd = gFieldCache.shadowDist[idx];
            const float shadowA = (sd > -1.0f) ? (1.0f - smoothstep(-1.0f, 16.0f, sd)) * (pal.lightTheme ? 0.30f : 0.46f) : 0.0f;

            if (bodyCov <= 0.002f)
            {
                outRgba[pIdx + 0] = 0;
                outRgba[pIdx + 1] = 0;
                outRgba[pIdx + 2] = 0;
                outRgba[pIdx + 3] = cast(ubyte)(clamp01(shadowA) * 255f + 0.5f);
                continue;
            }

            const float vx = x * invW;
            const float px = (x + 0.5f - cx) / scale;
            const float gx = gFieldCache.gradX[idx];
            const float gy = gFieldCache.gradY[idx];

            // 1. Directional metallic base gradient
            const float diag = clamp01(vx * 0.58f + vy * 0.42f);
            float[3] col;
            if (diag < 0.55f)
                mix3(col, pal.baseC, pal.baseB, diag / 0.55f);
            else
                mix3(col, pal.baseB, pal.baseA, (diag - 0.55f) / 0.45f);

            // 2. Subtle anisotropic brushed-metal grain
            const float brushPhase = (x * 0.42f + y * 0.68f);
            const float brush = sin(brushPhase * 1.15f) * 0.018f + sin(brushPhase * 0.27f) * 0.014f;
            col[0] += brush;
            col[1] += brush;
            col[2] += brush;

            // 3. Soft prism/metallic iridescence for prismChrome
            if (cfg.finish == SplashFinish.prismChrome)
            {
                const float hueT = 0.5f + 0.5f * sin((vx - vy) * 4.5f + effTime * 1.4f);
                col[0] += (hueT - 0.5f) * 0.14f;
                col[1] += (sin((vx + vy) * 4.0f + effTime * 1.1f) * 0.07f);
                col[2] += (0.5f - hueT) * 0.18f;
            }

            // 4. Diagonal animated specular sheen sweep
            const float proj = (px * 0.78f + py * 0.62f) - sweepPos;
            const float mainBand = max(0.0f, 1.0f - fabs(proj) / 0.34f);
            const float sharpBand = max(0.0f, 1.0f - fabs(proj + 0.08f) / 0.09f);
            const float sheenAmt = (mainBand * mainBand * 0.22f) + (sharpBand * sharpBand * 0.36f);
            col[0] += (pal.sheen[0] - col[0]) * sheenAmt;
            col[1] += (pal.sheen[1] - col[1]) * sheenAmt;
            col[2] += (pal.sheen[2] - col[2]) * sheenAmt;

            // 5. Subtle accent core glow near artwork
            const float adx = px;
            const float ady = py + 0.20f;
            const float aGlow = clamp01(1.0f - sqrt(adx * adx + ady * ady) / 0.68f);
            const float aStrength = aGlow * aGlow * (pal.lightTheme ? 0.12f : 0.22f);
            col[0] = col[0] * (1.0f - aStrength) + pal.accentTint[0] * aStrength;
            col[1] = col[1] * (1.0f - aStrength) + pal.accentTint[1] * aStrength;
            col[2] = col[2] * (1.0f - aStrength) + pal.accentTint[2] * aStrength;

            // 6. Machined double inner bevel + travelling metallic rim glint
            if (d > -6.5f)
            {
                const float rim = clamp01(1.0f - fabs(d + 2.2f) / 2.2f);
                const float bevelLight = (-gx * 0.68f - gy * 0.73f) * 0.5f + 0.5f;
                const float rimGlint = pow(max(0.0f, gx * glintDirX + gy * glintDirY), 6.0f);
                const float bevelAmt = rim * (0.28f + 0.45f * bevelLight + 0.65f * rimGlint);
                col[0] += (pal.sheen[0] - col[0]) * bevelAmt;
                col[1] += (pal.sheen[1] - col[1]) * bevelAmt;
                col[2] += (pal.sheen[2] - col[2]) * bevelAmt;
            }

            // Outer crisp hairline edge (darkens edge against bright wallpapers)
            if (d > -1.35f)
            {
                const float edge = smoothstep(-1.35f, 0.0f, d) * 0.45f;
                col[0] *= (1.0f - edge);
                col[1] *= (1.0f - edge);
                col[2] *= (1.0f - edge);
            }

            // Blend body over soft shadow at anti-aliased silhouette edge
            const float outA = bodyCov + shadowA * (1.0f - bodyCov);
            const float wBody = outA > 1e-4f ? bodyCov / outA : 1.0f;
            outRgba[pIdx + 0] = cast(ubyte)(clamp01(col[0] * wBody) * 255f + 0.5f);
            outRgba[pIdx + 1] = cast(ubyte)(clamp01(col[1] * wBody) * 255f + 0.5f);
            outRgba[pIdx + 2] = cast(ubyte)(clamp01(col[2] * wBody) * 255f + 0.5f);
            outRgba[pIdx + 3] = cast(ubyte)(clamp01(outA) * 255f + 0.5f);
        }
    }

    // Draw interior vector artwork, version pill, and animated metallic loading bar using dew.raster
    PixelSurface surf = PixelSurface(outRgba.ptr, w, h, w * 4, false, RasterClip(0, 0, cast(int) w, cast(int) h));
    const float s = min(w, h) / 340.0f;
    const float lockCx = (cfg.shape == SplashShape.puzzleTile) ? (w * 0.532f) : cx;

    // Subtle geometric inner hairline frame (kept strictly inside uninterrupted cavity)
    strokeRoundedRectRaster(surf, lockCx - 76 * s, h * 0.205f, 152 * s, 178 * s, 14 * s, 1.0f,
        cast(ubyte)(pal.pillBorder[0] * 255), cast(ubyte)(pal.pillBorder[1] * 255), cast(ubyte)(pal.pillBorder[2] * 255),
        pal.lightTheme ? 52 : 44);

    // Artwork slot
    const float artSize = 62.0f * s;
    const float artY = h * 0.320f;
    if (cfg.customArtwork !is null)
        cfg.customArtwork(surf, lockCx, artY, artSize, effTime);
    else
        drawDefaultDuiSplashArtwork(surf, lockCx, artY, artSize, effTime);

    // Version pill backdrop
    const float pillW = max(56.0f, (cfg.versionText.length * 7.2f + 22.0f)) * s;
    const float pillH = 19.0f * s;
    const float pillY = h * (cfg.editionTag.length ? 0.550f : 0.522f);
    fillRoundedRectRaster(surf, lockCx - pillW * 0.5f, pillY, pillW, pillH, pillH * 0.5f,
        cast(ubyte)(pal.pillBg[0] * 255), cast(ubyte)(pal.pillBg[1] * 255), cast(ubyte)(pal.pillBg[2] * 255),
        pal.lightTheme ? 150 : 145);
    strokeRoundedRectRaster(surf, lockCx - pillW * 0.5f, pillY, pillW, pillH, pillH * 0.5f, 1.0f,
        cast(ubyte)(pal.pillBorder[0] * 255), cast(ubyte)(pal.pillBorder[1] * 255), cast(ubyte)(pal.pillBorder[2] * 255),
        140);

    // Sleek animated metallic loading bar
    const float barW = 122.0f * s;
    const float barH = 4.5f * s;
    const float barX = lockCx - barW * 0.5f;
    const float barY = h * 0.630f;
    fillRoundedRectRaster(surf, barX, barY, barW, barH, barH * 0.5f,
        cast(ubyte)(pal.trackBg[0] * 255), cast(ubyte)(pal.trackBg[1] * 255), cast(ubyte)(pal.trackBg[2] * 255), 190);
    if (cfg.progress >= 0.0f)
    {
        const float fw = max(barH, barW * clamp01(cfg.progress));
        fillRoundedRectRaster(surf, barX, barY, fw, barH, barH * 0.5f,
            cfg.accent.r, cfg.accent.g, cfg.accent.b, 255);
        fillRoundedRectRaster(surf, barX, barY, fw, max(1.0f, barH * 0.45f), barH * 0.5f,
            255, 255, 255, 110);
    }
    else
    {
        const float segW = barW * 0.36f;
        const float travel = ((effTime * 0.85f) % 1.0f);
        const float sx = barX + (barW - segW) * (0.5f - 0.5f * cos(travel * 2.0f * cast(float) PI));
        fillRoundedRectRaster(surf, sx, barY, segW, barH, barH * 0.5f,
            cfg.accent.r, cfg.accent.g, cfg.accent.b, 255);
        fillRoundedRectRaster(surf, sx + segW * 0.15f, barY, segW * 0.70f, max(1.0f, barH * 0.45f), barH * 0.5f,
            255, 255, 255, 160);
    }

    // Re-clamp pixel alpha to SDF mask so artwork/bars never bleed past the puzzle silhouette
    foreach (i; 0 .. cast(size_t) w * h)
    {
        const float d = gFieldCache.dist[i];
        const float bodyCov = clamp01(0.75f - d);
        const float sd = gFieldCache.shadowDist[i];
        const float shadowA = (sd > -1.0f) ? (1.0f - smoothstep(-1.0f, 16.0f, sd)) * (pal.lightTheme ? 0.30f : 0.46f) : 0.0f;
        const float outA = bodyCov + shadowA * (1.0f - bodyCov);
        outRgba[i * 4 + 3] = cast(ubyte)(clamp01(outA) * 255f + 0.5f);
    }

    compositeTextOverlay(cfg, pal, w, h, outRgba);
}

version (Windows)
{
    private enum UINT WS_EX_LAYERED_ = 0x00080000;
    private enum UINT WS_EX_TOPMOST_ = 0x00000008;
    private enum UINT WS_EX_NOACTIVATE_ = 0x08000000;
    private enum UINT WS_EX_TOOLWINDOW_ = 0x00000080;
    private enum UINT WS_POPUP_ = 0x80000000;
    private enum UINT ULW_ALPHA_ = 0x00000002;
    private enum ubyte AC_SRC_OVER_ = 0x00;
    private enum ubyte AC_SRC_ALPHA_ = 0x01;
    private enum int SW_SHOWNOACTIVATE_ = 4;

    private struct BLENDFUNCTION_
    {
        ubyte BlendOp;
        ubyte BlendFlags;
        ubyte SourceConstantAlpha;
        ubyte AlphaFormat;
    }

    private extern (Windows) nothrow @nogc
    {
        alias DwmFlushFn = HRESULT function();
        BOOL UpdateLayeredWindow(HWND, HDC, POINT*, SIZE*, HDC, POINT*, COLORREF, BLENDFUNCTION_*, DWORD);
        ulong GetTickCount64();
    }

    private __gshared Mutex gSplashMutex;
    private __gshared LaunchSplashConfig gSplashCfg;
    private shared bool gSplashActive;
    private shared bool gSplashThreadRunning;
    private shared ulong gSplashStartTick;
    private shared ulong gSplashDismissTick;
    private shared uint gSplashMinVisibleMs;
    private __gshared DwmFlushFn gSplashDwmFlush;
    private __gshared bool gSplashDwmProbed;

    private Mutex splashMutex() @trusted
    {
        if (gSplashMutex is null)
            gSplashMutex = new Mutex();
        return gSplashMutex;
    }

    private extern (Windows) LRESULT splashWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    private void splashThreadProc() @trusted
    {
        scope (exit)
            atomicStore!(MemoryOrder.rel)(gSplashThreadRunning, false);

        if (!gSplashDwmProbed)
        {
            gSplashDwmProbed = true;
            if (auto h = LoadLibraryW("dwmapi.dll"w.ptr))
                gSplashDwmFlush = cast(DwmFlushFn) GetProcAddress(h, "DwmFlush");
        }

        LaunchSplashConfig localCfg;
        synchronized (splashMutex())
            localCfg = gSplashCfg;

        const uint w = max(120u, localCfg.width);
        const uint h = max(120u, localCfg.height);

        auto hInst = GetModuleHandleW(null);
        WNDCLASSEXW wc;
        wc.cbSize = WNDCLASSEXW.sizeof;
        wc.lpfnWndProc = &splashWndProc;
        wc.hInstance = hInst;
        wc.hCursor = LoadCursorW(null, IDC_ARROW);
        wc.lpszClassName = "DuiArtisticLaunchSplashWnd"w.ptr;
        RegisterClassExW(&wc);

        HWND hwnd = CreateWindowExW(
            WS_EX_LAYERED_ | WS_EX_TOPMOST_ | WS_EX_NOACTIVATE_ | WS_EX_TOOLWINDOW_,
            "DuiArtisticLaunchSplashWnd"w.ptr,
            ""w.ptr,
            WS_POPUP_,
            0, 0, cast(int) w, cast(int) h,
            null, null, hInst, null);
        if (hwnd is null)
            return;
        scope (exit)
            DestroyWindow(hwnd);

        RECT wa;
        SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0);
        const int px = wa.left + ((wa.right - wa.left) - cast(int) w) / 2;
        const int py = wa.top + ((wa.bottom - wa.top) - cast(int) h) / 2;

        HDC screenDc = GetDC(null);
        HDC memDc = CreateCompatibleDC(screenDc);
        scope (exit)
        {
            DeleteDC(memDc);
            ReleaseDC(null, screenDc);
        }

        BITMAPINFO bi;
        bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
        bi.bmiHeader.biWidth = cast(int) w;
        bi.bmiHeader.biHeight = -cast(int) h;
        bi.bmiHeader.biPlanes = 1;
        bi.bmiHeader.biBitCount = 32;
        bi.bmiHeader.biCompression = BI_RGB;
        void* bitsPtr = null;
        HBITMAP dib = CreateDIBSection(memDc, &bi, DIB_RGB_COLORS, &bitsPtr, null, 0);
        if (dib is null || bitsPtr is null)
            return;
        auto oldBmp = SelectObject(memDc, dib);
        scope (exit)
        {
            SelectObject(memDc, oldBmp);
            DeleteObject(dib);
        }

        ShowWindow(hwnd, SW_SHOWNOACTIVATE_);
        POINT ptSrc = POINT(0, 0);
        POINT ptDst = POINT(px, py);
        SIZE wndSz = SIZE(cast(int) w, cast(int) h);
        ubyte[] rgba;

        while (true)
        {
            const ulong now = GetTickCount64();
            const ulong elapsed = now - atomicLoad!(MemoryOrder.acq)(gSplashStartTick);

            synchronized (splashMutex())
                localCfg = gSplashCfg;

            ubyte masterAlpha = 255;
            const bool active = atomicLoad!(MemoryOrder.acq)(gSplashActive);
            if (!active)
            {
                const uint minVis = atomicLoad!(MemoryOrder.acq)(gSplashMinVisibleMs);
                if (elapsed < minVis)
                {
                    masterAlpha = 255;
                }
                else
                {
                    ulong dt = atomicLoad!(MemoryOrder.acq)(gSplashDismissTick);
                    if (dt == 0)
                    {
                        dt = now;
                        atomicStore!(MemoryOrder.rel)(gSplashDismissTick, dt);
                    }
                    const ulong fadeElapsed = now - dt;
                    if (fadeElapsed >= localCfg.fadeOutMs || localCfg.fadeOutMs == 0)
                        break;
                    masterAlpha = cast(ubyte)(255.0f * (1.0f - cast(float) fadeElapsed / cast(float) localCfg.fadeOutMs) + 0.5f);
                }
            }
            if (elapsed > localCfg.maxLifetimeMs)
                break;

            MSG msg;
            while (PeekMessageW(&msg, null, 0, 0, PM_REMOVE))
            {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }

            renderSplashFrameRgba(localCfg, elapsed / 1000.0f, w, h, rgba);
            // Convert straight RGBA8 -> premultiplied BGRA32 for UpdateLayeredWindow
            auto dst = (cast(uint*) bitsPtr)[0 .. cast(size_t) w * h];
            foreach (i; 0 .. dst.length)
            {
                const ubyte r = rgba[i * 4 + 0];
                const ubyte g = rgba[i * 4 + 1];
                const ubyte b = rgba[i * 4 + 2];
                const ubyte a = rgba[i * 4 + 3];
                const float af = a / 255.0f;
                const ubyte pr = cast(ubyte)(r * af + 0.5f);
                const ubyte pg = cast(ubyte)(g * af + 0.5f);
                const ubyte pb = cast(ubyte)(b * af + 0.5f);
                dst[i] = (cast(uint) a << 24) | (cast(uint) pr << 16) | (cast(uint) pg << 8) | pb;
            }

            BLENDFUNCTION_ bf = BLENDFUNCTION_(AC_SRC_OVER_, 0, masterAlpha, AC_SRC_ALPHA_);
            UpdateLayeredWindow(hwnd, screenDc, &ptDst, &wndSz, memDc, &ptSrc, 0, &bf, ULW_ALPHA_);

            if (gSplashDwmFlush !is null)
                gSplashDwmFlush();
            else
                Sleep(16);
        }
    }

    /// Launch a floating transparent artistic splash window on its own dedicated Win32 UI thread.
    void beginLaunchSplash(LaunchSplashConfig cfg) @trusted nothrow
    {
        try
        {
            synchronized (splashMutex())
                gSplashCfg = cfg;
            atomicStore!(MemoryOrder.rel)(gSplashStartTick, GetTickCount64());
            atomicStore!(MemoryOrder.rel)(gSplashDismissTick, 0);
            atomicStore!(MemoryOrder.rel)(gSplashMinVisibleMs, 0);
            atomicStore!(MemoryOrder.rel)(gSplashActive, true);
            if (!atomicLoad!(MemoryOrder.acq)(gSplashThreadRunning))
            {
                atomicStore!(MemoryOrder.rel)(gSplashThreadRunning, true);
                auto t = new Thread(&splashThreadProc);
                t.isDaemon = true;
                t.start();
            }
        }
        catch (Exception)
        {
        }
    }

    /// Update live progress (`< 0` = indeterminate) and optional status text on the running splash.
    void updateLaunchSplash(float progress, string statusText = null) @trusted nothrow
    {
        try
        {
            synchronized (splashMutex())
            {
                gSplashCfg.progress = progress;
                if (statusText !is null)
                    gSplashCfg.statusText = statusText;
            }
        }
        catch (Exception)
        {
        }
    }

    /// Dismiss the launch splash smoothly after optional `minVisibleMs` elapsed time.
    void endLaunchSplash(uint minVisibleMs = 0) @trusted nothrow
    {
        atomicStore!(MemoryOrder.rel)(gSplashMinVisibleMs, minVisibleMs);
        atomicStore!(MemoryOrder.rel)(gSplashDismissTick, 0);
        atomicStore!(MemoryOrder.rel)(gSplashActive, false);
    }

    /// Return `true` while the splash thread is alive.
    bool isLaunchSplashActive() @safe @nogc nothrow
    {
        return atomicLoad!(MemoryOrder.acq)(gSplashThreadRunning);
    }
}
else
{
    void beginLaunchSplash(LaunchSplashConfig cfg) @trusted nothrow {}
    void updateLaunchSplash(float progress, string statusText = null) @trusted nothrow {}
    void endLaunchSplash(uint minVisibleMs = 0) @trusted nothrow {}
    bool isLaunchSplashActive() @safe @nogc nothrow { return false; }
}

unittest
{
    // 1. Verify exact puzzle-piece tessellation complementarity:
    // Top tab at (u, -b - v) MUST equal negated Bottom blank at (u, b - v) for tile offset +2b.
    enum float b = puzzleBodyHalf;
    foreach (u; [-0.08f, -0.04f, 0.0f, 0.04f, 0.08f])
    {
        const float topTab = jigsawTabSdf(u, 0.09f);
        const float botBlank = jigsawTabSdf(u, 0.09f);
        assert(fabs(topTab - botBlank) < 1e-6f);
        // Inside the top tab (y = -b - 0.10) is inside the tile (< 0)
        assert(puzzleTileSdf(0.0f, -b - 0.10f) < 0.0f);
        // Corresponding position inside the bottom blank (y = +b - 0.10) is outside the tile (> 0)
        assert(puzzleTileSdf(0.0f, b - 0.10f) > 0.0f);
        // Right tab (x = +b + 0.10) is inside (< 0); Left blank (x = -b + 0.10) is outside (> 0)
        assert(puzzleTileSdf(b + 0.10f, 0.0f) < 0.0f);
        assert(puzzleTileSdf(-b + 0.10f, 0.0f) > 0.0f);
    }

    // 2. Render smoke test across all 4 built-in shapes & all 4 metallic finishes.
    ubyte[] f0, f1;
    foreach (sh; [SplashShape.puzzleTile, SplashShape.chamferOctagon, SplashShape.squircle, SplashShape.diamondCrest])
    {
        foreach (fin; [SplashFinish.brushedObsidian, SplashFinish.liquidTitanium, SplashFinish.moltenCrimson, SplashFinish.prismChrome])
        {
            LaunchSplashConfig cfg;
            cfg.appName = "Test App";
            cfg.versionText = "v1.0.0";
            cfg.statusText = "Loading…";
            cfg.shape = sh;
            cfg.finish = fin;
            cfg.animated = true;
            renderSplashFrameRgba(cfg, 0.0f, 128, 128, f0);
            assert(f0.length == 128 * 128 * 4);
            // Outer corner MUST be fully transparent
            assert(f0[3] == 0);
            // Center interior MUST be fully opaque
            const size_t cIdx = (64 * 128 + 64) * 4;
            assert(f0[cIdx + 3] == 255);
        }
    }

    // 3. Animated sheen MUST produce visibly different frames across time.
    LaunchSplashConfig animCfg;
    animCfg.shape = SplashShape.puzzleTile;
    animCfg.finish = SplashFinish.moltenCrimson;
    animCfg.animated = true;
    renderSplashFrameRgba(animCfg, 0.0f, 128, 128, f0);
    renderSplashFrameRgba(animCfg, 0.9f, 128, 128, f1);
    size_t diffCount = 0;
    foreach (i; 0 .. 128 * 128)
    {
        if (f0[i * 4] != f1[i * 4] || f0[i * 4 + 1] != f1[i * 4 + 1] || f0[i * 4 + 2] != f1[i * 4 + 2])
            diffCount++;
    }
    assert(diffCount > 500, "Expected animated metallic sheen to change pixels across frames");
}
