/// Native Win32 ClearType DIB/GDI host for DUI Demo (zero external DLL dependencies).
/// Supports resource icon `1` + `.ico` fallback, DWM dark frame sync, `Win32FramePacer`,
/// `GetOpenFileNameW`/`GetSaveFileNameW`, `WM_APP_POST` thread marshaling for live RPC edits,
/// mouse Back/Forward nav, `Ctrl++`/`-`/`0`/wheel zoom, `Ctrl+S`/`Z`/`Y`/`F12`, and PNG dumps.
module dui_demo.win32_host;

version (Windows):

import core.sys.windows.windows;
import dew;
import dew.backend.win32_text : drawWin32SmoothTextW, Win32GdiVariableFontSmoothCutoffPx;
import dew.raster;
import dew.screenshot : encodeRgbaToPng;
import dui;
import dui.window.busy_overlay : beginBusyOverlay, endBusyOverlay;
import dui.window.font_defaults : loadDuiDefaultFonts, resolveDuiDefaultFontFamily;
import dui.window.win32_startup : applyDuiRasterPolicy, duiGdiFontQuality, prepareDuiWin32Host;
import dui.window.frame_chrome : syncNativeWindowFrame;
import dui.window.frame_pacer : Win32FramePacer, WM_APP_FRAME_TICK;
import std.algorithm : max, min;
import std.conv : to;
import std.file : exists, getcwd, thisExePath, write;
import std.math : ceil;
import std.path : buildPath, dirName;
import std.utf : toUTF16, toUTF16z;

private enum UINT IMAGE_ICON_ = 1;
private enum UINT LR_LOADFROMFILE_ = 0x0010;
private enum UINT LR_DEFAULTSIZE_ = 0x0040;
private enum UINT WM_DPICHANGED_ = 0x02E0;
private enum UINT WM_XBUTTONUP_ = 0x020C;
private enum UINT WM_APP_POST = WM_APP + 11;
private enum UINT XBUTTON1_ = 0x0001;
private enum UINT XBUTTON2_ = 0x0002;
private enum int CLEARTYPE_NATURAL_QUALITY_ = 6;
private enum int ANTIALIASED_QUALITY_ = 4;
private enum UINT RDW_INVALIDATE_ = 0x0001;
private enum UINT RDW_NOERASE_ = 0x0020;
private enum UINT RDW_UPDATENOW_ = 0x0100;
private enum uint OFN_PATHMUSTEXIST_ = 0x00000800;
private enum uint OFN_FILEMUSTEXIST_ = 0x00001000;
private enum uint OFN_OVERWRITEPROMPT_ = 0x00000002;
private enum uint OFN_NOCHANGEDIR_ = 0x00000008;

private struct OPENFILENAMEW_
{
    DWORD lStructSize;
    HWND hwndOwner;
    HINSTANCE hInstance;
    LPCWSTR lpstrFilter;
    LPWSTR lpstrCustomFilter;
    DWORD nMaxCustFilter;
    DWORD nFilterIndex;
    LPWSTR lpstrFile;
    DWORD nMaxFile;
    LPWSTR lpstrFileTitle;
    DWORD nMaxFileTitle;
    LPCWSTR lpstrInitialDir;
    LPCWSTR lpstrTitle;
    DWORD Flags;
    WORD nFileOffset;
    WORD nFileExtension;
    LPCWSTR lpstrDefExt;
    LPARAM lCustData;
    void* lpfnHook;
    LPCWSTR lpTemplateName;
    void* pvReserved;
    DWORD dwReserved;
    DWORD FlagsEx;
}

pragma(lib, "user32");
pragma(lib, "gdi32");
pragma(lib, "advapi32");
pragma(lib, "shell32");
pragma(lib, "ole32");
pragma(lib, "comdlg32");
pragma(lib, "dwmapi");

private extern (Windows) nothrow @nogc
{
    BOOL AttachConsole(DWORD);
    UINT GetDpiForWindow(HWND);
    BOOL SetProcessDpiAwarenessContext(void*);
    BOOL RedrawWindow(HWND, const(RECT)*, HRGN, UINT);
    BOOL GetOpenFileNameW(OPENFILENAMEW_*);
    BOOL GetSaveFileNameW(OPENFILENAMEW_*);
}

/// Attach to parent console when invoked with CLI args from a terminal (never opens a console window).
void attachParentConsoleForCli() @trusted nothrow
{
    enum DWORD ATTACH_PARENT_PROCESS_ = 0xFFFFFFFF;
    AttachConsole(ATTACH_PARENT_PROCESS_);
}

/// Create Start Menu shortcut (`$SMPROGRAMS\DUI Demo.lnk`) silently without flashing a console.
bool installDemoStartMenuShortcut() @trusted nothrow
{
    try
    {
        import std.process : Config, execute;
        const exe = thisExePath();
        const workDir = dirName(exe);
        const script =
            "$ws = New-Object -ComObject WScript.Shell; "
            ~ "$lnk = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'DUI Demo.lnk')); "
            ~ "$lnk.TargetPath = '" ~ exe.replace("'", "''") ~ "'; "
            ~ "$lnk.WorkingDirectory = '" ~ workDir.replace("'", "''") ~ "'; "
            ~ "$lnk.IconLocation = '" ~ exe.replace("'", "''") ~ ",0'; "
            ~ "$lnk.Description = 'Official pure-stock DUI component showcase'; "
            ~ "$lnk.Save()";
        auto res = execute(["powershell.exe", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", script],
            null, Config.suppressConsole);
        return res.status == 0;
    }
    catch (Exception)
    {
        return false;
    }
}

/// Remove Start Menu shortcut (`$SMPROGRAMS\DUI Demo.lnk`) silently.
bool removeDemoStartMenuShortcut() @trusted nothrow
{
    try
    {
        import std.process : Config, execute;
        const script = "$p = Join-Path ([Environment]::GetFolderPath('Programs')) 'DUI Demo.lnk'; if (Test-Path $p) { Remove-Item -Force $p }";
        auto res = execute(["powershell.exe", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", script],
            null, Config.suppressConsole);
        return res.status == 0;
    }
    catch (Exception)
    {
        return false;
    }
}

import std.string : replace;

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
private __gshared int gFontQuality = 6;
private __gshared NamedFontEntry[64] gNamedFontCache;
private __gshared size_t gNamedFontCount;
private __gshared Win32DemoHost[HWND] gHosts;

private size_t utf8ToUtf16(const(char)[] s, wchar[] outBuf) @trusted @nogc nothrow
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

private HFONT fontFor(int px, bool bold, const(char)[] fam = null) @trusted @nogc nothrow
{
    px = max(1, min(256, px));
    const bi = bold ? 1 : 0;
    const defFace = resolveDuiDefaultFontFamily();
    const bool isDefault = !fam.length || fam == defFace;
    if (isDefault && gFontCache[px][bi] !is null)
        return gFontCache[px][bi];

    // GDI handles sizes < Win32GdiVariableFontSmoothCutoffPx (28px).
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
    const n = utf8ToUtf16(face, wbuf[0 .. $ - 1]);
    wbuf[n] = 0;
    auto f = CreateFontW(-px, 0, 0, 0, bold ? FW_SEMIBOLD : FW_NORMAL, 0, 0, 0,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, qual,
        DEFAULT_PITCH | FF_SWISS, wbuf.ptr);
    if (isDefault)
    {
        gFontCache[px][bi] = f;
    }
    else if (gNamedFontCount < gNamedFontCache.length)
    {
        ref e = gNamedFontCache[gNamedFontCount++];
        e.px = px;
        e.bold = bold;
        e.famLen = face.length;
        e.fam[0 .. face.length] = face[];
        e.font = f;
    }
    return f;
}

private float measureGdi(const(char)[] text, float fontSize, bool bold, const(char)[] fam) @trusted @nogc nothrow
{
    if (!text.length || gMeasureDc is null)
        return defaultTextMeasure(text, fontSize, bold);
    const s = gMeasureScale > 0 ? gMeasureScale : 1.0f;
    const physPx = max(1, cast(int)(fontSize * s + 0.5f));
    wchar[2048] buf = void;
    const n = utf8ToUtf16(text, buf[]);
    auto f = fontFor(physPx, bold, fam);
    if (f !is null)
        SelectObject(gMeasureDc, f);
    SIZE sz;
    if (!GetTextExtentPoint32W(gMeasureDc, buf.ptr, cast(int) n, &sz))
        return defaultTextMeasure(text, fontSize, bold);
    return ceil(cast(float) sz.cx / s) + 1.0f;
}

private float measureGdi3(const(char)[] text, float fontSize, bool bold) @trusted @nogc nothrow
{
    return measureGdi(text, fontSize, bold, null);
}

private void initGdiMeasure() @trusted
{
    loadDuiDefaultFonts();
    if (gMeasureDc is null)
        gMeasureDc = CreateCompatibleDC(null);
    setTextMeasure(&measureGdi3);
    setTextMeasureWithFont(&measureGdi);
}

/// Pure Win32 GDI DIB rasterizer backend using `dew.raster` (zero external DLL dependencies).
final class GdiDibBackend : RenderBackend
{
    HDC memDc;
    HBITMAP dib;
    HGDIOBJ oldBmp;
    uint* bits;
    uint width, height;
    HDC target;
    ColorRgba clearColor = ColorRgba(248, 249, 251, 255);
    private int clipDepth;

    this() @trusted
    {
        memDc = CreateCompatibleDC(null);
    }

    override void resize(uint w, uint h) @trusted
    {
        w = max(1u, w);
        h = max(1u, h);
        if (w == width && h == height && dib !is null)
            return;
        if (dib !is null)
        {
            SelectObject(memDc, oldBmp);
            DeleteObject(dib);
        }
        BITMAPINFO bi;
        bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
        bi.bmiHeader.biWidth = cast(int) w;
        bi.bmiHeader.biHeight = -cast(int) h;
        bi.bmiHeader.biPlanes = 1;
        bi.bmiHeader.biBitCount = 32;
        bi.bmiHeader.biCompression = BI_RGB;
        void* p;
        dib = CreateDIBSection(memDc, &bi, DIB_RGB_COLORS, &p, null, 0);
        bits = cast(uint*) p;
        oldBmp = SelectObject(memDc, dib);
        width = w;
        height = h;
    }

    override void shutdown() @trusted
    {
        if (dib !is null)
        {
            SelectObject(memDc, oldBmp);
            DeleteObject(dib);
            dib = null;
        }
        if (memDc !is null)
        {
            DeleteDC(memDc);
            memDc = null;
        }
    }

    bool writePng(string path) @trusted
    {
        if (bits is null || width == 0 || height == 0)
            return false;
        const n = cast(size_t) width * height;
        auto rgba = new ubyte[n * 4];
        foreach (i; 0 .. n)
        {
            const px = bits[i];
            rgba[i * 4 + 0] = cast(ubyte)((px >> 16) & 0xFF);
            rgba[i * 4 + 1] = cast(ubyte)((px >> 8) & 0xFF);
            rgba[i * 4 + 2] = cast(ubyte)(px & 0xFF);
            rgba[i * 4 + 3] = 255;
        }
        auto png = encodeRgbaToPng(rgba, width, height);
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
            foreach (ref row; gFontCache)
                foreach (ref cached; row)
                    if (cached !is null)
                    {
                        DeleteObject(cached);
                        cached = null;
                    }
            gFontQuality = nextQuality;
        }
        const uint bg = (cast(uint) clearColor.r << 16) | (cast(uint) clearColor.g << 8) | clearColor.b;
        const n = cast(size_t) width * height;
        bits[0 .. n] = bg;

        PixelSurface surf = PixelSurface(cast(ubyte*) bits, width, height, width * 4, true,
            RasterClip(0, 0, cast(int) width, cast(int) height));
        RasterClip[32] clips;
        clipDepth = 0;
        RasterPath rpath;
        SetBkMode(memDc, TRANSPARENT);
        SetTextAlign(memDc, TA_BASELINE | TA_LEFT | TA_NOUPDATECP);
        foreach (ref cmd; list.cmds)
        {
            final switch (cmd.op)
            {
            case DrawOp.FillRect:
                fillRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h,
                    cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.StrokeRect:
                strokeRoundedRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.cornerRadius,
                    max(1.0f, cmd.param), cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.FillRoundedRect:
                fillRoundedRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.param,
                    cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.FillCircle:
                fillCircleRaster(surf, cmd.x, cmd.y, cmd.param,
                    cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.StrokeCircle:
                strokeCircleRaster(surf, cmd.x, cmd.y, cmd.param, max(1.0f, cmd.cornerRadius),
                    cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.Line:
                strokeLineRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, max(1.0f, cmd.param),
                    cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.TextRun:
                if (cmd.text.length)
                {
                    GdiFlush();
                    const px = max(1, cast(int)(cmd.fontSize + 0.5f));
                    const tx = cast(int)(cmd.x + 0.5f);
                    const ty = cast(int)(cmd.y + 0.5f);
                    const fam = cmd.fontFamily.length ? cmd.fontFamily : resolveDuiDefaultFontFamily();
                    auto wt = toUTF16(cmd.text);
                    if (px >= Win32GdiVariableFontSmoothCutoffPx)
                    {
                        if (drawWin32SmoothTextW(memDc, tx, ty, wt, px, fam, cmd.bold,
                                cmd.color.r, cmd.color.g, cmd.color.b,
                                true, false,
                                surf.clip.x0, surf.clip.y0,
                                surf.clip.x1 - surf.clip.x0, surf.clip.y1 - surf.clip.y0))
                        {
                            GdiFlush();
                            break;
                        }
                    }
                    SelectObject(memDc, fontFor(px, cmd.bold, fam));
                    SetTextColor(memDc, RGB(cmd.color.r, cmd.color.g, cmd.color.b));
                    RECT cr = RECT(surf.clip.x0, surf.clip.y0, surf.clip.x1, surf.clip.y1);
                    ExtTextOutW(memDc, tx, ty, ETO_CLIPPED, &cr,
                        wt.ptr, cast(UINT) wt.length, null);
                    GdiFlush();
                }
                break;
            case DrawOp.ClipPush:
                if (clipDepth < clips.length)
                {
                    clips[clipDepth++] = surf.clip;
                    surf.clip.x0 = max(surf.clip.x0, cast(int) cmd.x);
                    surf.clip.y0 = max(surf.clip.y0, cast(int) cmd.y);
                    surf.clip.x1 = min(surf.clip.x1, cast(int)(cmd.x + cmd.w));
                    surf.clip.y1 = min(surf.clip.y1, cast(int)(cmd.y + cmd.h));
                }
                break;
            case DrawOp.ClipPop:
                if (clipDepth > 0)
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
                rpath.fill(surf, cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.PathStroke:
                rpath.stroke(surf, max(1.0f, cmd.param),
                    cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a, cmd.roundCap);
                break;
            case DrawOp.ImageBlit:
                blitImageSurface(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.srcW, cmd.srcH,
                    cmd.pixels, cmd.alpha, cmd.imageFit, cmd.imageAlignX, cmd.imageAlignY,
                    cmd.imageTileScale, cmd.cornerRadius);
                break;
            }
        }
        GdiFlush();
        if (target !is null)
            BitBlt(target, 0, 0, cast(int) width, cast(int) height, memDc, 0, 0, SRCCOPY);
    }
}

/// Native Win32 window host with embedded icon resource `1`, DWM chrome sync, and RPC thread marshaling.
final class Win32DemoHost
{
    DuiApp* app;
    HWND hwnd;
    GdiDibBackend gdi;
    Win32FramePacer pacer;
    float scale = 1.0f;
    bool buttonHeld;
    void delegate() @trusted[] postQueue;

    void delegate() @trusted onSaveShortcut;
    void delegate() @trusted onUndoShortcut;
    void delegate() @trusted onRedoShortcut;
    void delegate() @trusted onNavBack;
    void delegate() @trusted onNavForward;

    this(DuiApp* app) @trusted
    {
        this.app = app;
        initGdiMeasure();
        gdi = new GdiDibBackend();
        pacer = new Win32FramePacer();
    }

    bool create(string title, int logicalW, int logicalH) @trusted
    {
        SetProcessDpiAwarenessContext(cast(void*) -4); // PER_MONITOR_AWARE_V2
        auto hInst = GetModuleHandleW(null);
        const clsName = "DlangSupplementalDuiDemoWindow"w;
        WNDCLASSW wc;
        wc.lpfnWndProc = &demoWndProc;
        wc.hInstance = hInst;
        wc.lpszClassName = clsName.ptr;
        wc.hCursor = LoadCursorW(null, IDC_ARROW);
        auto hBig = loadAppIcon(hInst, 32);
        wc.hIcon = hBig;
        RegisterClassW(&wc);

        hwnd = CreateWindowExW(0, clsName.ptr, title.toUTF16z,
            WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, logicalW, logicalH,
            null, null, hInst, null);
        if (hwnd is null)
            return false;

        gHosts[hwnd] = this;
        auto hSmall = loadAppIcon(hInst, 16);
        if (hBig !is null)
            SendMessageW(hwnd, WM_SETICON, ICON_BIG, cast(LPARAM) hBig);
        if (hSmall !is null)
            SendMessageW(hwnd, WM_SETICON, ICON_SMALL, cast(LPARAM) hSmall);

        const dpi = GetDpiForWindow(hwnd);
        scale = dpi > 0 ? cast(float) dpi / 96.0f : 1.0f;
        gMeasureScale = scale;

        RECT rc;
        GetClientRect(hwnd, &rc);
        const pw = max(1, rc.right - rc.left);
        const ph = max(1, rc.bottom - rc.top);

        prepareDuiWin32Host(*app);
        app.dew.syncFromFramebuffer(pw, ph, ScaleFactor.uniform(scale));
        app.dew.backend = gdi;

        syncThemeChrome();
        pacer.attach(cast(void*) hwnd);
        ShowWindow(hwnd, SW_SHOWNORMAL);
        UpdateWindow(hwnd);
        pacer.setActive(app.hasActiveAnimations());
        return true;
    }

    void syncThemeChrome() @trusted nothrow
    {
        if (hwnd is null || app is null)
            return;
        gdi.clearColor = app.theme.targetTokens().colors.windowBackground;
        syncNativeWindowFrame(cast(void*) hwnd, app.theme);
    }

    void flashBusyOverlay(uint ms = 800) @trusted
    {
        if (hwnd is null)
            return;
        import core.thread : Thread;
        import core.time : msecs;
        beginBusyOverlay(cast(void*) hwnd, app.theme.mode == ThemeMode.dark);
        auto t = new Thread(() @trusted {
            Thread.sleep(ms.msecs);
            endBusyOverlay();
        });
        t.isDaemon = true;
        t.start();
    }

    string openFileDialog(string title = "Open DUI Design or Source") @trusted
    {
        wchar[1024] buf = 0;
        const filter = "DUI Designs & D Source (*.dui.kdl;*.kdl;*.json;*.d)\0*.dui.kdl;*.kdl;*.json;*.d\0All Files (*.*)\0*.*\0\0"w;
        OPENFILENAMEW_ ofn;
        ofn.lStructSize = OPENFILENAMEW_.sizeof;
        ofn.hwndOwner = hwnd;
        ofn.lpstrFilter = filter.ptr;
        ofn.lpstrFile = buf.ptr;
        ofn.nMaxFile = cast(DWORD) buf.length;
        ofn.lpstrTitle = title.toUTF16z;
        ofn.Flags = OFN_PATHMUSTEXIST_ | OFN_FILEMUSTEXIST_ | OFN_NOCHANGEDIR_;
        if (!GetOpenFileNameW(&ofn))
            return "";
        size_t len = 0;
        while (len < buf.length && buf[len] != 0)
            len++;
        import std.utf : toUTF8;
        return toUTF8(buf[0 .. len]);
    }

    string saveFileDialog(string defaultName = "design.dui.kdl", string title = "Save DUI Design") @trusted
    {
        wchar[1024] buf = 0;
        const n = utf8ToUtf16(defaultName, buf[0 .. $ - 1]);
        buf[n] = 0;
        const filter = "DUI KDL (*.dui.kdl)\0*.dui.kdl\0Pure D Source (*.d)\0*.d\0JSON Node Map (*.json)\0*.json\0All Files (*.*)\0*.*\0\0"w;
        OPENFILENAMEW_ ofn;
        ofn.lStructSize = OPENFILENAMEW_.sizeof;
        ofn.hwndOwner = hwnd;
        ofn.lpstrFilter = filter.ptr;
        ofn.lpstrFile = buf.ptr;
        ofn.nMaxFile = cast(DWORD) buf.length;
        ofn.lpstrTitle = title.toUTF16z;
        ofn.lpstrDefExt = "kdl"w.ptr;
        ofn.Flags = OFN_PATHMUSTEXIST_ | OFN_OVERWRITEPROMPT_ | OFN_NOCHANGEDIR_;
        if (!GetSaveFileNameW(&ofn))
            return "";
        size_t len = 0;
        while (len < buf.length && buf[len] != 0)
            len++;
        import std.utf : toUTF8;
        return toUTF8(buf[0 .. len]);
    }

    void post(void delegate() @trusted fn) @trusted nothrow
    {
        try
        {
            synchronized (this)
                postQueue ~= fn;
            if (hwnd !is null)
                PostMessageW(hwnd, WM_APP_POST, 0, 0);
        }
        catch (Exception)
        {
        }
    }

    /// Execute `fn` synchronously on the UI thread with a bounded 5s timeout (for live RPC edits).
    void marshalSync(void delegate() @trusted fn) @trusted
    {
        import core.sync.condition : Condition;
        import core.sync.mutex : Mutex;
        import core.time : msecs;

        if (hwnd is null)
        {
            fn();
            return;
        }
        auto mtx = new Mutex();
        auto cond = new Condition(mtx);
        bool done = false;
        Throwable captured;

        post(() @trusted {
            try
                fn();
            catch (Throwable ex)
                captured = ex;
            synchronized (mtx)
            {
                done = true;
                cond.notify();
            }
        });

        synchronized (mtx)
        {
            if (!done)
                cond.wait(5000.msecs);
        }
        if (captured !is null)
            throw new Exception(captured.msg);
    }

    void invalidate() @trusted nothrow
    {
        if (hwnd !is null)
            InvalidateRect(hwnd, null, FALSE);
    }

    void closeWindow() @trusted nothrow
    {
        if (hwnd !is null)
            PostMessageW(hwnd, WM_CLOSE, 0, 0);
    }

    int runMessageLoop() @trusted
    {
        MSG msg;
        while (GetMessageW(&msg, null, 0, 0) > 0)
        {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        return cast(int) msg.wParam;
    }

    private static HICON loadAppIcon(HINSTANCE hInst, int px) @trusted nothrow
    {
        // Primary: compiled Win32 icon resource #1 (`assets/icons/dui-demo.res`).
        auto hRes = cast(HICON) LoadImageW(hInst, cast(LPCWSTR) 1, IMAGE_ICON_, px, px, 0);
        if (hRes !is null)
            return hRes;
        try
        {
            const exeDir = dirName(thisExePath());
            foreach (cand; [
                buildPath(exeDir, "dui-demo.ico"),
                buildPath(exeDir, "assets", "icons", "dui-demo.ico"),
                buildPath(getcwd(), "assets", "icons", "dui-demo.ico"),
            ])
            {
                if (exists(cand))
                {
                    auto h = cast(HICON) LoadImageW(null, cand.toUTF16z, IMAGE_ICON_, px, px,
                        LR_LOADFROMFILE_ | (px == 0 ? LR_DEFAULTSIZE_ : 0));
                    if (h !is null)
                        return h;
                }
            }
        }
        catch (Exception)
        {
        }
        return LoadIconW(null, IDI_APPLICATION);
    }

    LRESULT handle(UINT msg, WPARAM wp, LPARAM lp) @trusted
    {
        switch (msg)
        {
        case WM_ERASEBKGND:
            return 1;
        case WM_PAINT:
            {
                PAINTSTRUCT ps;
                auto dc = BeginPaint(hwnd, &ps);
                scope (exit) EndPaint(hwnd, &ps);
                gdi.clearColor = app.theme.current.colors.windowBackground;
                gdi.target = dc;
                app.frame(0);
                gdi.target = null;
                pacer.setActive(app.hasActiveAnimations());
            }
            return 0;
        case WM_APP_FRAME_TICK:
            pacer.acknowledgeTick();
            if (app.tickAnimations() || app.hasActiveAnimations())
                invalidate();
            else
                pacer.setActive(false);
            return 0;
        case WM_SIZE:
            if (wp != SIZE_MINIMIZED)
            {
                RECT rc;
                GetClientRect(hwnd, &rc);
                const pw = max(1, rc.right - rc.left);
                const ph = max(1, rc.bottom - rc.top);
                gMeasureScale = scale;
                app.dew.syncFromFramebuffer(pw, ph, ScaleFactor.uniform(scale));
                app.requestRebuild();
                RedrawWindow(hwnd, null, null, RDW_INVALIDATE_ | RDW_UPDATENOW_ | RDW_NOERASE_);
            }
            return 0;
        case WM_DPICHANGED_:
            scale = HIWORD(wp) / 96.0f;
            gMeasureScale = scale;
            invalidate();
            return 0;
        case WM_MOUSEMOVE:
            app.pointer(mouseMove(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale, buttonHeld));
            invalidate();
            return 0;
        case WM_LBUTTONDOWN:
            SetCapture(hwnd);
            buttonHeld = true;
            app.pointer(mouseDown(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale));
            invalidate();
            pacer.setActive(app.hasActiveAnimations());
            return 0;
        case WM_LBUTTONUP:
            ReleaseCapture();
            buttonHeld = false;
            app.pointer(mouseUp(cast(short) LOWORD(lp) / scale, cast(short) HIWORD(lp) / scale));
            invalidate();
            pacer.setActive(app.hasActiveAnimations());
            return 0;
        case WM_XBUTTONUP_:
            {
                const xb = HIWORD(wp);
                if (xb == XBUTTON1_ && onNavBack !is null)
                    onNavBack();
                else if (xb == XBUTTON2_ && onNavForward !is null)
                    onNavForward();
                invalidate();
            }
            return 1;
        case WM_MOUSEWHEEL:
            {
                const ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
                const delta = cast(short) HIWORD(wp);
                if (ctrl)
                {
                    if (delta > 0) app.dew.zoomIn();
                    else if (delta < 0) app.dew.zoomOut();
                    app.requestRebuild();
                    invalidate();
                    return 0;
                }
                POINT pt = POINT(cast(short) LOWORD(lp), cast(short) HIWORD(lp));
                ScreenToClient(hwnd, &pt);
                if (app.wheel(wheelEvent(pt.x / scale, pt.y / scale, 0, delta / 120.0f)))
                {
                    invalidate();
                    pacer.setActive(app.hasActiveAnimations());
                }
            }
            return 0;
        case WM_KEYDOWN:
            {
                const ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
                const shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
                const alt = (GetKeyState(VK_MENU) & 0x8000) != 0;
                if (wp == VK_F12)
                {
                    app.inspectorEnabled = !app.inspectorEnabled;
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == 'S' || wp == 's') && onSaveShortcut !is null)
                {
                    onSaveShortcut();
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == 'Z' || wp == 'z') && onUndoShortcut !is null)
                {
                    onUndoShortcut();
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == 'Y' || wp == 'y') && onRedoShortcut !is null)
                {
                    onRedoShortcut();
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == 0xBB /* VK_OEM_PLUS */ || wp == VK_ADD))
                {
                    app.dew.zoomIn();
                    app.requestRebuild();
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == 0xBD /* VK_OEM_MINUS */ || wp == VK_SUBTRACT))
                {
                    app.dew.zoomOut();
                    app.requestRebuild();
                    invalidate();
                    return 0;
                }
                if (ctrl && (wp == '0' || wp == VK_NUMPAD0))
                {
                    app.dew.resetZoom();
                    app.requestRebuild();
                    invalidate();
                    return 0;
                }
                if (alt && wp == VK_LEFT && onNavBack !is null)
                {
                    onNavBack();
                    invalidate();
                    return 0;
                }
                if (alt && wp == VK_RIGHT && onNavForward !is null)
                {
                    onNavForward();
                    invalidate();
                    return 0;
                }
                string name;
                switch (wp)
                {
                case VK_BACK: name = "Backspace"; break;
                case VK_DELETE: name = "Delete"; break;
                case VK_RETURN: name = "Enter"; break;
                case VK_TAB: name = "Tab"; break;
                case VK_ESCAPE: name = "Escape"; break;
                case VK_LEFT: name = "Left"; break;
                case VK_RIGHT: name = "Right"; break;
                case VK_UP: name = "Up"; break;
                case VK_DOWN: name = "Down"; break;
                case VK_HOME: name = "Home"; break;
                case VK_END: name = "End"; break;
                default: break;
                }
                if (name.length)
                {
                    KeyEvent ev;
                    ev.key = name;
                    ev.phase = KeyPhase.Down;
                    ev.ctrl = ctrl;
                    ev.shift = shift;
                    ev.alt = alt;
                    app.key(ev);
                    invalidate();
                    return 0;
                }
            }
            break;
        case WM_CHAR:
            {
                if ((GetKeyState(VK_CONTROL) & 0x8000) != 0)
                    return 0;
                const wc = cast(wchar) wp;
                if (wc < 32 || wc == 127)
                    return 0;
                app.textInput(textInput(to!string(cast(dchar) wc)));
                invalidate();
            }
            return 0;
        case WM_APP_POST:
            void delegate() @trusted[] batch;
            synchronized (this)
            {
                batch = postQueue;
                postQueue = null;
            }
            foreach (fn; batch)
            {
                try fn();
                catch (Exception) {}
            }
            invalidate();
            pacer.setActive(app.hasActiveAnimations());
            return 0;
        case WM_DESTROY:
            pacer.stop();
            if (gdi !is null) { gdi.shutdown(); gdi = null; }
            gHosts.remove(hwnd);
            PostQuitMessage(0);
            return 0;
        default:
            break;
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
}

/// Render an offscreen PNG screenshot via `GdiDibBackend` (for `--dump-shots`).
bool renderOffscreenPng(ref DuiApp app, uint w, uint h, string outPath) @trusted
{
    initGdiMeasure();
    gMeasureScale = 1.0f;
    auto dib = new GdiDibBackend();
    scope (exit) dib.shutdown();
    auto prev = app.dew.backend;
    app.dew.backend = dib;
    scope (exit) app.dew.backend = prev;
    app.dew.setContentScale(ScaleFactor.uniform(1.0f));
    app.dew.resize(w, h);
    app.requestRebuild();
    app.frame(0);
    return dib.writePng(outPath);
}

private extern (Windows) LRESULT demoWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
{
    try
    {
        if (auto p = hwnd in gHosts)
            return (*p).handle(msg, wp, lp);
    }
    catch (Throwable)
    {
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}
