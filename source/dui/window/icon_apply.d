/// Live native window icon & Start Menu shortcut icon updater (Windows COM, zero console flash).
module dui.window.icon_apply;

version (Windows)
{
    import core.sys.windows.windows;
    import std.algorithm : canFind;
    import std.file : dirEntries, exists, isDir, SpanMode;
    import std.path : baseName, buildPath;
    import std.process : environment;
    import std.string : toLower;
    import std.utf : toUTF16z;

    private enum UINT IMAGE_ICON_ = 1;
    private enum UINT LR_LOADFROMFILE_ = 0x0010;
    private enum UINT WM_SETICON_ = 0x0080;
    private enum WPARAM ICON_SMALL_ = 0;
    private enum WPARAM ICON_BIG_ = 1;
    private enum LONG SHCNE_ASSOCCHANGED_ = 0x08000000;
    private enum UINT SHCNF_IDLIST_ = 0x0000;
    private enum DWORD CLSCTX_INPROC_SERVER_ = 1;
    private enum DWORD STGM_READ_ = 0;
    private enum DWORD STGM_READWRITE_ = 2;

    pragma(lib, "user32");
    pragma(lib, "ole32");
    pragma(lib, "shell32");

    private struct GUID_
    {
        uint Data1;
        ushort Data2;
        ushort Data3;
        ubyte[8] Data4;
    }

    // CLSID_ShellLink: {00021401-0000-0000-C000-000000000046}
    private static immutable GUID_ CLSID_ShellLink_ = GUID_(0x00021401, 0x0000, 0x0000,
        [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]);
    // IID_IShellLinkW: {000214F9-0000-0000-C000-000000000046}
    private static immutable GUID_ IID_IShellLinkW_ = GUID_(0x000214F9, 0x0000, 0x0000,
        [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]);
    // IID_IPersistFile: {0000010B-0000-0000-C000-000000000046}
    private static immutable GUID_ IID_IPersistFile_ = GUID_(0x0000010B, 0x0000, 0x0000,
        [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]);

    private extern (Windows) nothrow @nogc
    {
        HRESULT CoInitializeEx(void*, DWORD);
        void CoUninitialize();
        HRESULT CoCreateInstance(const(GUID_)*, void*, DWORD, const(GUID_)*, void**);
        void SHChangeNotify(LONG, UINT, const(void)*, const(void)*);
    }

    private extern (Windows) interface IUnknown_
    {
        HRESULT QueryInterface(const(GUID_)* riid, void** ppv);
        ULONG AddRef();
        ULONG Release();
    }

    // Minimal vtable-matched IPersistFile (inherits IUnknown -> IPersist -> IPersistFile)
    private extern (Windows) interface IPersistFile_ : IUnknown_
    {
        HRESULT GetClassID(GUID_* pClassID);
        HRESULT IsDirty();
        HRESULT Load(LPCWSTR pszFileName, DWORD dwMode);
        HRESULT Save(LPCWSTR pszFileName, BOOL fRemember);
        HRESULT SaveCompleted(LPCWSTR pszFileName);
        HRESULT GetCurFile(LPWSTR* ppszFileName);
    }

    // Minimal vtable-matched IShellLinkW
    private extern (Windows) interface IShellLinkW_ : IUnknown_
    {
        HRESULT GetPath(LPWSTR pszFile, int cch, void* pfd, DWORD fFlags);
        HRESULT GetIDList(void** ppidl);
        HRESULT SetIDList(const(void)* pidl);
        HRESULT GetDescription(LPWSTR pszName, int cch);
        HRESULT SetDescription(LPCWSTR pszName);
        HRESULT GetWorkingDirectory(LPWSTR pszDir, int cch);
        HRESULT SetWorkingDirectory(LPCWSTR pszDir);
        HRESULT GetArguments(LPWSTR pszArgs, int cch);
        HRESULT SetArguments(LPCWSTR pszArgs);
        HRESULT GetHotkey(ushort* pwHotkey);
        HRESULT SetHotkey(ushort wHotkey);
        HRESULT GetShowCmd(int* piShowCmd);
        HRESULT SetShowCmd(int iShowCmd);
        HRESULT GetIconLocation(LPWSTR pszIconPath, int cch, int* piIcon);
        HRESULT SetIconLocation(LPCWSTR pszIconPath, int iIcon);
        HRESULT SetRelativePath(LPCWSTR pszPathRel, DWORD dwReserved);
        HRESULT Resolve(HWND hwnd, DWORD fFlags);
        HRESULT SetPath(LPCWSTR pszFile);
    }

    /// Immediately replace a running Win32 window's titlebar (`ICON_SMALL`) and taskbar (`ICON_BIG`) icon.
    bool applyWindowIconFromIco(void* hwndPtr, string icoPath) @trusted nothrow
    {
        auto hwnd = cast(HWND) hwndPtr;
        if (hwnd is null || !icoPath.length)
            return false;
        try
        {
            if (!exists(icoPath))
                return false;
            auto wPath = icoPath.toUTF16z;
            auto bigIcon = cast(HICON) LoadImageW(null, wPath, IMAGE_ICON_, 32, 32, LR_LOADFROMFILE_);
            auto smallIcon = cast(HICON) LoadImageW(null, wPath, IMAGE_ICON_, 16, 16, LR_LOADFROMFILE_);
            if (bigIcon is null && smallIcon is null)
                return false;
            if (bigIcon !is null)
                SendMessageW(hwnd, WM_SETICON_, ICON_BIG_, cast(LPARAM) bigIcon);
            if (smallIcon !is null)
                SendMessageW(hwnd, WM_SETICON_, ICON_SMALL_, cast(LPARAM) smallIcon);
            return true;
        }
        catch (Exception)
        {
            return false;
        }
    }

    /// Update `IconLocation` on matching Start Menu & Desktop `.lnk` shortcuts via COM and notify shell cache.
    bool updateStartMenuShortcutIcons(const(string)[] shortcutLinkNames, string icoPath, int iconIndex = 0) @trusted
    {
        if (!shortcutLinkNames.length || !icoPath.length || !exists(icoPath))
            return false;

        string[] targetsLower;
        targetsLower.length = shortcutLinkNames.length;
        foreach (i, nm; shortcutLinkNames)
            targetsLower[i] = nm.toLower;

        string[] searchRoots;
        const appData = environment.get("APPDATA", "");
        if (appData.length)
            searchRoots ~= buildPath(appData, "Microsoft", "Windows", "Start Menu", "Programs");
        const userProf = environment.get("USERPROFILE", "");
        if (userProf.length)
            searchRoots ~= buildPath(userProf, "Desktop");

        string[] matchedLinks;
        foreach (root; searchRoots)
        {
            if (!exists(root) || !isDir(root))
                continue;
            try
            {
                foreach (de; dirEntries(root, "*.lnk", SpanMode.depth))
                {
                    if (!de.isFile)
                        continue;
                    const bn = baseName(de.name).toLower;
                    if (targetsLower.canFind(bn))
                        matchedLinks ~= de.name;
                }
            }
            catch (Exception)
            {
            }
        }
        if (!matchedLinks.length)
            return false;

        const hrInit = CoInitializeEx(null, 2 /* COINIT_APARTMENTTHREADED */);
        const bool needUninit = (hrInit == 0 || hrInit == 1);
        scope (exit)
        {
            if (needUninit)
                CoUninitialize();
        }

        size_t updated = 0;
        auto wIco = icoPath.toUTF16z;
        foreach (lnkPath; matchedLinks)
        {
            void* slRaw = null;
            if (CoCreateInstance(&CLSID_ShellLink_, null, CLSCTX_INPROC_SERVER_, &IID_IShellLinkW_, &slRaw) != 0
                || slRaw is null)
                continue;
            auto sl = cast(IShellLinkW_) slRaw;
            scope (exit)
                sl.Release();

            void* pfRaw = null;
            if (sl.QueryInterface(&IID_IPersistFile_, &pfRaw) != 0 || pfRaw is null)
                continue;
            auto pf = cast(IPersistFile_) pfRaw;
            scope (exit)
                pf.Release();

            auto wLnk = lnkPath.toUTF16z;
            if (pf.Load(wLnk, STGM_READWRITE_) != 0)
            {
                if (pf.Load(wLnk, STGM_READ_) != 0)
                    continue;
            }
            if (sl.SetIconLocation(wIco, iconIndex) == 0 && pf.Save(wLnk, TRUE) == 0)
                updated++;
        }
        if (updated > 0)
        {
            SHChangeNotify(SHCNE_ASSOCCHANGED_, SHCNF_IDLIST_, null, null);
            return true;
        }
        return false;
    }
}
else
{
    bool applyWindowIconFromIco(void*, string) @safe @nogc nothrow { return false; }
    bool updateStartMenuShortcutIcons(const(string)[], string, int = 0) @safe @nogc nothrow { return false; }
}
