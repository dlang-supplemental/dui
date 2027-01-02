/// Shared Win32 32-bit DIB/GDI rasterizer backend for DUI hosts (`DuiWin32DibBackend`).
/// Fixes duplicated backend bugs in one place:
/// - Applies `RenderPolicy` (`applyDuiRasterPolicy` + font quality cache invalidation)
/// - Renders linear gradients on `FillRect`, `StrokeRect`, and `FillRoundedRect`
/// - Uses correct `StrokeCircle` arg order (`cmd.w` radius, `cmd.param` stroke width)
/// - Supports premultiplied-alpha translucent backdrops (`drawWin32AlphaTextW` + `applyInAppGlassPass`)
module dui.window.win32_host_backend;

version (Windows)
{
    import core.sys.windows.windows;
    import dew;
    import dew.backend.win32_text : drawWin32AlphaTextW, drawWin32SmoothTextW, Win32GdiVariableFontSmoothCutoffPx;
    import dew.raster;
    import dew.screenshot : encodeRgbaToPng, ScreenshotBackend;
    import dui.window.color_profile : DisplayColorProfile;
    import dui.window.font_defaults : loadDuiDefaultFonts, resolveDuiDefaultFontFamily;
    import dui.window.glass : applyInAppGlassPass, InAppGlassSurface, MAX_INAPP_GLASS_SURFACES;
    import dui.window.win32_startup : applyDuiRasterPolicy, duiGdiFontQuality;
    import std.algorithm : clamp, max, min;
    import std.file : write;
    import std.math : ceil;
    import std.utf : toUTF16;

    pragma(lib, "user32");
    pragma(lib, "gdi32");

    private struct NamedFontEntry
    {
        int px;
        bool bold;
        size_t famLen;
        char[64] fam;
        HFONT font;
    }

    private __gshared HDC gMeasureDc;
    private __gshared float gMeasureScale = 1.0f;
    private __gshared HFONT[2][257] gFontCache;
    private __gshared FontSmoothingMode gFontSmoothing = FontSmoothingMode.osDefault;
    private __gshared int gFontQuality = -1;
    private __gshared NamedFontEntry[64] gNamedFontCache;
    private __gshared size_t gNamedFontCount;
    private __gshared size_t gNamedFontCursor;

    void setDuiWin32MeasureScale(float scale) @trusted @nogc nothrow
    {
        gMeasureScale = scale > 0f ? scale : 1.0f;
    }

    float duiWin32MeasureScale() @trusted @nogc nothrow
    {
        return gMeasureScale;
    }

    size_t duiUtf8ToUtf16(const(char)[] s, wchar[] outBuf) @trusted @nogc nothrow
    {
        size_t o = 0;
        size_t i = 0;
        while (i < s.length && o < outBuf.length)
        {
            const ubyte b0 = s[i++];
            if (b0 < 0x80)
                outBuf[o++] = b0;
            else if ((b0 & 0xE0) == 0xC0 && i < s.length)
            {
                const ubyte b1 = s[i++];
                outBuf[o++] = cast(wchar)(((b0 & 0x1F) << 6) | (b1 & 0x3F));
            }
            else if ((b0 & 0xF0) == 0xE0 && i + 1 < s.length)
            {
                const ubyte b1 = s[i++];
                const ubyte b2 = s[i++];
                outBuf[o++] = cast(wchar)(((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F));
            }
            else if ((b0 & 0xF8) == 0xF0 && i + 2 < s.length && o + 1 < outBuf.length)
            {
                const ubyte b1 = s[i++];
                const ubyte b2 = s[i++];
                const ubyte b3 = s[i++];
                uint cp = ((b0 & 0x07) << 18) | ((b1 & 0x3F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F);
                cp -= 0x10000;
                outBuf[o++] = cast(wchar)(0xD800 + (cp >> 10));
                outBuf[o++] = cast(wchar)(0xDC00 + (cp & 0x3FF));
            }
        }
        return o;
    }

    HFONT duiWin32FontFor(int px, bool bold, const(char)[] fam = null) @trusted @nogc nothrow
    {
        px = max(1, min(256, px));
        const bi = bold ? 1 : 0;
        const defFace = resolveDuiDefaultFontFamily();
        const bool isDefault = !fam.length || fam == defFace;
        if (isDefault && gFontCache[px][bi] !is null)
            return gFontCache[px][bi];

        const int qual = duiGdiFontQuality(gFontSmoothing);
        auto face = isDefault ? defFace : fam;
        if (face.length > 63)
            face = face[0 .. 63];

        if (!isDefault)
        {
            foreach (i; 0 .. gNamedFontCount)
            {
                ref e = gNamedFontCache[i];
                if (e.px == px && e.bold == bold && e.famLen == face.length && e.fam[0 .. e.famLen] == face)
                    return e.font;
            }
        }

        wchar[64] wbuf = 0;
        const n = duiUtf8ToUtf16(face, wbuf[0 .. $ - 1]);
        wbuf[n] = 0;
        auto f = CreateFontW(-px, 0, 0, 0, bold ? FW_SEMIBOLD : FW_NORMAL, 0, 0, 0,
            DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, qual,
            DEFAULT_PITCH | FF_SWISS, wbuf.ptr);
        if (isDefault)
            gFontCache[px][bi] = f;
        else if (gNamedFontCount < gNamedFontCache.length)
        {
            ref e = gNamedFontCache[gNamedFontCount++];
            e.px = px;
            e.bold = bold;
            e.famLen = face.length;
            e.fam[0 .. face.length] = face[];
            e.font = f;
        }
        else
        {
            // Ring-evict oldest named font so cache never leaks unbounded HFONT handles.
            ref e = gNamedFontCache[gNamedFontCursor % gNamedFontCache.length];
            gNamedFontCursor++;
            if (e.font !is null)
                DeleteObject(e.font);
            e.px = px;
            e.bold = bold;
            e.famLen = face.length;
            e.fam[0 .. face.length] = face[];
            e.font = f;
        }
        return f;
    }

    private struct MeasureCacheEntry
    {
        ulong hash;
        uint len;
        int px;
        bool bold;
        int quality;
        float scaleQ;
        float width;
        char[48] fam;
        ubyte famLen;
        char[64] text;
        ubyte textLen;
    }

    private __gshared MeasureCacheEntry[64] gMeasureCache;
    private __gshared size_t gMeasureCacheCursor;

    private ulong hashMeasureKey(const(char)[] text, int px, bool bold, const(char)[] fam) @trusted @nogc nothrow
    {
        ulong h = 14695981039346656037UL;
        foreach (c; text)
        {
            h ^= cast(ubyte) c;
            h *= 1099511628211UL;
        }
        h ^= cast(uint) px;
        h *= 1099511628211UL;
        h ^= bold ? 1 : 0;
        h *= 1099511628211UL;
        foreach (c; fam)
        {
            h ^= cast(ubyte) c;
            h *= 1099511628211UL;
        }
        return h;
    }

    private float measureGdi(const(char)[] text, float fontSize, bool bold, const(char)[] fam) @trusted @nogc nothrow
    {
        if (!text.length || gMeasureDc is null)
            return defaultTextMeasure(text, fontSize, bold);
        const s = gMeasureScale > 0 ? gMeasureScale : 1.0f;
        const physPx = max(1, cast(int)(fontSize * s + 0.5f));
        const key = hashMeasureKey(text, physPx, bold, fam);
        foreach (ref e; gMeasureCache)
        {
            if (e.len == text.length && e.px == physPx && e.bold == bold && e.hash == key
                && e.quality == gFontQuality && e.scaleQ == s
                && e.famLen == fam.length && e.fam[0 .. e.famLen] == fam
                && e.textLen == text.length && e.text[0 .. e.textLen] == text)
                return e.width;
        }
        wchar[2048] buf = void;
        const n = duiUtf8ToUtf16(text, buf[]);
        auto f = duiWin32FontFor(physPx, bold, fam);
        if (f !is null)
            SelectObject(gMeasureDc, f);
        SIZE sz;
        if (!GetTextExtentPoint32W(gMeasureDc, buf.ptr, cast(int) n, &sz))
            return defaultTextMeasure(text, fontSize, bold);
        const measured = ceil(cast(float) sz.cx / s) + 1.0f;
        if (fam.length <= 48 && text.length <= 64)
        {
            ref slot = gMeasureCache[gMeasureCacheCursor % gMeasureCache.length];
            gMeasureCacheCursor++;
            slot.hash = key;
            slot.len = cast(uint) text.length;
            slot.px = physPx;
            slot.bold = bold;
            slot.quality = gFontQuality;
            slot.scaleQ = s;
            slot.width = measured;
            slot.famLen = cast(ubyte) fam.length;
            slot.fam[0 .. fam.length] = fam[];
            slot.textLen = cast(ubyte) text.length;
            slot.text[0 .. text.length] = text[];
        }
        return measured;
    }

    private float measureGdi3(const(char)[] text, float fontSize, bool bold) @trusted @nogc nothrow
    {
        return measureGdi(text, fontSize, bold, null);
    }

    /// Initialize shared GDI font measurement callbacks.
    void initDuiWin32Measure() @trusted
    {
        loadDuiDefaultFonts();
        if (gMeasureDc is null)
            gMeasureDc = CreateCompatibleDC(null);
        setTextMeasure(&measureGdi3);
        setTextMeasureWithFont(&measureGdi);
    }

    /// Shared Win32 32-bit DIB backend supporting solid, premultiplied translucent backdrops,
    /// wide-gamut color management, and `ScreenshotBackend` readback.
    final class DuiWin32DibBackend : RenderBackend, ScreenshotBackend
    {
        HDC memDc;
        HBITMAP dib;
        HGDIOBJ oldBmp;
        uint* bits;
        uint width, height;
        uint allocW, allocH;
        HDC target;
        ColorRgba clearColor = ColorRgba(246, 247, 249, 255);
        /// When true, clears and blends in premultiplied BGRA32 so DWM backdrops show through.
        bool translucentBackdrop;
        /// Active monitor color profile + Windows ACM/HDR state (set by window host).
        DisplayColorProfile displayProfile;
        private ColorManagedImageCache imageColorCache;
        private int clipDepth;
        private int clipOverflowDepth;

        this() @trusted
        {
            memDc = CreateCompatibleDC(null);
        }

        private uint stridePx() const @safe @nogc pure nothrow
        {
            return allocW ? allocW : width;
        }

        private void releaseDib() @trusted nothrow
        {
            if (dib !is null)
            {
                SelectObject(memDc, oldBmp);
                DeleteObject(dib);
                dib = null;
                oldBmp = null;
            }
            bits = null;
            allocW = 0;
            allocH = 0;
        }

        private bool allocateDib(uint aw, uint ah) @trusted
        {
            BITMAPINFO bi;
            bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
            bi.bmiHeader.biWidth = cast(int) aw;
            bi.bmiHeader.biHeight = -cast(int) ah;
            bi.bmiHeader.biPlanes = 1;
            bi.bmiHeader.biBitCount = 32;
            bi.bmiHeader.biCompression = BI_RGB;
            void* p;
            auto newDib = CreateDIBSection(memDc, &bi, DIB_RGB_COLORS, &p, null, 0);
            if (newDib is null || p is null)
                return false;
            dib = newDib;
            bits = cast(uint*) p;
            oldBmp = SelectObject(memDc, dib);
            allocW = aw;
            allocH = ah;
            return true;
        }

        override void resize(uint w, uint h) @trusted
        {
            import dui.window.win32_live : bucketDim256;
            w = max(1u, w);
            h = max(1u, h);
            if (dib !is null && w <= allocW && h <= allocH)
            {
                width = w;
                height = h;
                return;
            }
            releaseDib();
            width = 0;
            height = 0;
            if (!allocateDib(bucketDim256(w), bucketDim256(h)))
                return;
            width = w;
            height = h;
        }

        /// Shrink an oversized bucketed DIB back toward the current client size.
        void trim() @trusted
        {
            import dui.window.win32_live : bucketDim256;
            if (dib is null || width == 0 || height == 0)
                return;
            const wantW = bucketDim256(width);
            const wantH = bucketDim256(height);
            if (allocW <= wantW + 256 && allocH <= wantH + 256)
                return;
            const keepW = width;
            const keepH = height;
            releaseDib();
            width = 0;
            height = 0;
            if (!allocateDib(wantW, wantH))
                return;
            width = keepW;
            height = keepH;
        }

        override void shutdown() @trusted
        {
            releaseDib();
            if (memDc !is null)
            {
                DeleteDC(memDc);
                memDc = null;
            }
            width = 0;
            height = 0;
            imageColorCache.clear();
        }

        override bool captureRgba(out ubyte[] rgba, out uint w, out uint h) @safe
        {
            return captureRgbaTrusted(rgba, w, h);
        }

        private bool captureRgbaTrusted(out ubyte[] rgba, out uint w, out uint h) @trusted
        {
            if (bits is null || width == 0 || height == 0)
                return false;
            w = width;
            h = height;
            const n = cast(size_t) width * height;
            rgba.length = n * 4;
            const stride = stridePx();
            foreach (y; 0 .. height)
            {
                const srcRow = cast(size_t) y * stride;
                const dstRow = cast(size_t) y * width;
                foreach (x; 0 .. width)
                {
                    const i = dstRow + x;
                    const px = bits[srcRow + x];
                    const ubyte a = translucentBackdrop ? cast(ubyte)((px >> 24) & 0xFF) : 255;
                    ubyte r = cast(ubyte)((px >> 16) & 0xFF);
                    ubyte g = cast(ubyte)((px >> 8) & 0xFF);
                    ubyte b = cast(ubyte)(px & 0xFF);
                    if (translucentBackdrop && a > 0 && a < 255)
                    {
                        r = cast(ubyte) min(255u, cast(uint) r * 255u / a);
                        g = cast(ubyte) min(255u, cast(uint) g * 255u / a);
                        b = cast(ubyte) min(255u, cast(uint) b * 255u / a);
                    }
                    rgba[i * 4 + 0] = r;
                    rgba[i * 4 + 1] = g;
                    rgba[i * 4 + 2] = b;
                    rgba[i * 4 + 3] = 255;
                }
            }
            return true;
        }

        bool writePng(string path) @trusted
        {
            ubyte[] rgba;
            uint w, h;
            if (!captureRgbaTrusted(rgba, w, h))
                return false;
            auto png = encodeRgbaToPng(rgba, w, h);
            if (!png.length)
                return false;
            write(path, png);
            return true;
        }

        override void present(ref DisplayList list, uint w, uint h) @trusted
        {
            resize(w, h);
            if (bits is null)
                return;
            if (list.hasClearColor)
                clearColor = list.clearColor;
            applyDuiRasterPolicy(list.renderPolicy);
            gFontSmoothing = list.renderPolicy.fontSmoothing;
            const nextQuality = duiGdiFontQuality(gFontSmoothing);
            if (nextQuality != gFontQuality)
            {
                auto stockFont = GetStockObject(SYSTEM_FONT);
                if (stockFont !is null)
                {
                    if (memDc !is null) SelectObject(memDc, stockFont);
                    if (gMeasureDc !is null) SelectObject(gMeasureDc, stockFont);
                }
                foreach (ref row; gFontCache)
                    foreach (ref cached; row)
                        if (cached !is null)
                        {
                            DeleteObject(cached);
                            cached = null;
                        }
                foreach (i; 0 .. gNamedFontCount)
                    if (gNamedFontCache[i].font !is null)
                    {
                        DeleteObject(gNamedFontCache[i].font);
                        gNamedFontCache[i].font = null;
                    }
                gNamedFontCount = 0;
                gNamedFontCursor = 0;
                gFontQuality = nextQuality;
            }

            const ColorPipeline pipe = ColorPipeline.resolve(
                list.renderPolicy.color, displayProfile.profile, displayProfile.osManagesSdrToPanel, false);

            ColorRgba mapC1(const ref DrawCmd cmd) @safe @nogc pure nothrow
            {
                return cmd.hasWideColor
                    ? pipe.mapToRgba8(cmd.wideColor, cmd.gamutMapping)
                    : pipe.mapRgba8(cmd.color, cmd.srcColorSpace, cmd.gamutMapping);
            }
            ColorRgba mapC2(const ref DrawCmd cmd) @safe @nogc pure nothrow
            {
                return cmd.hasWideColor
                    ? pipe.mapToRgba8(cmd.wideColor2, cmd.gamutMapping)
                    : pipe.mapRgba8(cmd.color2, cmd.srcColorSpace, cmd.gamutMapping);
            }

            const bool usePremul = translucentBackdrop;
            const ColorRgba bgMapped = pipe.mapRgba8(clearColor);
            PixelSurface surf = PixelSurface(cast(ubyte*) bits, width, height, stridePx() * 4, true,
                RasterClip(0, 0, cast(int) width, cast(int) height), usePremul);
            clearSurface(surf, bgMapped.r, bgMapped.g, bgMapped.b, usePremul ? bgMapped.a : 255);

            RasterClip[32] clips;
            clipDepth = 0;
            clipOverflowDepth = 0;
            size_t glassUsedThisFrame = 0;
            RasterPath rpath;
            wchar[2048] textBuf = void;
            bool gdiDirty = false;
            void flushGdi() @trusted @nogc nothrow
            {
                if (gdiDirty)
                {
                    GdiFlush();
                    gdiDirty = false;
                }
            }
            SetBkMode(memDc, TRANSPARENT);
            SetTextAlign(memDc, TA_BASELINE | TA_LEFT | TA_NOUPDATECP);

            foreach (ref cmd; list.cmds)
            {
                final switch (cmd.op)
                {
                case DrawOp.FillRect:
                    flushGdi();
                    {
                        const c1 = mapC1(cmd);
                        static if (__traits(compiles, fillRadialRectRaster(surf, 0f, 0f, 1f, 1f, 0f, 0f, 0f, 1f, 1f, 0, 0, 0, 0, 0, 0, 0, 0)))
                        {
                            if (cmd.isRadial)
                            {
                                const c2 = mapC2(cmd);
                                fillRadialRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, 0,
                                    cmd.radialCenterX, cmd.radialCenterY, cmd.radialRadius, cmd.radialScaleY,
                                    c1.r, c1.g, c1.b, c1.a,
                                    c2.r, c2.g, c2.b, c2.a);
                                break;
                            }
                        }
                        if (cmd.hasGradient)
                        {
                            const c2 = mapC2(cmd);
                            fillLinearGradientRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h,
                                c1.r, c1.g, c1.b, c1.a,
                                c2.r, c2.g, c2.b, c2.a,
                                cmd.gradAngleDeg);
                        }
                        else
                            fillRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, c1.r, c1.g, c1.b, c1.a);
                    }
                    break;
                case DrawOp.StrokeRect:
                    flushGdi();
                    {
                        const c1 = mapC1(cmd);
                        if (cmd.hasGradient)
                        {
                            const c2 = mapC2(cmd);
                            strokeLinearGradientRoundedRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h,
                                cmd.cornerRadius, max(1.0f, cmd.param),
                                c1.r, c1.g, c1.b, c1.a,
                                c2.r, c2.g, c2.b, c2.a,
                                cmd.gradAngleDeg);
                        }
                        else
                            strokeRoundedRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.cornerRadius,
                                max(1.0f, cmd.param), c1.r, c1.g, c1.b, c1.a);
                    }
                    break;
                case DrawOp.FillRoundedRect:
                    flushGdi();
                    {
                        const c1 = mapC1(cmd);
                        static if (__traits(compiles, fillBlurredRoundedRectRaster(surf, 0f, 0f, 1f, 1f, 0f, 1f, 0, 0, 0, 0)))
                        {
                            if (cmd.blurStdDev > 0.0f)
                            {
                                fillBlurredRoundedRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.param,
                                    cmd.blurStdDev, c1.r, c1.g, c1.b, c1.a);
                                break;
                            }
                            if (cmd.isRadial)
                            {
                                const c2 = mapC2(cmd);
                                fillRadialRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.param,
                                    cmd.radialCenterX, cmd.radialCenterY, cmd.radialRadius, cmd.radialScaleY,
                                    c1.r, c1.g, c1.b, c1.a,
                                    c2.r, c2.g, c2.b, c2.a);
                                break;
                            }
                        }
                        if (cmd.hasGradient)
                        {
                            const c2 = mapC2(cmd);
                            fillLinearGradientRoundedRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.param,
                                c1.r, c1.g, c1.b, c1.a,
                                c2.r, c2.g, c2.b, c2.a,
                                cmd.gradAngleDeg);
                        }
                        else
                            fillRoundedRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.param,
                                c1.r, c1.g, c1.b, c1.a);
                    }
                    break;
                case DrawOp.FillCircle:
                    flushGdi();
                    {
                        const c1 = mapC1(cmd);
                        static if (__traits(compiles, fillRadialCircleRaster(surf, 0f, 0f, 1f, 0f, 0f, 1f, 1f, 0, 0, 0, 0, 0, 0, 0, 0)))
                        {
                            if (cmd.isRadial)
                            {
                                const c2 = mapC2(cmd);
                                fillRadialCircleRaster(surf, cmd.x, cmd.y, cmd.param,
                                    cmd.radialCenterX, cmd.radialCenterY, cmd.radialRadius, cmd.radialScaleY,
                                    c1.r, c1.g, c1.b, c1.a,
                                    c2.r, c2.g, c2.b, c2.a);
                                break;
                            }
                        }
                        fillCircleRaster(surf, cmd.x, cmd.y, cmd.param, c1.r, c1.g, c1.b, c1.a);
                    }
                    break;
                case DrawOp.StrokeCircle:
                    flushGdi();
                    {
                        const c1 = mapC1(cmd);
                        // Fixed arg order: DisplayList.strokeCircle stores radius in cmd.w, strokeW in cmd.param.
                        strokeCircleRaster(surf, cmd.x, cmd.y, cmd.w, max(1.0f, cmd.param),
                            c1.r, c1.g, c1.b, c1.a);
                    }
                    break;
                case DrawOp.Line:
                    flushGdi();
                    {
                        const c1 = mapC1(cmd);
                        strokeLineRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, max(1.0f, cmd.param),
                            c1.r, c1.g, c1.b, c1.a);
                    }
                    break;
                case DrawOp.TextRun:
                    if (cmd.text.length && surf.clip.x1 > surf.clip.x0 && surf.clip.y1 > surf.clip.y0)
                    {
                        const c1 = mapC1(cmd);
                        const px = max(1, cast(int)(cmd.fontSize + 0.5f));
                        const tx = cast(int)(cmd.x + 0.5f);
                        const ty = cast(int)(cmd.y + 0.5f);
                        const fam = cmd.fontFamily.length ? cmd.fontFamily : resolveDuiDefaultFontFamily();
                        const(wchar)[] wt;
                        if (cmd.text.length <= textBuf.length)
                        {
                            const n = duiUtf8ToUtf16(cmd.text, textBuf[]);
                            wt = textBuf[0 .. n];
                        }
                        else
                        {
                            wt = toUTF16(cmd.text);
                        }
                        if (usePremul || c1.a < 255)
                        {
                            flushGdi();
                            drawWin32AlphaTextW(cast(ubyte*) bits, cast(int) width, cast(int) height,
                                cast(int)(stridePx() * 4), tx, ty, wt, px, fam, cmd.bold,
                                c1.r, c1.g, c1.b, c1.a,
                                false, surf.clip.x0, surf.clip.y0,
                                surf.clip.x1 - surf.clip.x0, surf.clip.y1 - surf.clip.y0);
                            break;
                        }
                        if (px >= Win32GdiVariableFontSmoothCutoffPx)
                        {
                            const bool useCT = gFontSmoothing != FontSmoothingMode.grayscale
                                && gFontSmoothing != FontSmoothingMode.aliased;
                            if (drawWin32SmoothTextW(memDc, tx, ty, wt, px, fam, cmd.bold,
                                    c1.r, c1.g, c1.b,
                                    useCT, false,
                                    surf.clip.x0, surf.clip.y0,
                                    surf.clip.x1 - surf.clip.x0, surf.clip.y1 - surf.clip.y0))
                            {
                                gdiDirty = true;
                                break;
                            }
                        }
                        SelectObject(memDc, duiWin32FontFor(px, cmd.bold, fam));
                        SetTextColor(memDc, RGB(c1.r, c1.g, c1.b));
                        RECT cr = RECT(surf.clip.x0, surf.clip.y0, surf.clip.x1, surf.clip.y1);
                        ExtTextOutW(memDc, tx, ty, ETO_CLIPPED, &cr,
                            wt.ptr, cast(UINT) wt.length, null);
                        gdiDirty = true;
                    }
                    break;
                case DrawOp.ClipPush:
                    if (clipDepth < clips.length)
                    {
                        clips[clipDepth++] = surf.clip;
                        surf.clip.x0 = max(surf.clip.x0, cast(int) cmd.x);
                        surf.clip.y0 = max(surf.clip.y0, cast(int) cmd.y);
                        surf.clip.x1 = min(surf.clip.x1, cast(int)(cmd.x + cmd.w + 0.5f));
                        surf.clip.y1 = min(surf.clip.y1, cast(int)(cmd.y + cmd.h + 0.5f));
                        static if (__traits(compiles, surf.clip.hasRoundedRect))
                        {
                            if (cmd.cornerRadius > 0.5f && cmd.w > 0 && cmd.h > 0)
                            {
                                surf.clip.hasRoundedRect = true;
                                surf.clip.rx = cmd.x;
                                surf.clip.ry = cmd.y;
                                surf.clip.rw = cmd.w;
                                surf.clip.rh = cmd.h;
                                surf.clip.rRadius = cmd.cornerRadius;
                            }
                        }
                    }
                    else
                    {
                        clipOverflowDepth++;
                    }
                    break;
                case DrawOp.ClipPop:
                    if (clipOverflowDepth > 0)
                        clipOverflowDepth--;
                    else if (clipDepth > 0)
                        surf.clip = clips[--clipDepth];
                    break;
                case DrawOp.PathBegin:
                    rpath.begin();
                    break;
                case DrawOp.PathMoveTo:
                    rpath.moveTo(cmd.x, cmd.y);
                    break;
                case DrawOp.PathLineTo:
                    rpath.lineTo(cmd.x, cmd.y);
                    break;
                case DrawOp.PathQuadTo:
                    rpath.quadTo(cmd.c1x, cmd.c1y, cmd.x, cmd.y);
                    break;
                case DrawOp.PathCubicTo:
                    rpath.cubicTo(cmd.c1x, cmd.c1y, cmd.c2x, cmd.c2y, cmd.x, cmd.y);
                    break;
                case DrawOp.PathClose:
                    rpath.close();
                    break;
                case DrawOp.PathFill:
                    flushGdi();
                    {
                        const c1 = mapC1(cmd);
                        rpath.fill(surf, c1.r, c1.g, c1.b, c1.a);
                    }
                    break;
                case DrawOp.PathStroke:
                    flushGdi();
                    {
                        const c1 = mapC1(cmd);
                        rpath.stroke(surf, max(0.75f, cmd.param),
                            c1.r, c1.g, c1.b, c1.a, cmd.roundCap);
                    }
                    break;
                case DrawOp.ImageBlit:
                    flushGdi();
                    if (cmd.pixels.length && cmd.srcW > 0 && cmd.srcH > 0)
                    {
                        const mappedPx = imageColorCache.transformRgba8(
                            cmd.pixels, cmd.srcW, cmd.srcH, pipe, cmd.srcColorSpace, cmd.gamutMapping);
                        blitImageSurface(surf, cmd.x, cmd.y, cmd.w, cmd.h,
                            cmd.srcW, cmd.srcH, mappedPx, cmd.alpha,
                            cmd.imageFit, cmd.imageAlignX, cmd.imageAlignY,
                            cmd.imageTileScale, cmd.cornerRadius);
                    }
                    break;
                case DrawOp.GlassRegion:
                    flushGdi();
                    {
                        const c1 = mapC1(cmd);
                        if (glassUsedThisFrame < MAX_INAPP_GLASS_SURFACES)
                        {
                            const bool isDark = (0.299f * bgMapped.r + 0.587f * bgMapped.g + 0.114f * bgMapped.b) < 128.0f;
                            InAppGlassSurface gs = InAppGlassSurface(
                                cmd.x, cmd.y, cmd.w, cmd.h, cmd.param,
                                cmd.c1x, cmd.c1y, c1, isDark);
                            applyInAppGlassPass(surf, (&gs)[0 .. 1]);
                            glassUsedThisFrame++;
                        }
                        else
                        {
                            const ubyte effA = cast(ubyte)(c1.a * clamp(cmd.c1y, 0.12f, 0.9f));
                            fillRoundedRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.param,
                                c1.r, c1.g, c1.b, effA);
                        }
                    }
                    break;
                }
            }

            flushGdi();
            if (target !is null)
                BitBlt(target, 0, 0, cast(int) width, cast(int) height, memDc, 0, 0, SRCCOPY);
        }
    }
}

version (Windows)
{
    private DuiWin32DibBackend gFlyoutRaster;

    private bool rasterHoverFlyout(ref DisplayList list, uint w, uint h,
        ref ubyte[] rgba, out uint outW, out uint outH) @trusted
    {
        if (gFlyoutRaster is null)
            gFlyoutRaster = new DuiWin32DibBackend();
        gFlyoutRaster.translucentBackdrop = false;
        gFlyoutRaster.present(list, w, h);
        return gFlyoutRaster.captureRgba(rgba, outW, outH);
    }

    shared static this()
    {
        import dui.overlays.manager : setHoverFlyoutRasterizer;
        setHoverFlyoutRasterizer(&rasterHoverFlyout);
    }
}
else
{
    void setDuiWin32MeasureScale(float) @safe @nogc nothrow {}
    float duiWin32MeasureScale() @safe @nogc pure nothrow { return 1.0f; }
    void initDuiWin32Measure() @safe {}
}
