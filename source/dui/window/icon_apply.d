/// Live native window icon & Windows shortcut icon updater (real COM vtables, DPI-aware, zero console flash).
module dui.window.icon_apply;

/// Summary of a shortcut + uninstall-entry icon refresh across Windows shell locations.
struct ShortcutIconUpdateResult
{
    size_t matched;
    size_t updated;
    size_t startMenuUpdated;
    size_t desktopUpdated;
    size_t taskbarPinnedUpdated;
    bool uninstallIconUpdated;
    string[] updatedPaths;
    string error;
}

version (Windows)
{
    import core.sync.mutex : Mutex;
    import core.sys.windows.basetyps : GUID;
    import core.sys.windows.objbase : CoCreateInstance, CoInitializeEx,
        CoTaskMemAlloc, CoTaskMemFree, CoUninitialize;
    import core.sys.windows.objidl : IPersistFile;
    import core.sys.windows.shlobj : IShellLinkW, SHChangeNotify;
    import core.sys.windows.unknwn : IUnknown;
    import core.sys.windows.windows : BOOL, DestroyIcon, DrawMenuBar, DWORD,
        GetLastError, GetModuleHandleW, GetProcAddress, GetSystemMetrics,
        HICON, HKEY, HMODULE, HRESULT, HWND, KEY_SET_VALUE, LPARAM, LoadImageW,
        LoadLibraryW, LONG, LPCWSTR, LPWSTR, LRESULT, PVOID, SendMessageW,
        SetWindowPos, SWP_FRAMECHANGED, SWP_NOACTIVATE, SWP_NOMOVE,
        SWP_NOZORDER, SWP_NOSIZE, UINT, WPARAM;
    import core.sys.windows.winreg : HKEY_CURRENT_USER, REG_SZ, RegCloseKey,
        RegOpenKeyExW, RegSetValueExW;
    import std.algorithm : canFind;
    import std.file : dirEntries, exists, isDir, SpanMode;
    import std.path : absolutePath, baseName, buildNormalizedPath, buildPath, dirName;
    import std.process : environment;
    import std.string : toLower;
    import std.utf : toUTF16, toUTF16z;

    pragma(lib, "user32");
    pragma(lib, "ole32");
    pragma(lib, "shell32");
    pragma(lib, "advapi32");

    private enum UINT IMAGE_ICON_ = 1;
    private enum UINT LR_LOADFROMFILE_ = 0x0010;
    private enum UINT WM_GETICON_ = 0x007F;
    private enum UINT WM_SETICON_ = 0x0080;
    private enum WPARAM ICON_SMALL_ = 0;
    private enum WPARAM ICON_BIG_ = 1;
    private enum WPARAM ICON_SMALL2_ = 2;
    private enum int GCLP_HICON_ = -14;
    private enum int GCLP_HICONSM_ = -34;
    private enum int SM_CXICON_ = 11;
    private enum int SM_CYICON_ = 12;
    private enum int SM_CXSMICON_ = 49;
    private enum int SM_CYSMICON_ = 50;
    private enum LONG SHCNE_UPDATEDIR_ = 0x00001000;
    private enum LONG SHCNE_UPDATEITEM_ = 0x00002000;
    private enum LONG SHCNE_ASSOCCHANGED_ = 0x08000000;
    private enum UINT SHCNF_IDLIST_ = 0x0000;
    private enum UINT SHCNF_PATHW_ = 0x0005;
    private enum UINT SHCNF_FLUSHNOWAIT_ = 0x2000;
    private enum DWORD CLSCTX_INPROC_SERVER_ = 1;
    private enum DWORD COINIT_APARTMENTTHREADED_ = 2;
    private enum DWORD STGM_READ_ = 0;
    private enum DWORD STGM_READWRITE_ = 2;
    private enum HRESULT S_OK_ = 0;
    private enum HRESULT S_FALSE_ = 1;
    private enum HRESULT RPC_E_CHANGED_MODE_ = cast(HRESULT) 0x80010106;
    private enum ushort VT_LPWSTR_ = 31;

    static if (size_t.sizeof == 8)
    {
        extern (Windows) private size_t SetClassLongPtrW(HWND, int, ptrdiff_t) nothrow @nogc;
    }
    else
    {
        extern (Windows) private uint SetClassLongW(HWND, int, int) nothrow @nogc;
    }

    // CLSID_ShellLink: {00021401-0000-0000-C000-000000000046}
    private static immutable GUID CLSID_ShellLink_ = GUID(0x00021401, 0x0000, 0x0000,
        [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]);
    // IID_IShellLinkW: {000214F9-0000-0000-C000-000000000046}
    private static immutable GUID IID_IShellLinkW_ = GUID(0x000214F9, 0x0000, 0x0000,
        [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]);
    // IID_IPersistFile: {0000010B-0000-0000-C000-000000000046}
    private static immutable GUID IID_IPersistFile_ = GUID(0x0000010B, 0x0000, 0x0000,
        [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]);
    // IID_IPropertyStore: {886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99}
    private static immutable GUID IID_IPropertyStore_ = GUID(0x886D8EEB, 0x8CF2, 0x4446,
        [0x8D, 0x02, 0xCD, 0xBA, 0x1D, 0xBD, 0xCF, 0x99]);

    private struct PROPERTYKEY_
    {
        GUID fmtid;
        DWORD pid;
    }

    // PKEY_AppUserModel_RelaunchIconResource: {9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3}, pid 3
    private static immutable PROPERTYKEY_ PKEY_AppUserModel_RelaunchIconResource_ = PROPERTYKEY_(
        GUID(0x9F4C2855, 0x9F79, 0x4B39, [0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3]),
        3
    );

    private struct PROPVARIANT_
    {
        ushort vt;
        ushort wReserved1;
        ushort wReserved2;
        ushort wReserved3;
        union
        {
            LPWSTR pwszVal;
            static if (size_t.sizeof == 8)
                ulong[2] pad;
            else
                ulong pad;
        }
    }
    static assert(PROPVARIANT_.sizeof == (size_t.sizeof == 8 ? 24 : 16));

    // Must inherit core.sys.windows.unknwn.IUnknown so D emits a true COM vtable (slot 0 = QueryInterface).
    private extern (Windows) interface IPropertyStore_ : IUnknown
    {
        HRESULT GetCount(DWORD* cProps);
        HRESULT GetAt(DWORD iProp, PROPERTYKEY_* pkey);
        HRESULT GetValue(const(PROPERTYKEY_)* key, PROPVARIANT_* pv);
        HRESULT SetValue(const(PROPERTYKEY_)* key, const(PROPVARIANT_)* propvar);
        HRESULT Commit();
    }

    private alias SHGetPropertyStoreForWindowFn = extern (Windows) HRESULT function(
        HWND hwnd, const(GUID)* riid, void** ppv) nothrow @nogc;
    private alias PropVariantClearFn = extern (Windows) HRESULT function(
        PROPVARIANT_* pvar) nothrow @nogc;
    private alias GetDpiForWindowFn = extern (Windows) UINT function(HWND hwnd) nothrow @nogc;
    private alias GetSystemMetricsForDpiFn = extern (Windows) int function(int nIndex, UINT dpi) nothrow @nogc;

    private struct OwnedIconPair
    {
        HICON bigIcon;
        HICON smallIcon;
    }

    private __gshared Mutex gIconMutex;
    private __gshared OwnedIconPair[size_t] gOwnedWindowIcons;

    shared static this()
    {
        gIconMutex = new Mutex();
    }

    private void* loadProc(const(wchar)* modName, const(char)* procName) @trusted nothrow @nogc
    {
        HMODULE mod = GetModuleHandleW(modName);
        if (mod is null)
            mod = LoadLibraryW(modName);
        if (mod is null)
            return null;
        return GetProcAddress(mod, procName);
    }

    private string normalizeIcoPath(string icoPath) @trusted
    {
        if (!icoPath.length)
            return "";
        return buildNormalizedPath(absolutePath(icoPath));
    }

    private void queryIconMetrics(HWND hwnd, out int bigW, out int bigH, out int smallW, out int smallH) @trusted nothrow @nogc
    {
        auto fnDpi = cast(GetDpiForWindowFn) loadProc("user32.dll"w.ptr, "GetDpiForWindow");
        auto fnSmDpi = cast(GetSystemMetricsForDpiFn) loadProc("user32.dll"w.ptr, "GetSystemMetricsForDpi");
        if (fnDpi !is null && fnSmDpi !is null)
        {
            const UINT dpi = fnDpi(hwnd);
            if (dpi > 0)
            {
                bigW = fnSmDpi(SM_CXICON_, dpi);
                bigH = fnSmDpi(SM_CYICON_, dpi);
                smallW = fnSmDpi(SM_CXSMICON_, dpi);
                smallH = fnSmDpi(SM_CYSMICON_, dpi);
                if (bigW > 0 && bigH > 0 && smallW > 0 && smallH > 0)
                    return;
            }
        }
        bigW = GetSystemMetrics(SM_CXICON_);
        bigH = GetSystemMetrics(SM_CYICON_);
        smallW = GetSystemMetrics(SM_CXSMICON_);
        smallH = GetSystemMetrics(SM_CYSMICON_);
        if (bigW <= 0) bigW = 32;
        if (bigH <= 0) bigH = 32;
        if (smallW <= 0) smallW = 16;
        if (smallH <= 0) smallH = 16;
    }

    private void setWindowRelaunchIconResource(HWND hwnd, string absIcoPath) @trusted nothrow
    {
        auto fnPropStore = cast(SHGetPropertyStoreForWindowFn) loadProc(
            "shell32.dll"w.ptr, "SHGetPropertyStoreForWindow");
        auto fnPvClear = cast(PropVariantClearFn) loadProc(
            "ole32.dll"w.ptr, "PropVariantClear");
        if (fnPropStore is null)
            return;

        try
        {
            void* storeRaw = null;
            if (fnPropStore(hwnd, &IID_IPropertyStore_, &storeRaw) != S_OK_ || storeRaw is null)
                return;
            auto store = cast(IPropertyStore_) storeRaw;
            scope (exit)
                store.Release();

            const wResource = toUTF16(absIcoPath ~ ",0");
            const size_t bytes = (wResource.length + 1) * wchar.sizeof;
            auto buf = cast(wchar*) CoTaskMemAlloc(bytes);
            if (buf is null)
                return;
            buf[0 .. wResource.length] = wResource[];
            buf[wResource.length] = 0;

            PROPVARIANT_ pv;
            pv.vt = VT_LPWSTR_;
            pv.pwszVal = buf;
            scope (exit)
            {
                if (fnPvClear !is null)
                    fnPvClear(&pv);
                else if (pv.pwszVal !is null)
                    CoTaskMemFree(pv.pwszVal);
            }

            if (store.SetValue(&PKEY_AppUserModel_RelaunchIconResource_, &pv) == S_OK_)
                store.Commit();
        }
        catch (Exception)
        {
        }
    }

    /// Immediately replace a running Win32 window's titlebar, taskbar, Alt+Tab, and class icon
    /// with DPI-matched frames from `icoPath`, and update `PKEY_AppUserModel_RelaunchIconResource`.
    bool applyWindowIconFromIco(void* hwndPtr, string icoPath) @trusted nothrow
    {
        auto hwnd = cast(HWND) hwndPtr;
        if (hwnd is null || !icoPath.length)
            return false;
        try
        {
            const absIco = normalizeIcoPath(icoPath);
            if (!absIco.length || !exists(absIco))
                return false;

            int bigW, bigH, smallW, smallH;
            queryIconMetrics(hwnd, bigW, bigH, smallW, smallH);

            auto wPath = absIco.toUTF16z;
            auto bigIcon = cast(HICON) LoadImageW(null, wPath, IMAGE_ICON_, bigW, bigH, LR_LOADFROMFILE_);
            auto smallIcon = cast(HICON) LoadImageW(null, wPath, IMAGE_ICON_, smallW, smallH, LR_LOADFROMFILE_);
            if (bigIcon is null && smallIcon is null)
                return false;

            if (bigIcon !is null)
            {
                SendMessageW(hwnd, WM_SETICON_, ICON_BIG_, cast(LPARAM) bigIcon);
                static if (size_t.sizeof == 8)
                    SetClassLongPtrW(hwnd, GCLP_HICON_, cast(ptrdiff_t) bigIcon);
                else
                    SetClassLongW(hwnd, GCLP_HICON_, cast(int) bigIcon);
            }
            if (smallIcon !is null)
            {
                SendMessageW(hwnd, WM_SETICON_, ICON_SMALL_, cast(LPARAM) smallIcon);
                SendMessageW(hwnd, WM_SETICON_, ICON_SMALL2_, cast(LPARAM) smallIcon);
                static if (size_t.sizeof == 8)
                    SetClassLongPtrW(hwnd, GCLP_HICONSM_, cast(ptrdiff_t) smallIcon);
                else
                    SetClassLongW(hwnd, GCLP_HICONSM_, cast(int) smallIcon);
            }

            // Destroy previously owned handles only after both window and class slots point at the new ones.
            OwnedIconPair prev;
            if (gIconMutex !is null)
            {
                synchronized (gIconMutex)
                {
                    const key = cast(size_t) hwnd;
                    if (auto p = key in gOwnedWindowIcons)
                        prev = *p;
                    gOwnedWindowIcons[key] = OwnedIconPair(bigIcon, smallIcon);
                }
            }
            if (prev.bigIcon !is null && prev.bigIcon !is bigIcon)
                DestroyIcon(prev.bigIcon);
            if (prev.smallIcon !is null && prev.smallIcon !is smallIcon)
                DestroyIcon(prev.smallIcon);

            setWindowRelaunchIconResource(hwnd, absIco);
            SetWindowPos(hwnd, null, 0, 0, 0, 0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
            DrawMenuBar(hwnd);
            return true;
        }
        catch (Exception)
        {
            return false;
        }
    }

    /// Apply DPI-matched big/small icons from an embedded Win32 PE icon resource (`resourceId`),
    /// falling back to `fallbackIcoPath` when the resource is absent.
    bool applyWindowIconFromResource(void* hwndPtr, ushort resourceId = 1,
        string fallbackIcoPath = null) @trusted nothrow
    {
        auto hwnd = cast(HWND) hwndPtr;
        if (hwnd is null)
            return false;
        try
        {
            auto hInst = GetModuleHandleW(null);
            int bigW, bigH, smallW, smallH;
            queryIconMetrics(hwnd, bigW, bigH, smallW, smallH);

            auto resName = cast(LPCWSTR) cast(size_t) resourceId;
            auto bigIcon = cast(HICON) LoadImageW(hInst, resName, IMAGE_ICON_, bigW, bigH, 0);
            auto smallIcon = cast(HICON) LoadImageW(hInst, resName, IMAGE_ICON_, smallW, smallH, 0);
            if (bigIcon is null && smallIcon is null)
            {
                if (fallbackIcoPath.length)
                    return applyWindowIconFromIco(hwndPtr, fallbackIcoPath);
                return false;
            }

            if (bigIcon !is null)
            {
                SendMessageW(hwnd, WM_SETICON_, ICON_BIG_, cast(LPARAM) bigIcon);
                static if (size_t.sizeof == 8)
                    SetClassLongPtrW(hwnd, GCLP_HICON_, cast(ptrdiff_t) bigIcon);
                else
                    SetClassLongW(hwnd, GCLP_HICON_, cast(int) bigIcon);
            }
            if (smallIcon !is null)
            {
                SendMessageW(hwnd, WM_SETICON_, ICON_SMALL_, cast(LPARAM) smallIcon);
                SendMessageW(hwnd, WM_SETICON_, ICON_SMALL2_, cast(LPARAM) smallIcon);
                static if (size_t.sizeof == 8)
                    SetClassLongPtrW(hwnd, GCLP_HICONSM_, cast(ptrdiff_t) smallIcon);
                else
                    SetClassLongW(hwnd, GCLP_HICONSM_, cast(int) smallIcon);
            }

            OwnedIconPair prev;
            if (gIconMutex !is null)
            {
                synchronized (gIconMutex)
                {
                    const key = cast(size_t) hwnd;
                    if (auto p = key in gOwnedWindowIcons)
                        prev = *p;
                    gOwnedWindowIcons[key] = OwnedIconPair(bigIcon, smallIcon);
                }
            }
            if (prev.bigIcon !is null && prev.bigIcon !is bigIcon)
                DestroyIcon(prev.bigIcon);
            if (prev.smallIcon !is null && prev.smallIcon !is smallIcon)
                DestroyIcon(prev.smallIcon);

            if (fallbackIcoPath.length && exists(fallbackIcoPath))
                setWindowRelaunchIconResource(hwnd, normalizeIcoPath(fallbackIcoPath));
            SetWindowPos(hwnd, null, 0, 0, 0, 0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
            DrawMenuBar(hwnd);
            return true;
        }
        catch (Exception)
        {
            return false;
        }
    }

    private struct ComApartmentScope
    {
        bool needUninit;
        bool ok;

        static ComApartmentScope enter() @trusted nothrow
        {
            ComApartmentScope s;
            const hr = CoInitializeEx(null, COINIT_APARTMENTTHREADED_);
            if (hr == S_OK_ || hr == S_FALSE_)
            {
                s.needUninit = true;
                s.ok = true;
            }
            else if (hr == RPC_E_CHANGED_MODE_)
            {
                // Thread already initialized in MTA; COM calls remain valid, do not CoUninitialize.
                s.needUninit = false;
                s.ok = true;
            }
            return s;
        }

        ~this() @trusted nothrow
        {
            if (needUninit)
                CoUninitialize();
        }
    }

    /// Update `IconLocation` on a single `.lnk` shortcut file using true COM `IShellLinkW` + `IPersistFile`.
    bool updateShortcutFileIcon(string lnkPath, string icoPath, int iconIndex = 0) @trusted
    {
        if (!lnkPath.length || !icoPath.length || !exists(lnkPath))
            return false;
        const absIco = normalizeIcoPath(icoPath);
        if (!absIco.length || !exists(absIco))
            return false;

        auto comScope = ComApartmentScope.enter();
        if (!comScope.ok)
            return false;

        void* slRaw = null;
        if (CoCreateInstance(&CLSID_ShellLink_, null, CLSCTX_INPROC_SERVER_, &IID_IShellLinkW_, &slRaw) != S_OK_
            || slRaw is null)
            return false;
        auto sl = cast(IShellLinkW) slRaw;
        scope (exit)
            sl.Release();

        void* pfRaw = null;
        if (sl.QueryInterface(&IID_IPersistFile_, &pfRaw) != S_OK_ || pfRaw is null)
            return false;
        auto pf = cast(IPersistFile) pfRaw;
        scope (exit)
            pf.Release();

        auto wLnk = lnkPath.toUTF16z;
        if (pf.Load(wLnk, STGM_READWRITE_) != S_OK_)
        {
            if (pf.Load(wLnk, STGM_READ_) != S_OK_)
                return false;
        }
        auto wIco = absIco.toUTF16z;
        if (sl.SetIconLocation(wIco, iconIndex) != S_OK_)
            return false;
        if (pf.Save(wLnk, 1 /* TRUE */) != S_OK_)
            return false;
        return true;
    }

    private bool updateUninstallDisplayIcon(string uninstallDisplayName, string absIco, int iconIndex) @trusted
    {
        if (!uninstallDisplayName.length || !absIco.length)
            return false;
        import std.conv : to;

        const subKey = `Software\Microsoft\Windows\CurrentVersion\Uninstall\` ~ uninstallDisplayName;
        HKEY hKey = null;
        if (RegOpenKeyExW(HKEY_CURRENT_USER, subKey.toUTF16z, 0, KEY_SET_VALUE, &hKey) != 0 || hKey is null)
            return false;
        scope (exit)
            RegCloseKey(hKey);

        const valueStr = absIco ~ "," ~ to!string(iconIndex);
        const wVal = toUTF16(valueStr) ~ cast(wchar) 0;
        const rc = RegSetValueExW(hKey, "DisplayIcon"w.ptr, 0, REG_SZ,
            cast(const(ubyte)*) wVal.ptr, cast(DWORD)(wVal.length * wchar.sizeof));
        return rc == 0;
    }

    /// Update `IconLocation` on matching Start Menu, Desktop, and pinned Taskbar `.lnk` shortcuts,
    /// optionally refresh HKCU Uninstall `DisplayIcon`, and notify the Windows shell cache.
    ShortcutIconUpdateResult updateAppShortcutIcons(const(string)[] shortcutLinkNames,
        string icoPath, int iconIndex = 0, string uninstallDisplayName = null) @trusted
    {
        ShortcutIconUpdateResult res;
        if (!shortcutLinkNames.length || !icoPath.length)
        {
            res.error = "No shortcut names or icon path provided.";
            return res;
        }
        string absIco;
        try
            absIco = normalizeIcoPath(icoPath);
        catch (Exception e)
        {
            res.error = e.msg;
            return res;
        }
        if (!absIco.length || !exists(absIco))
        {
            res.error = "Icon file not found: " ~ icoPath;
            return res;
        }

        string[] targetsLower;
        targetsLower.length = shortcutLinkNames.length;
        foreach (i, nm; shortcutLinkNames)
            targetsLower[i] = nm.toLower;

        enum LocKind : ubyte { startMenu, desktop, taskbarPinned }
        struct SearchLoc
        {
            LocKind kind;
            string root;
        }
        SearchLoc[] searchRoots;
        const appData = environment.get("APPDATA", "");
        if (appData.length)
        {
            searchRoots ~= SearchLoc(LocKind.startMenu,
                buildPath(appData, "Microsoft", "Windows", "Start Menu", "Programs"));
            searchRoots ~= SearchLoc(LocKind.taskbarPinned,
                buildPath(appData, "Microsoft", "Internet Explorer", "Quick Launch", "User Pinned", "TaskBar"));
        }
        const userProf = environment.get("USERPROFILE", "");
        if (userProf.length)
            searchRoots ~= SearchLoc(LocKind.desktop, buildPath(userProf, "Desktop"));

        struct MatchedLink
        {
            LocKind kind;
            string path;
        }
        MatchedLink[] matchedLinks;
        foreach (loc; searchRoots)
        {
            if (!exists(loc.root) || !isDir(loc.root))
                continue;
            try
            {
                foreach (de; dirEntries(loc.root, "*.lnk", SpanMode.depth))
                {
                    if (!de.isFile)
                        continue;
                    const bn = baseName(de.name).toLower;
                    if (targetsLower.canFind(bn))
                        matchedLinks ~= MatchedLink(loc.kind, de.name);
                }
            }
            catch (Exception)
            {
            }
        }
        res.matched = matchedLinks.length;

        auto comScope = ComApartmentScope.enter();
        if (!comScope.ok && matchedLinks.length)
        {
            res.error = "COM initialization failed while updating shortcuts.";
            return res;
        }

        bool[string] notifiedDirs;
        foreach (lnk; matchedLinks)
        {
            if (!updateShortcutFileIcon(lnk.path, absIco, iconIndex))
                continue;
            res.updated++;
            res.updatedPaths ~= lnk.path;
            final switch (lnk.kind)
            {
            case LocKind.startMenu:
                res.startMenuUpdated++;
                break;
            case LocKind.desktop:
                res.desktopUpdated++;
                break;
            case LocKind.taskbarPinned:
                res.taskbarPinnedUpdated++;
                break;
            }
            auto wLnk = lnk.path.toUTF16z;
            SHChangeNotify(SHCNE_UPDATEITEM_, SHCNF_PATHW_ | SHCNF_FLUSHNOWAIT_, wLnk, null);
            const parentDir = dirName(lnk.path);
            if (parentDir.length && parentDir !in notifiedDirs)
            {
                notifiedDirs[parentDir] = true;
                auto wDir = parentDir.toUTF16z;
                SHChangeNotify(SHCNE_UPDATEDIR_, SHCNF_PATHW_ | SHCNF_FLUSHNOWAIT_, wDir, null);
            }
        }

        if (uninstallDisplayName.length)
            res.uninstallIconUpdated = updateUninstallDisplayIcon(uninstallDisplayName, absIco, iconIndex);

        if (res.updated > 0 || res.uninstallIconUpdated)
            SHChangeNotify(SHCNE_ASSOCCHANGED_, SHCNF_IDLIST_ | SHCNF_FLUSHNOWAIT_, null, null);
        return res;
    }

    /// Backward-compatible wrapper calling `updateAppShortcutIcons`.
    bool updateStartMenuShortcutIcons(const(string)[] shortcutLinkNames, string icoPath, int iconIndex = 0) @trusted
    {
        return updateAppShortcutIcons(shortcutLinkNames, icoPath, iconIndex, null).updated > 0;
    }

    unittest
    {
        import core.sys.windows.windows : CreateWindowExW, DefWindowProcW, DestroyWindow,
            GetModuleHandleW, RegisterClassExW, WNDCLASSEXW;
        import std.algorithm : endsWith;
        import std.file : mkdirRecurse, remove, rmdirRecurse, tempDir, write;
        import std.string : fromStringz;

        // Build a valid minimal 16x16 32-bit uncompressed ICO file (BGRA + 1bpp AND mask).
        static ubyte[] buildMinimalIco()
        {
            enum uint w = 16, h = 16;
            enum uint xorBytes = w * h * 4;
            enum uint andBytes = ((w + 31) / 32) * 4 * h;
            enum uint dibHeader = 40;
            enum uint imgSize = dibHeader + xorBytes + andBytes;
            enum uint dataOffset = 6 + 16;
            ubyte[] buf = new ubyte[dataOffset + imgSize];

            void putU16(size_t off, ushort v) { buf[off] = v & 0xFF; buf[off + 1] = (v >> 8) & 0xFF; }
            void putU32(size_t off, uint v) {
                buf[off] = v & 0xFF; buf[off + 1] = (v >> 8) & 0xFF;
                buf[off + 2] = (v >> 16) & 0xFF; buf[off + 3] = (v >> 24) & 0xFF;
            }

            // ICONDIR
            putU16(0, 0);
            putU16(2, 1); // type = icon
            putU16(4, 1); // 1 image
            // ICONDIRENTRY
            buf[6] = w;
            buf[7] = h;
            putU16(10, 1); // planes
            putU16(12, 32); // bpp
            putU32(14, imgSize);
            putU32(18, dataOffset);
            // BITMAPINFOHEADER
            putU32(dataOffset + 0, dibHeader);
            putU32(dataOffset + 4, w);
            putU32(dataOffset + 8, h * 2); // XOR + AND height
            putU16(dataOffset + 12, 1);
            putU16(dataOffset + 14, 32);
            putU32(dataOffset + 20, xorBytes + andBytes);
            // Fill opaque teal pixels
            foreach (i; 0 .. w * h)
            {
                const p = dataOffset + dibHeader + i * 4;
                buf[p + 0] = 0xA6; // B
                buf[p + 1] = 0xB8; // G
                buf[p + 2] = 0x14; // R
                buf[p + 3] = 0xFF; // A
            }
            return buf;
        }

        const tmp = buildPath(tempDir(), "dui-icon-apply-test");
        if (exists(tmp))
            rmdirRecurse(tmp);
        mkdirRecurse(tmp);
        scope (exit)
        {
            if (exists(tmp))
                rmdirRecurse(tmp);
        }

        const icoPath = buildPath(tmp, "test-icon.ico");
        write(icoPath, buildMinimalIco());
        const lnkPath = buildPath(tmp, "TestShortcut.lnk");

        // 1. Create a real .lnk via COM IShellLinkW + IPersistFile, update it, and reload to verify.
        {
            auto comScope = ComApartmentScope.enter();
            assert(comScope.ok);

            void* slRaw = null;
            assert(CoCreateInstance(&CLSID_ShellLink_, null, CLSCTX_INPROC_SERVER_, &IID_IShellLinkW_, &slRaw) == S_OK_);
            auto sl = cast(IShellLinkW) slRaw;
            scope (exit) sl.Release();
            void* pfRaw = null;
            assert(sl.QueryInterface(&IID_IPersistFile_, &pfRaw) == S_OK_);
            auto pf = cast(IPersistFile) pfRaw;
            scope (exit) pf.Release();
            assert(sl.SetPath(icoPath.toUTF16z) == S_OK_);
            assert(pf.Save(lnkPath.toUTF16z, 1) == S_OK_);
        }

        assert(updateShortcutFileIcon(lnkPath, icoPath, 0));

        {
            auto comScope = ComApartmentScope.enter();
            assert(comScope.ok);

            void* slRaw = null;
            assert(CoCreateInstance(&CLSID_ShellLink_, null, CLSCTX_INPROC_SERVER_, &IID_IShellLinkW_, &slRaw) == S_OK_);
            auto sl = cast(IShellLinkW) slRaw;
            scope (exit) sl.Release();
            void* pfRaw = null;
            assert(sl.QueryInterface(&IID_IPersistFile_, &pfRaw) == S_OK_);
            auto pf = cast(IPersistFile) pfRaw;
            scope (exit) pf.Release();
            assert(pf.Load(lnkPath.toUTF16z, STGM_READ_) == S_OK_);
            wchar[1024] got = 0;
            int gotIdx = -1;
            assert(sl.GetIconLocation(got.ptr, cast(int) got.length, &gotIdx) == S_OK_);
            import std.utf : toUTF8;
            size_t len = 0;
            while (len < got.length && got[len] != 0)
                len++;
            const gotPath = toUTF8(got[0 .. len]).toLower;
            assert(gotPath.endsWith("test-icon.ico"), "Unexpected IconLocation: " ~ gotPath);
            assert(gotIdx == 0);
        }

        // 2. Create a real hidden HWND and swap its icon twice, verifying WM_GETICON is non-null.
        auto hInst = GetModuleHandleW(null);
        const clsName = "DuiIconApplyTestWindow"w;
        WNDCLASSEXW wc;
        wc.cbSize = WNDCLASSEXW.sizeof;
        wc.lpfnWndProc = &DefWindowProcW;
        wc.hInstance = hInst;
        wc.lpszClassName = clsName.ptr;
        RegisterClassExW(&wc);
        auto hwnd = CreateWindowExW(0, clsName.ptr, "IconTest"w.ptr, 0, 0, 0, 64, 64, null, null, hInst, null);
        assert(hwnd !is null);
        scope (exit)
            DestroyWindow(hwnd);

        assert(applyWindowIconFromIco(hwnd, icoPath));
        assert(applyWindowIconFromIco(hwnd, icoPath));
        assert(SendMessageW(hwnd, WM_GETICON_, ICON_BIG_, 0) != 0);
        assert(SendMessageW(hwnd, WM_GETICON_, ICON_SMALL_, 0) != 0);
    }
}
else
{
    bool applyWindowIconFromIco(void*, string) @safe @nogc nothrow { return false; }
    bool applyWindowIconFromResource(void*, ushort = 1, string = null) @safe @nogc nothrow { return false; }
    bool updateShortcutFileIcon(string, string, int = 0) @safe @nogc nothrow { return false; }
    ShortcutIconUpdateResult updateAppShortcutIcons(const(string)[], string, int = 0, string = null) @safe nothrow
    {
        ShortcutIconUpdateResult r;
        return r;
    }
    bool updateStartMenuShortcutIcons(const(string)[], string, int = 0) @safe @nogc nothrow { return false; }
}
