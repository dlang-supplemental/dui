/// Canonical default UI font loading and resolution for DUI applications (open-source Google Sans, SIL OFL 1.1).
module dui.window.font_defaults;

import dew.backend.font : registerUiFontFamily, setDefaultUiFontFamily;
import dew.backend.win32_text : registerWin32SmoothFontFile;
import dui.theme : defaultDuiFontFallbacks, defaultDuiFontFamily;
import dui.window.demo_registry : duiDemoSharedFontsDir;
import std.file : exists, getcwd, read, thisExePath;
import std.path : buildPath, dirName;

version (Windows)
{
    import core.sys.windows.windows : CreateFontW, DEFAULT_CHARSET,
        DEFAULT_PITCH, DeleteObject, DWORD, FF_SWISS, FW_NORMAL, GetDC, GetTextFaceW, HDC,
        LPCWSTR, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, PVOID, ReleaseDC, SelectObject;
    import std.utf : toUTF16z;

    private enum int CLEARTYPE_NATURAL_QUALITY_ = 6;
    private enum DWORD FR_PRIVATE_ = 0x10;
    private extern (Windows) nothrow @nogc int AddFontResourceExW(LPCWSTR, DWORD, PVOID);

    private bool faceMatches(const(wchar)[] buf, wstring target) @safe @nogc pure nothrow
    {
        foreach (i, wc; target)
        {
            if (i >= buf.length || buf[i] != wc)
                return false;
        }
        return target.length < buf.length && buf[target.length] == 0;
    }

    private bool fontExistsOnSystem(HDC dc, wstring faceW) @trusted @nogc nothrow
    {
        auto f = CreateFontW(-16, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_NATURAL_QUALITY_,
            DEFAULT_PITCH | FF_SWISS, faceW.ptr);
        if (f is null)
            return false;
        auto old = SelectObject(dc, f);
        wchar[64] faceBuf = 0;
        GetTextFaceW(dc, cast(int) faceBuf.length, faceBuf.ptr);
        SelectObject(dc, old);
        DeleteObject(f);
        return faceMatches(faceBuf[], faceW);
    }
}

private __gshared bool[string] gLoadedFontPaths;
private __gshared bool gPrimaryFontLoaded;
private __gshared string gResolvedDefaultFont;

/// Load bundled open-source Google Sans (`GoogleSans.ttf`, `GoogleSans-Italic.ttf`) into GDI,
/// GDI+ (`dew.backend.win32_text`), and `dew.backend.font`. Safe and idempotent to call repeatedly.
/// Returns `true` when `GoogleSans.ttf` has been registered.
bool loadDuiDefaultFonts(const(string)[] extraDirs = null) @trusted nothrow
{
    try
    {
        string[] searchDirs;
        foreach (d; extraDirs)
        {
            if (d.length)
                searchDirs ~= d;
        }

        const exeDir = dirName(thisExePath());
        const cwd = getcwd();
        searchDirs ~= [
            buildPath(exeDir, "assets", "fonts"),
            buildPath(exeDir, "fonts"),
            exeDir,
            buildPath(exeDir, "..", "assets", "fonts"),
            buildPath(cwd, "assets", "fonts"),
            buildPath(cwd, "..", "assets", "fonts"),
        ];
        const sharedFonts = duiDemoSharedFontsDir();
        if (sharedFonts.length)
            searchDirs ~= sharedFonts;

        bool loadedAny = false;
        foreach (base; searchDirs)
        {
            foreach (fname; ["GoogleSans.ttf", "GoogleSans-Italic.ttf"])
            {
                const p = buildPath(base, fname);
                if (p in gLoadedFontPaths)
                {
                    if (fname == "GoogleSans.ttf")
                        gPrimaryFontLoaded = true;
                    continue;
                }
                if (!exists(p))
                    continue;

                version (Windows)
                {
                    AddFontResourceExW(p.toUTF16z, FR_PRIVATE_, null);
                    registerWin32SmoothFontFile(p);
                }

                if (fname == "GoogleSans.ttf")
                {
                    auto bytes = cast(const(ubyte)[]) read(p);
                    if (bytes.length)
                    {
                        registerUiFontFamily(defaultDuiFontFamily, bytes);
                        setDefaultUiFontFamily(defaultDuiFontFamily);
                    }
                    gPrimaryFontLoaded = true;
                }

                gLoadedFontPaths[p] = true;
                loadedAny = true;
            }
        }

        if (loadedAny)
            gResolvedDefaultFont = null;
        return gPrimaryFontLoaded;
    }
    catch (Exception)
    {
        return gPrimaryFontLoaded;
    }
}

/// Return the resolved default UI font family name (`"Google Sans"` when available,
/// falling back cleanly through `defaultDuiFontFallbacks` on Windows).
string resolveDuiDefaultFontFamily() @trusted @nogc nothrow
{
    if (gResolvedDefaultFont.length)
        return gResolvedDefaultFont;

    version (Windows)
    {
        auto dc = GetDC(null);
        if (dc !is null)
        {
            scope (exit)
                ReleaseDC(null, dc);
            foreach (fam; defaultDuiFontFallbacks)
            {
                if (fam == "Google Sans" && fontExistsOnSystem(dc, "Google Sans"w))
                {
                    gResolvedDefaultFont = fam;
                    return gResolvedDefaultFont;
                }
                if (fam == "Segoe UI Variable Text" && fontExistsOnSystem(dc, "Segoe UI Variable Text"w))
                {
                    gResolvedDefaultFont = fam;
                    return gResolvedDefaultFont;
                }
                if (fam == "Segoe UI" && fontExistsOnSystem(dc, "Segoe UI"w))
                {
                    gResolvedDefaultFont = fam;
                    return gResolvedDefaultFont;
                }
            }
        }
        gResolvedDefaultFont = "Segoe UI";
        return gResolvedDefaultFont;
    }
    else
    {
        gResolvedDefaultFont = defaultDuiFontFamily;
        return gResolvedDefaultFont;
    }
}

unittest
{
    assert(defaultDuiFontFamily == "Google Sans");
    assert(loadDuiDefaultFonts(["assets/fonts"]));
    version (Windows)
    {
        assert(resolveDuiDefaultFontFamily() == "Google Sans");
    }
}
