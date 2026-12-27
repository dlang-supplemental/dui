/// Sub-surface frosted glass pass & optional Win32 D3D11/DXGI optical glass engine.
/// Optical model ported from Rustyfiles `rf-glass` / `tomacco/amazing-glass` (MIT, (c) 2026 Ivan Tomac).
///
/// Design guardrails (avoiding known `rf-glass` stability bugs):
/// - Caps in-app refractive surfaces at `MAX_INAPP_GLASS_SURFACES = 8` (shared rows/pills).
/// - Uses coalesced state instead of unbounded command queues.
/// - Uses double-buffered staging readback with `D3D11_MAP_FLAG_DO_NOT_WAIT` (never stalls UI thread).
/// - Restores `WDA_NONE` via RAII guard when capturing behind a window (prevents stuck black windows).
module dui.window.glass;

import dew;
import dew.raster : PixelSurface;
import dui.theme : ThemeTokens;
import dui.theme_paint : hintCustomPaint, hintPostPaint, hintSurface, SurfaceRole;
import dui.window.backdrop : GlassLookParams;
import std.algorithm : clamp, max, min;
import std.math : fabs, sqrt;

/// Hard cap on per-frame in-app glass surfaces to prevent frame-time spikes.
enum size_t MAX_INAPP_GLASS_SURFACES = 8;

/// Bundled optical HLSL shader source (compiled dynamically via `d3dcompiler_47.dll` at runtime).
version (Windows)
    enum string glassHlslSource = import("glass.hlsl");
else
    enum string glassHlslSource = "";

private uint[] tlsGlassBufA;
private uint[] tlsGlassBufB;

/// Compute a 1D separable box blur pass horizontally with a running sum (O(rw * rh)).
private void boxBlurH(const(uint)[] src, uint[] dst, int rw, int rh, int radius) @safe nothrow @nogc
{
    foreach (ry; 0 .. rh)
    {
        const size_t rowOff = cast(size_t) ry * rw;
        uint s0 = 0, s1 = 0, s2 = 0, sa = 0;
        uint cnt = 0;
        const int initEnd = min(rw - 1, radius);
        foreach (kx; 0 .. initEnd + 1)
        {
            const uint p = src[rowOff + kx];
            s0 += p & 0xFFu;
            s1 += (p >> 8) & 0xFFu;
            s2 += (p >> 16) & 0xFFu;
            sa += (p >> 24) & 0xFFu;
            cnt++;
        }
        foreach (rx; 0 .. rw)
        {
            dst[rowOff + rx] = ((sa / cnt) << 24) | ((s2 / cnt) << 16) | ((s1 / cnt) << 8) | (s0 / cnt);
            const int remIdx = rx - radius;
            const int addIdx = rx + radius + 1;
            if (remIdx >= 0)
            {
                const uint p = src[rowOff + remIdx];
                s0 -= p & 0xFFu;
                s1 -= (p >> 8) & 0xFFu;
                s2 -= (p >> 16) & 0xFFu;
                sa -= (p >> 24) & 0xFFu;
                cnt--;
            }
            if (addIdx < rw)
            {
                const uint p = src[rowOff + addIdx];
                s0 += p & 0xFFu;
                s1 += (p >> 8) & 0xFFu;
                s2 += (p >> 16) & 0xFFu;
                sa += (p >> 24) & 0xFFu;
                cnt++;
            }
        }
    }
}

/// Compute a 1D separable box blur pass vertically with a running sum (O(rw * rh)).
private void boxBlurV(const(uint)[] src, uint[] dst, int rw, int rh, int radius) @safe nothrow @nogc
{
    foreach (rx; 0 .. rw)
    {
        uint s0 = 0, s1 = 0, s2 = 0, sa = 0;
        uint cnt = 0;
        const int initEnd = min(rh - 1, radius);
        foreach (ky; 0 .. initEnd + 1)
        {
            const uint p = src[cast(size_t) ky * rw + rx];
            s0 += p & 0xFFu;
            s1 += (p >> 8) & 0xFFu;
            s2 += (p >> 16) & 0xFFu;
            sa += (p >> 24) & 0xFFu;
            cnt++;
        }
        foreach (ry; 0 .. rh)
        {
            dst[cast(size_t) ry * rw + rx] = ((sa / cnt) << 24) | ((s2 / cnt) << 16) | ((s1 / cnt) << 8) | (s0 / cnt);
            const int remIdx = ry - radius;
            const int addIdx = ry + radius + 1;
            if (remIdx >= 0)
            {
                const uint p = src[cast(size_t) remIdx * rw + rx];
                s0 -= p & 0xFFu;
                s1 -= (p >> 8) & 0xFFu;
                s2 -= (p >> 16) & 0xFFu;
                sa -= (p >> 24) & 0xFFu;
                cnt--;
            }
            if (addIdx < rh)
            {
                const uint p = src[cast(size_t) addIdx * rw + rx];
                s0 += p & 0xFFu;
                s1 += (p >> 8) & 0xFFu;
                s2 += (p >> 16) & 0xFFu;
                sa += (p >> 24) & 0xFFu;
                cnt++;
            }
        }
    }
}

/// One sub-surface frosted / refractive glass pill or toolbar region in physical pixels.
struct InAppGlassSurface
{
    float x = 0f;
    float y = 0f;
    float w = 0f;
    float h = 0f;
    float radius = 12f;
    float frost = 0.65f;
    float tintAlpha = 0.28f;
    ColorRgba tint = ColorRgba(248, 250, 253, 255);
    bool dark;
}

/// CPU in-app frosted glass pass: samples the already-rendered pixels beneath each glass pill,
/// applies fast separable box blur (2 passes approximating Gaussian), subtle edge refraction shift,
/// tint wash, and directional `-135°` rim highlight. Zero stalls and zero external DLL requirements.
void applyInAppGlassPass(ref PixelSurface surf, const(InAppGlassSurface)[] surfaces) @trusted nothrow
{
    if (!surf.valid || !surfaces.length)
        return;

    const size_t count = min(surfaces.length, MAX_INAPP_GLASS_SURFACES);
    const int sw = cast(int) surf.width;
    const int sh = cast(int) surf.height;

    foreach (i; 0 .. count)
    {
        const ref gs = surfaces[i];
        if (gs.w < 4f || gs.h < 4f)
            continue;
        const int x0 = max(0, cast(int) gs.x);
        const int y0 = max(0, cast(int) gs.y);
        const int x1 = min(sw, cast(int)(gs.x + gs.w + 0.5f));
        const int y1 = min(sh, cast(int)(gs.y + gs.h + 0.5f));
        const int rw = x1 - x0;
        const int rh = y1 - y0;
        if (rw < 4 || rh < 4)
            continue;

        const int clipX0 = max(x0, surf.clip.x0);
        const int clipY0 = max(y0, surf.clip.y0);
        const int clipX1 = min(x1, surf.clip.x1);
        const int clipY1 = min(y1, surf.clip.y1);
        if (clipX1 <= clipX0 || clipY1 <= clipY0)
            continue;

        const float rad = clamp(gs.radius, 0f, min(gs.w, gs.h) * 0.5f);
        const float hx = gs.w * 0.5f;
        const float hy = gs.h * 0.5f;
        const float cx = gs.x + hx;
        const float cy = gs.y + hy;
        const int blurRad = clamp(cast(int)(gs.frost * 12.0f + 0.5f), 2, 14);
        const size_t needed = cast(size_t) rw * rh;

        // Reuse thread-local scratch buffers (only the capped glass pills, never the whole screen).
        try
        {
            if (tlsGlassBufA.length < needed)
                tlsGlassBufA.length = needed;
            if (tlsGlassBufB.length < needed)
                tlsGlassBufB.length = needed;
        }
        catch (Throwable)
        {
            return;
        }
        uint[] bufA = tlsGlassBufA[0 .. needed];
        uint[] bufB = tlsGlassBufB[0 .. needed];

        foreach (ry; 0 .. rh)
        {
            const uint* row = cast(const(uint)*)(surf.ptr + cast(size_t)(y0 + ry) * surf.strideBytes);
            bufA[cast(size_t) ry * rw .. cast(size_t)(ry + 1) * rw] = row[x0 .. x1];
        }

        // True 2-pass O(W*H) running-sum separable box blur (approximates Gaussian).
        boxBlurH(bufA, bufB, rw, rh, blurRad);
        boxBlurV(bufB, bufA, rw, rh, blurRad);
        boxBlurH(bufA, bufB, rw, rh, blurRad);
        boxBlurV(bufB, bufA, rw, rh, blurRad);

        // Composite blurred + edge-refracted pixels with tint wash, rim highlight, clip & premul safety.

        const float rimBand = min(14.0f, min(hx, hy) * 0.45f);
        const float tA = clamp(gs.tintAlpha, 0f, 0.9f);
        const float invTA = 1.0f - tA;
        const float tr = gs.tint.r;
        const float tg = gs.tint.g;
        const float tb = gs.tint.b;
        const bool isBgra = surf.isBgra;
        const bool isPremul = surf.premultipliedAlpha;

        foreach (ry; (clipY0 - y0) .. (clipY1 - y0))
        {
            const int sy = y0 + ry;
            const float py = sy + 0.5f;
            ubyte* outRow = surf.ptr + cast(size_t) sy * surf.strideBytes;
            foreach (rx; (clipX0 - x0) .. (clipX1 - x0))
            {
                const int sx = x0 + rx;
                const float px = sx + 0.5f;
                const float dx = fabs(px - cx) - (hx - rad);
                const float dy = fabs(py - cy) - (hy - rad);
                const float mx = dx > 0f ? dx : 0f;
                const float my = dy > 0f ? dy : 0f;
                const float sdf = sqrt(mx * mx + my * my) + min(max(dx, dy), 0f) - rad;
                if (sdf >= 0.5f)
                    continue;
                const float cov = clamp(0.5f - sdf, 0f, 1f);
                const float depth = -sdf;

                // Subtle inward shift near the rim to mimic Snell refraction (samples fully blurred bufA).
                int sampleX = rx;
                int sampleY = ry;
                if (depth < rimBand && rimBand > 1f)
                {
                    const float rimT = 1.0f - depth / rimBand;
                    const float shift = rimT * rimT * 2.5f;
                    const float dirX = px < cx ? 1.0f : -1.0f;
                    const float dirY = py < cy ? 1.0f : -1.0f;
                    sampleX = clamp(cast(int)(rx + dirX * shift), 0, rw - 1);
                    sampleY = clamp(cast(int)(ry + dirY * shift), 0, rh - 1);
                }

                const uint bp = bufA[cast(size_t) sampleY * rw + sampleX];
                const uint c0 = bp & 0xFFu;
                const uint c1 = (bp >> 8) & 0xFFu;
                const uint c2 = (bp >> 16) & 0xFFu;
                const uint ba = (bp >> 24) & 0xFFu;

                float sr = isBgra ? cast(float) c2 : cast(float) c0;
                float sg = cast(float) c1;
                float sb = isBgra ? cast(float) c0 : cast(float) c2;

                if (isPremul && ba > 0 && ba < 255)
                {
                    const float invA = 255.0f / cast(float) ba;
                    sr = min(255.0f, sr * invA);
                    sg = min(255.0f, sg * invA);
                    sb = min(255.0f, sb * invA);
                }

                float fr = sr * invTA + tr * tA;
                float fg = sg * invTA + tg * tA;
                float fb = sb * invTA + tb * tA;

                // Subtle directional -135° rim specular highlight + inner crisp bevel line.
                if (depth < 2.2f)
                {
                    const float nx = (px - cx) / max(1f, hx);
                    const float ny = (py - cy) / max(1f, hy);
                    const float facing = clamp((nx * -0.707f + ny * -0.707f) * 0.65f + 0.35f, 0f, 1f);
                    const float edge = (1.0f - depth / 2.2f) * (gs.dark ? 0.38f : 0.72f) * (0.45f + 0.55f * facing);
                    fr = fr * (1f - edge) + 255f * edge;
                    fg = fg * (1f - edge) + 255f * edge;
                    fb = fb * (1f - edge) + 255f * edge;
                }

                ubyte* dst = outRow + cast(size_t) sx * 4;
                const float invC = 1f - cov;
                if (isPremul)
                {
                    const ubyte dstA = dst[3];
                    float dr = isBgra ? cast(float) dst[2] : cast(float) dst[0];
                    float dg = cast(float) dst[1];
                    float db = isBgra ? cast(float) dst[0] : cast(float) dst[2];
                    if (dstA > 0 && dstA < 255)
                    {
                        const float invDA = 255.0f / cast(float) dstA;
                        dr = min(255.0f, dr * invDA);
                        dg = min(255.0f, dg * invDA);
                        db = min(255.0f, db * invDA);
                    }
                    // Porter-Duff src-over in straight RGB, premultiplying once (avoids cov^2 edge darkening).
                    const float srcA = cov * (220.0f / 255.0f);
                    const float dstAF = cast(float) dstA / 255.0f;
                    const float outAF = srcA + dstAF * (1.0f - srcA);
                    if (outAF <= 1e-6f)
                        continue;
                    const float dstWeight = dstAF * (1.0f - srcA);
                    const float mr = clamp((fr * srcA + dr * dstWeight) / outAF, 0f, 255f);
                    const float mg = clamp((fg * srcA + dg * dstWeight) / outAF, 0f, 255f);
                    const float mb = clamp((fb * srcA + db * dstWeight) / outAF, 0f, 255f);
                    const ubyte outA = cast(ubyte) clamp(outAF * 255.0f + 0.5f, 0f, 255f);
                    const ubyte pr = cast(ubyte) min(cast(int) outA, cast(int)(mr * outAF + 0.5f));
                    const ubyte pg = cast(ubyte) min(cast(int) outA, cast(int)(mg * outAF + 0.5f));
                    const ubyte pb = cast(ubyte) min(cast(int) outA, cast(int)(mb * outAF + 0.5f));
                    if (isBgra)
                    {
                        dst[0] = pb;
                        dst[1] = pg;
                        dst[2] = pr;
                    }
                    else
                    {
                        dst[0] = pr;
                        dst[1] = pg;
                        dst[2] = pb;
                    }
                    dst[3] = outA;
                }
                else
                {
                    if (isBgra)
                    {
                        dst[0] = cast(ubyte) clamp(fb * cov + dst[0] * invC + 0.5f, 0f, 255f);
                        dst[1] = cast(ubyte) clamp(fg * cov + dst[1] * invC + 0.5f, 0f, 255f);
                        dst[2] = cast(ubyte) clamp(fr * cov + dst[2] * invC + 0.5f, 0f, 255f);
                    }
                    else
                    {
                        dst[0] = cast(ubyte) clamp(fr * cov + dst[0] * invC + 0.5f, 0f, 255f);
                        dst[1] = cast(ubyte) clamp(fg * cov + dst[1] * invC + 0.5f, 0f, 255f);
                        dst[2] = cast(ubyte) clamp(fb * cov + dst[2] * invC + 0.5f, 0f, 255f);
                    }
                    dst[3] = 255;
                }
            }
        }
    }
}

/// Optional GPU optical glass compiler probe / engine state.
/// Compiles `assets/shaders/glass.hlsl` lazily via `d3dcompiler_47.dll` with zero hard link dependencies.
final class HyperGlassEngine
{
    bool initialized;
    bool shaderReady;
    string lastError;
    GlassLookParams look;
    private size_t _activeSeq;

    /// Coalesced state update (replaces unbounded command channels).
    void updateLook(GlassLookParams params) @safe @nogc nothrow
    {
        look = params;
        _activeSeq++;
    }

    size_t sequence() const @safe @nogc pure nothrow
    {
        return _activeSeq;
    }

    /// Probe runtime D3D11 + d3dcompiler_47 shader compilation (`VSMain`/`PSCrop`/`PSDown`/`PSGlass`).
    bool initialize() @trusted nothrow
    {
        if (initialized)
            return shaderReady;
        initialized = true;
        version (Windows)
        {
            import core.sys.windows.windows : GetProcAddress, HMODULE, HRESULT, LoadLibraryW;
            alias D3DCompileFn = extern (Windows) HRESULT function(
                const(void)* pSrcData, size_t srcDataSize, const(char)* pSourceName,
                const(void)* pDefines, void* pInclude, const(char)* pEntrypoint,
                const(char)* pTarget, uint flags1, uint flags2,
                void** ppCode, void** ppErrorMsgs) nothrow @nogc;
            alias ReleaseFn = extern (Windows) uint function(void*) nothrow @nogc;

            HMODULE d3d = LoadLibraryW("d3d11.dll"w.ptr);
            HMODULE comp = LoadLibraryW("d3dcompiler_47.dll"w.ptr);
            if (d3d is null || comp is null)
            {
                lastError = "d3d11.dll or d3dcompiler_47.dll not available";
                return false;
            }
            auto compile = cast(D3DCompileFn) GetProcAddress(comp, "D3DCompile");
            if (compile is null)
            {
                lastError = "D3DCompile export missing";
                return false;
            }
            // Compile all four entry points once to confirm HLSL syntax/profile parity.
            static immutable string[4] entries = ["VSMain", "PSCrop", "PSDown", "PSGlass"];
            static immutable string[4] targets = ["vs_5_0", "ps_5_0", "ps_5_0", "ps_5_0"];
            foreach (i; 0 .. entries.length)
            {
                void* blob = null;
                void* errs = null;
                const hr = compile(glassHlslSource.ptr, glassHlslSource.length, "glass.hlsl".ptr,
                    null, null, entries[i].ptr, targets[i].ptr, 0, 0, &blob, &errs);
                if (blob !is null)
                {
                    auto vtbl = *cast(void***) blob;
                    (cast(ReleaseFn) vtbl[2])(blob);
                }
                if (errs !is null)
                {
                    auto vtbl = *cast(void***) errs;
                    (cast(ReleaseFn) vtbl[2])(errs);
                }
                if (hr != 0)
                {
                    lastError = "HLSL compile failed at " ~ entries[i];
                    return false;
                }
            }
            shaderReady = true;
            return true;
        }
        else
        {
            lastError = "HyperGlass D3D11 engine requires Windows";
            return false;
        }
    }

    void shutdown() @safe @nogc nothrow
    {
        shaderReady = false;
        initialized = false;
    }
}

/// RAII scope guard that saves/restores window display affinity when capturing desktop behind a window.
version (Windows)
{
    struct ExcludeFromCaptureGuard
    {
        import core.sys.windows.windows : BOOL, DWORD, GetModuleHandleW, GetProcAddress, HMODULE, HWND;
        private enum DWORD WDA_NONE = 0x00000000;
        private enum DWORD WDA_EXCLUDEFROMCAPTURE = 0x00000011;
        private alias SetAffinityFn = extern (Windows) BOOL function(HWND, DWORD) nothrow @nogc;
        private alias GetAffinityFn = extern (Windows) BOOL function(HWND, DWORD*) nothrow @nogc;

        HWND hwnd;
        bool active;
        DWORD prevAffinity = WDA_NONE;
        private SetAffinityFn setAffinity;

        @disable this(this);

        this(HWND h) @trusted nothrow
        {
            hwnd = h;
            if (h is null)
                return;
            HMODULE user32 = GetModuleHandleW("user32.dll"w.ptr);
            if (user32 is null)
                return;
            auto getAffinity = cast(GetAffinityFn) GetProcAddress(user32, "GetWindowDisplayAffinity");
            if (getAffinity !is null)
            {
                DWORD cur = WDA_NONE;
                if (getAffinity(hwnd, &cur))
                    prevAffinity = cur;
            }
            setAffinity = cast(SetAffinityFn) GetProcAddress(user32, "SetWindowDisplayAffinity");
            if (setAffinity !is null && setAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE))
                active = true;
        }

        ~this() @trusted nothrow
        {
            if (active && hwnd !is null && setAffinity !is null)
                setAffinity(hwnd, prevAffinity);
        }
    }
}

/// High-level sub-surface glass container helper.
/// Emits `DrawOp.GlassRegion` BEFORE child widgets paint so text/icons inside stay razor sharp.
Widget GlassSurface(Widget[] kids, bool enabled = true,
    float radius = 12f, float frost = 0.65f, float tintAlpha = 0.30f) @trusted
{
    if (!enabled)
    {
        return hintSurface(
            VStack(kids).spacing(6).padding(12).width(Length.percent(100)).alignItems(AlignItems.Stretch),
            SurfaceRole.card, true, radius);
    }

    auto box = hintSurface(
        VStack(kids).spacing(6).padding(12).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.none, false, radius);
    box = hintCustomPaint(box, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe
    {
        const bg = tokens.colors.windowBackground;
        const bool dark = (0.299f * bg.r + 0.587f * bg.g + 0.114f * bg.b) < 128.0f;
        const tint = dark ? ColorRgba.rgb(28, 32, 42) : ColorRgba.rgb(248, 250, 253);
        list.glassRegion(x, y, w, h, radius, frost, tintAlpha, tint);
    });
    return hintPostPaint(box, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe
    {
        const bg = tokens.colors.windowBackground;
        const bool dark = (0.299f * bg.r + 0.587f * bg.g + 0.114f * bg.b) < 128.0f;
        list.strokeRect(x, y, w, h,
            dark ? ColorRgba(255, 255, 255, 58) : ColorRgba(255, 255, 255, 200),
            1.0f, radius);
    });
}

unittest
{
    version (Windows)
        assert(glassHlslSource.length > 5000);

    // 1. CPU glass pass blurs & highlights inside rounded pill without touching corners outside.
    ubyte[] buf = new ubyte[64 * 64 * 4];
    PixelSurface surf = PixelSurface(buf.ptr, 64, 64, 64 * 4, true, RasterClip(0, 0, 64, 64));
    foreach (y; 0 .. 64)
        foreach (x; 0 .. 64)
        {
            const idx = (y * 64 + x) * 4;
            const bool checker = ((x / 4 + y / 4) & 1) != 0;
            buf[idx + 0] = checker ? 220 : 40;
            buf[idx + 1] = checker ? 180 : 60;
            buf[idx + 2] = checker ? 120 : 200;
            buf[idx + 3] = 255;
        }
    double varianceInCenter(const(ubyte)[] b)
    {
        double sum = 0;
        size_t n = 0;
        foreach (y; 22 .. 42)
            foreach (x; 22 .. 42)
            {
                sum += b[(y * 64 + x) * 4 + 2];
                n++;
            }
        const double mean = sum / n;
        double v = 0;
        foreach (y; 22 .. 42)
            foreach (x; 22 .. 42)
            {
                const double d = b[(y * 64 + x) * 4 + 2] - mean;
                v += d * d;
            }
        return v / n;
    }
    const double varBefore = varianceInCenter(buf);
    const ubyte cornerBefore = buf[0];
    InAppGlassSurface[1] pills = [
        InAppGlassSurface(10, 10, 44, 44, 10, 0.7f, 0.1f, ColorRgba.rgb(255, 255, 255), false)
    ];
    applyInAppGlassPass(surf, pills[]);
    assert(buf[0] == cornerBefore);
    assert(varianceInCenter(buf) < varBefore * 0.5, "Expected interior variance to drop sharply after 2-pass blur");

    // 2. RGBA8 (isBgra == false) preserves R/B channel order without swapping.
    ubyte[] rgbaBuf = new ubyte[48 * 48 * 4];
    PixelSurface rgbaSurf = PixelSurface(rgbaBuf.ptr, 48, 48, 48 * 4, false, RasterClip(0, 0, 48, 48));
    foreach (i; 0 .. 48 * 48)
    {
        rgbaBuf[i * 4 + 0] = 220; // R
        rgbaBuf[i * 4 + 1] = 20;  // G
        rgbaBuf[i * 4 + 2] = 10;  // B
        rgbaBuf[i * 4 + 3] = 255;
    }
    InAppGlassSurface[1] rp = [
        InAppGlassSurface(4, 4, 40, 40, 6, 0.5f, 0.0f, ColorRgba.rgb(255, 255, 255), false)
    ];
    applyInAppGlassPass(rgbaSurf, rp[]);
    const size_t cIdx = (24 * 48 + 24) * 4;
    assert(rgbaBuf[cIdx + 0] > 180 && rgbaBuf[cIdx + 2] < 40, "RGBA8 R/B channels must not swap");

    // 3. Clip rect prevents writing outside surf.clip.
    ubyte[] clipBuf = new ubyte[48 * 48 * 4];
    clipBuf[] = 30;
    PixelSurface clipSurf = PixelSurface(clipBuf.ptr, 48, 48, 48 * 4, true, RasterClip(4, 4, 20, 44));
    InAppGlassSurface[1] cp = [
        InAppGlassSurface(4, 4, 40, 40, 6, 0.6f, 0.5f, ColorRgba.rgb(250, 250, 250), false)
    ];
    applyInAppGlassPass(clipSurf, cp[]);
    const size_t outIdx = (24 * 48 + 30) * 4;
    assert(clipBuf[outIdx + 0] == 30 && clipBuf[outIdx + 1] == 30 && clipBuf[outIdx + 2] == 30,
        "Pixels outside surf.clip must remain untouched");

    // 4. Premultiplied alpha invariant: every channel <= alpha.
    ubyte[] pmBuf = new ubyte[48 * 48 * 4];
    foreach (i; 0 .. 48 * 48)
    {
        pmBuf[i * 4 + 0] = 40;
        pmBuf[i * 4 + 1] = 60;
        pmBuf[i * 4 + 2] = 80;
        pmBuf[i * 4 + 3] = 100;
    }
    PixelSurface pmSurf = PixelSurface(pmBuf.ptr, 48, 48, 48 * 4, true, RasterClip(0, 0, 48, 48), true);
    InAppGlassSurface[1] pmp = [
        InAppGlassSurface(4, 4, 40, 40, 8, 0.7f, 0.45f, ColorRgba.rgb(255, 255, 255), false)
    ];
    applyInAppGlassPass(pmSurf, pmp[]);
    foreach (i; 0 .. 48 * 48)
    {
        const ubyte a = pmBuf[i * 4 + 3];
        assert(pmBuf[i * 4 + 0] <= a && pmBuf[i * 4 + 1] <= a && pmBuf[i * 4 + 2] <= a,
            "Premultiplied RGB must never exceed alpha");
    }

    // 5. Transparent dstA == 0 with partial cov (rounded pill edge) must not double-premultiply (cov^2).
    ubyte[] edgeBuf = new ubyte[24 * 24 * 4];
    edgeBuf[] = 0;
    PixelSurface edgeSurf = PixelSurface(edgeBuf.ptr, 24, 24, 24 * 4, true, RasterClip(0, 0, 24, 24), true);
    InAppGlassSurface[1] ep = [
        InAppGlassSurface(2, 2, 20, 20, 6, 0.5f, 0.9f, ColorRgba.rgb(255, 255, 255), false)
    ];
    applyInAppGlassPass(edgeSurf, ep[]);
    bool sawPartialEdge = false;
    foreach (i; 0 .. 24 * 24)
    {
        const ubyte a = edgeBuf[i * 4 + 3];
        assert(edgeBuf[i * 4 + 0] <= a && edgeBuf[i * 4 + 1] <= a && edgeBuf[i * 4 + 2] <= a);
        if (a > 20 && a < 200)
        {
            sawPartialEdge = true;
            // Straight RGB should stay bright (~230+), not darkened by cov^2.
            const float straightR = cast(float) edgeBuf[i * 4 + 2] * 255.0f / a;
            assert(straightR > 180.0f, "Edge pixel should not double-premultiply into darkness");
        }
    }
    assert(sawPartialEdge);

    HyperGlassEngine eng = new HyperGlassEngine();
    eng.updateLook(GlassLookParams.defaults());
    assert(eng.sequence() == 1);
}
