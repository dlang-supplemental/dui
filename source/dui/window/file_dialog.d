/// Cross-platform native file and folder dialogs.
///
/// On Windows, uses the COM Common Item Dialog API (`CLSID_FileOpenDialog` /
/// `CLSID_FileSaveDialog` via `CoCreateInstance`) rather than legacy `GetOpenFileNameW` /
/// `GetSaveFileNameW` / `SHBrowseForFolderW`. This ensures modern Windows dialog UI and
/// lets shell-registered dialog interceptors (such as RustyFiles) intercept Open, Save,
/// and folder-picker (`FOS_PICKFOLDERS`) dialogs automatically.
module dui.window.file_dialog;

import std.string : strip;

/// One file-type filter entry (e.g. `FileDialogFilter("Video recordings", "*.mp4;*.mkv")`).
struct FileDialogFilter
{
    string label;
    string pattern;
}

/// Options shared across open, multi-open, save, and folder-picker dialogs.
struct FileDialogOptions
{
    void* ownerHwnd;
    string title;
    string initialDir;
    string defaultFileName;
    string defaultExtension;
    const(FileDialogFilter)[] filters;
    bool allowMultiSelect;
    bool pickFolders;
    bool forceFileSystem = true;
    bool fileMustExist = true;
    bool pathMustExist = true;
    bool overwritePrompt = true;
    bool noChangeDir = true;
}

/// Convert a legacy Win32 null-delimited filter string (`"Label\0*.ext\0All\0*.*\0\0"`)
/// into structured `FileDialogFilter` entries.
FileDialogFilter[] parseWin32FilterString(string filter) @safe pure
{
    FileDialogFilter[] result;
    size_t i = 0;
    while (i < filter.length)
    {
        if (filter[i] == '\0')
            break;
        size_t labelEnd = i;
        while (labelEnd < filter.length && filter[labelEnd] != '\0')
            labelEnd++;
        string label = filter[i .. labelEnd];
        if (labelEnd >= filter.length)
            break;
        size_t patStart = labelEnd + 1;
        size_t patEnd = patStart;
        while (patEnd < filter.length && filter[patEnd] != '\0')
            patEnd++;
        string pattern = filter[patStart .. patEnd];
        if (label.length && pattern.length)
            result ~= FileDialogFilter(label, pattern);
        i = patEnd + 1;
    }
    return result;
}

private string normalizeExt(string ext) @safe pure
{
    auto e = ext.strip;
    while (e.length && e[0] == '.')
        e = e[1 .. $];
    return e;
}

/// Open a single file via the native OS dialog. Returns `""` when cancelled or unavailable.
string openFileDialog(void* ownerHwnd, string title,
    const(FileDialogFilter)[] filters = null, string initialDir = null) @trusted
{
    FileDialogOptions opts;
    opts.ownerHwnd = ownerHwnd;
    opts.title = title;
    opts.filters = filters;
    opts.initialDir = initialDir;
    return openFileDialog(opts);
}

/// Open a single file or folder using `FileDialogOptions`. Returns `""` when cancelled.
string openFileDialog(in FileDialogOptions opts) @trusted
{
    FileDialogOptions single;
    single.ownerHwnd = cast(void*) opts.ownerHwnd;
    single.title = opts.title;
    single.initialDir = opts.initialDir;
    single.defaultFileName = opts.defaultFileName;
    single.defaultExtension = opts.defaultExtension;
    single.filters = opts.filters;
    single.allowMultiSelect = false;
    single.pickFolders = opts.pickFolders;
    single.forceFileSystem = opts.forceFileSystem;
    single.fileMustExist = opts.fileMustExist;
    single.pathMustExist = opts.pathMustExist;
    single.overwritePrompt = opts.overwritePrompt;
    single.noChangeDir = opts.noChangeDir;
    auto picked = openFilesDialog(single);
    return picked.length ? picked[0] : "";
}

/// Pick a filesystem folder using the native OS dialog (`FOS_PICKFOLDERS` on Windows).
/// Returns `""` when cancelled or unavailable.
string pickFolderDialog(void* ownerHwnd, string title = "Select Folder",
    string initialDir = null) @trusted
{
    FileDialogOptions opts;
    opts.ownerHwnd = ownerHwnd;
    opts.title = title;
    opts.initialDir = initialDir;
    opts.pickFolders = true;
    opts.fileMustExist = true;
    opts.pathMustExist = true;
    return openFileDialog(opts);
}

/// Open a Save dialog via the native OS dialog. Returns `""` when cancelled or unavailable.
string saveFileDialog(void* ownerHwnd, string title, string defaultFileName = null,
    const(FileDialogFilter)[] filters = null, string defaultExtension = null,
    string initialDir = null) @trusted
{
    FileDialogOptions opts;
    opts.ownerHwnd = ownerHwnd;
    opts.title = title;
    opts.defaultFileName = defaultFileName;
    opts.filters = filters;
    opts.defaultExtension = defaultExtension;
    opts.initialDir = initialDir;
    return saveFileDialog(opts);
}

version (Windows)
{
    import core.sys.windows.basetyps : GUID;
    import core.sys.windows.objbase : CoCreateInstance, CoInitializeEx, CoTaskMemFree, CoUninitialize;
    import core.sys.windows.unknwn : IUnknown;
    import core.sys.windows.windows : BOOL, DWORD, GetModuleHandleW, GetProcAddress,
        HMODULE, HRESULT, HWND, LoadLibraryW, LPCWSTR, LPWSTR, UINT;
    import std.file : exists, isDir;
    import std.utf : toUTF16z, toUTF8;

    pragma(lib, "ole32");
    pragma(lib, "shell32");

    private enum HRESULT S_OK_ = 0;
    private enum HRESULT S_FALSE_ = 1;
    private enum HRESULT RPC_E_CHANGED_MODE_ = cast(HRESULT) 0x80010106;
    private enum DWORD CLSCTX_INPROC_SERVER_ = 1;
    private enum DWORD COINIT_APARTMENTTHREADED_ = 0x2;
    private enum DWORD COINIT_DISABLE_OLE1DDE_ = 0x4;

    private enum DWORD FOS_OVERWRITEPROMPT_ = 0x00000002;
    private enum DWORD FOS_NOCHANGEDIR_ = 0x00000008;
    private enum DWORD FOS_PICKFOLDERS_ = 0x00000020;
    private enum DWORD FOS_FORCEFILESYSTEM_ = 0x00000040;
    private enum DWORD FOS_ALLOWMULTISELECT_ = 0x00000200;
    private enum DWORD FOS_PATHMUSTEXIST_ = 0x00000800;
    private enum DWORD FOS_FILEMUSTEXIST_ = 0x00001000;

    private enum uint SIGDN_FILESYSPATH_ = 0x80058000;

    private static immutable GUID CLSID_FileOpenDialog_ = GUID(
        0xDC1C5A9C, 0xE88A, 0x4DDE, [0xA5, 0xA1, 0x60, 0xF8, 0x2A, 0x20, 0xAE, 0xF7]);
    private static immutable GUID CLSID_FileSaveDialog_ = GUID(
        0xC0B4E2F3, 0xBA21, 0x4773, [0x8D, 0xBA, 0x33, 0x5E, 0xC9, 0x46, 0xEB, 0x8B]);
    private static immutable GUID IID_IFileOpenDialog_ = GUID(
        0xD57C7288, 0xD4AD, 0x4768, [0xBE, 0x02, 0x9D, 0x96, 0x95, 0x32, 0xD9, 0x60]);
    private static immutable GUID IID_IFileSaveDialog_ = GUID(
        0x84BCCD23, 0x5FDE, 0x4CDB, [0xAE, 0xA4, 0xAF, 0x64, 0xB8, 0x3D, 0x78, 0xAB]);
    private static immutable GUID IID_IShellItem_ = GUID(
        0x43826D1E, 0xE718, 0x42EE, [0xBC, 0x55, 0xA1, 0xE2, 0x61, 0xC3, 0x7B, 0xFE]);

    private struct COMDLG_FILTERSPEC_
    {
        LPCWSTR pszName;
        LPCWSTR pszSpec;
    }

    private extern (Windows) interface IShellItem_ : IUnknown
    {
        HRESULT BindToHandler(void* pbc, const(GUID)* bhid, const(GUID)* riid, void** ppv);
        HRESULT GetParent(IShellItem_* ppsi);
        HRESULT GetDisplayName(uint sigdnName, LPWSTR* ppszName);
        HRESULT GetAttributes(uint sfgaoMask, uint* psfgaoAttribs);
        HRESULT Compare(IShellItem_ psi, uint hint, int* piOrder);
    }

    private extern (Windows) interface IShellItemArray_ : IUnknown
    {
        HRESULT BindToHandler(void* pbc, const(GUID)* bhid, const(GUID)* riid, void** ppvOut);
        HRESULT GetPropertyStore(int flags, const(GUID)* riid, void** ppv);
        HRESULT GetPropertyDescriptionList(const(void)* keyType, const(GUID)* riid, void** ppv);
        HRESULT GetAttributes(int attribFlags, uint sfgaoMask, uint* psfgaoAttribs);
        HRESULT GetCount(DWORD* pdwNumItems);
        HRESULT GetItemAt(DWORD dwIndex, IShellItem_* ppsi);
        HRESULT EnumItems(void** ppenumShellItems);
    }

    private extern (Windows) interface IModalWindow_ : IUnknown
    {
        HRESULT Show(HWND hwndOwner);
    }

    private extern (Windows) interface IFileDialog_ : IModalWindow_
    {
        HRESULT SetFileTypes(UINT cFileTypes, const(COMDLG_FILTERSPEC_)* rgFilterSpec);
        HRESULT SetFileTypeIndex(UINT iFileType);
        HRESULT GetFileTypeIndex(UINT* piFileType);
        HRESULT Advise(void* pfde, DWORD* pdwCookie);
        HRESULT Unadvise(DWORD dwCookie);
        HRESULT SetOptions(DWORD fos);
        HRESULT GetOptions(DWORD* pfos);
        HRESULT SetDefaultFolder(IShellItem_ psi);
        HRESULT SetFolder(IShellItem_ psi);
        HRESULT GetFolder(IShellItem_* ppsi);
        HRESULT GetCurrentSelection(IShellItem_* ppsi);
        HRESULT SetFileName(LPCWSTR pszName);
        HRESULT GetFileName(LPWSTR* ppszName);
        HRESULT SetTitle(LPCWSTR pszTitle);
        HRESULT SetOkButtonLabel(LPCWSTR pszText);
        HRESULT SetFileNameLabel(LPCWSTR pszLabel);
        HRESULT GetResult(IShellItem_* ppsi);
        HRESULT AddPlace(IShellItem_ psi, int fdap);
        HRESULT SetDefaultExtension(LPCWSTR pszDefaultExtension);
        HRESULT Close(HRESULT hr);
        HRESULT SetClientGuid(const(GUID)* guid);
        HRESULT ClearClientData();
        HRESULT SetFilter(void* pFilter);
    }

    private extern (Windows) interface IFileOpenDialog_ : IFileDialog_
    {
        HRESULT GetResults(IShellItemArray_* ppenum);
        HRESULT GetSelectedItems(IShellItemArray_* ppsai);
    }

    private extern (Windows) interface IFileSaveDialog_ : IFileDialog_
    {
        HRESULT SetSaveAsItem(IShellItem_ psi);
        HRESULT SetProperties(void* pStore);
        HRESULT SetCollectedProperties(void* pList, BOOL fAppendDefault);
        HRESULT GetProperties(void** ppStore);
        HRESULT ApplyProperties(IShellItem_ psi, void* pStore, HWND hwnd, void* pSink);
    }

    private alias SHCreateItemFromParsingNameFn = extern (Windows) HRESULT function(
        LPCWSTR pszPath, void* pbc, const(GUID)* riid, void** ppv) nothrow @nogc;

    private struct ComDialogScope
    {
        bool needUninit;
        bool ok;

        static ComDialogScope enter() @trusted nothrow
        {
            ComDialogScope s;
            const hr = CoInitializeEx(null, COINIT_APARTMENTTHREADED_ | COINIT_DISABLE_OLE1DDE_);
            if (hr == S_OK_ || hr == S_FALSE_)
            {
                s.needUninit = true;
                s.ok = true;
            }
            else if (hr == RPC_E_CHANGED_MODE_)
            {
                // Thread already initialized in MTA; COM calls still work, do not uninitialize.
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

    private string shellItemPath(IShellItem_ item) @trusted
    {
        if (item is null)
            return "";
        LPWSTR psz = null;
        if (item.GetDisplayName(SIGDN_FILESYSPATH_, &psz) != S_OK_ || psz is null)
            return "";
        scope (exit)
            CoTaskMemFree(psz);
        size_t len = 0;
        while (psz[len] != 0)
            len++;
        return toUTF8(psz[0 .. len]);
    }

    private void trySetInitialFolder(IFileDialog_ dlg, string initialDir) @trusted
    {
        if (!initialDir.length)
            return;
        try
        {
            if (!exists(initialDir) || !isDir(initialDir))
                return;
        }
        catch (Exception)
        {
            return;
        }
        HMODULE shell32 = GetModuleHandleW("shell32.dll"w.ptr);
        if (shell32 is null)
            shell32 = LoadLibraryW("shell32.dll"w.ptr);
        if (shell32 is null)
            return;
        auto fn = cast(SHCreateItemFromParsingNameFn) GetProcAddress(shell32, "SHCreateItemFromParsingName");
        if (fn is null)
            return;
        void* folderRaw = null;
        if (fn(initialDir.toUTF16z, null, &IID_IShellItem_, &folderRaw) == S_OK_ && folderRaw !is null)
        {
            auto folderItem = cast(IShellItem_) folderRaw;
            scope (exit)
                folderItem.Release();
            dlg.SetFolder(folderItem);
        }
    }

    private void configureDialog(IFileDialog_ dlg, in FileDialogOptions opts, bool isSave) @trusted
    {
        DWORD fos = 0;
        if (dlg.GetOptions(&fos) != S_OK_)
            fos = 0;
        if (opts.forceFileSystem)
            fos |= FOS_FORCEFILESYSTEM_;
        if (opts.noChangeDir)
            fos |= FOS_NOCHANGEDIR_;
        if (opts.pathMustExist)
            fos |= FOS_PATHMUSTEXIST_;
        if (isSave)
        {
            if (opts.overwritePrompt)
                fos |= FOS_OVERWRITEPROMPT_;
        }
        else
        {
            if (opts.fileMustExist)
                fos |= FOS_FILEMUSTEXIST_;
            if (opts.pickFolders)
                fos |= FOS_PICKFOLDERS_;
            if (opts.allowMultiSelect)
                fos |= FOS_ALLOWMULTISELECT_;
        }
        dlg.SetOptions(fos);

        if (opts.title.length)
            dlg.SetTitle(opts.title.toUTF16z);
        if (opts.defaultFileName.length)
            dlg.SetFileName(opts.defaultFileName.toUTF16z);
        const defExt = normalizeExt(opts.defaultExtension);
        if (defExt.length)
            dlg.SetDefaultExtension(defExt.toUTF16z);
        if (!opts.pickFolders && opts.filters.length)
        {
            // Keep UTF-16 buffers alive for the duration of SetFileTypes.
            const(wchar)*[] names;
            const(wchar)*[] specs;
            COMDLG_FILTERSPEC_[] rawSpecs;
            foreach (ref f; opts.filters)
            {
                if (!f.label.length || !f.pattern.length)
                    continue;
                auto wn = f.label.toUTF16z;
                auto ws = f.pattern.toUTF16z;
                names ~= wn;
                specs ~= ws;
                rawSpecs ~= COMDLG_FILTERSPEC_(wn, ws);
            }
            if (rawSpecs.length)
            {
                dlg.SetFileTypes(cast(UINT) rawSpecs.length, rawSpecs.ptr);
                dlg.SetFileTypeIndex(1);
            }
        }
        trySetInitialFolder(dlg, opts.initialDir);
    }

    /// Open one or more files (or a folder when `opts.pickFolders` is true) via COM `IFileOpenDialog`.
    string[] openFilesDialog(in FileDialogOptions opts) @trusted
    {
        auto com = ComDialogScope.enter();
        if (!com.ok)
            return null;

        void* raw = null;
        if (CoCreateInstance(&CLSID_FileOpenDialog_, null, CLSCTX_INPROC_SERVER_,
                &IID_IFileOpenDialog_, &raw) != S_OK_ || raw is null)
            return null;
        auto dlg = cast(IFileOpenDialog_) raw;
        scope (exit)
            dlg.Release();

        configureDialog(dlg, opts, false);

        if (dlg.Show(cast(HWND) opts.ownerHwnd) != S_OK_)
            return null;

        if (opts.allowMultiSelect && !opts.pickFolders)
        {
            IShellItemArray_ arr = null;
            if (dlg.GetResults(&arr) != S_OK_ || arr is null)
                return null;
            scope (exit)
                arr.Release();
            DWORD count = 0;
            if (arr.GetCount(&count) != S_OK_)
                return null;
            string[] paths;
            foreach (DWORD i; 0 .. count)
            {
                IShellItem_ item = null;
                if (arr.GetItemAt(i, &item) == S_OK_ && item !is null)
                {
                    scope (exit)
                        item.Release();
                    auto p = shellItemPath(item);
                    if (p.length)
                        paths ~= p;
                }
            }
            return paths;
        }

        IShellItem_ item = null;
        if (dlg.GetResult(&item) != S_OK_ || item is null)
            return null;
        scope (exit)
            item.Release();
        auto path = shellItemPath(item);
        return path.length ? [path] : null;
    }

    /// Open a Save dialog via COM `IFileSaveDialog`. Returns `""` when cancelled or on COM error.
    string saveFileDialog(in FileDialogOptions opts) @trusted
    {
        auto com = ComDialogScope.enter();
        if (!com.ok)
            return "";

        void* raw = null;
        if (CoCreateInstance(&CLSID_FileSaveDialog_, null, CLSCTX_INPROC_SERVER_,
                &IID_IFileSaveDialog_, &raw) != S_OK_ || raw is null)
            return "";
        auto dlg = cast(IFileSaveDialog_) raw;
        scope (exit)
            dlg.Release();

        configureDialog(dlg, opts, true);

        if (dlg.Show(cast(HWND) opts.ownerHwnd) != S_OK_)
            return "";

        IShellItem_ item = null;
        if (dlg.GetResult(&item) != S_OK_ || item is null)
            return "";
        scope (exit)
            item.Release();
        return shellItemPath(item);
    }

    unittest
    {
        // Non-interactive COM vtable sanity test: exercises the real Windows / RustyFiles
        // InprocServer32 COM objects without calling Show().
        auto com = ComDialogScope.enter();
        assert(com.ok, "COM apartment init failed");

        static immutable FileDialogFilter[] testFilters = [
            FileDialogFilter("Video recordings", "*.mp4;*.mkv"),
            FileDialogFilter("All files", "*.*"),
        ];

        // 1. IFileOpenDialog (including FOS_PICKFOLDERS & SetFileTypes)
        {
            void* raw = null;
            const hr = CoCreateInstance(&CLSID_FileOpenDialog_, null, CLSCTX_INPROC_SERVER_,
                &IID_IFileOpenDialog_, &raw);
            assert(hr == S_OK_ && raw !is null, "CoCreateInstance(CLSID_FileOpenDialog) failed");
            auto dlg = cast(IFileOpenDialog_) raw;
            scope (exit)
                dlg.Release();

            FileDialogOptions opts;
            opts.title = "DUI COM Open Dialog Test";
            opts.filters = testFilters;
            opts.defaultExtension = ".mkv";
            opts.defaultFileName = "sample.mkv";
            configureDialog(dlg, opts, false);

            DWORD got = 0;
            assert(dlg.GetOptions(&got) == S_OK_);
            assert((got & FOS_FORCEFILESYSTEM_) != 0);
            assert((got & FOS_FILEMUSTEXIST_) != 0);

            opts.pickFolders = true;
            configureDialog(dlg, opts, false);
            assert(dlg.GetOptions(&got) == S_OK_);
            assert((got & FOS_PICKFOLDERS_) != 0);
        }

        // 2. IFileSaveDialog
        {
            void* raw = null;
            const hr = CoCreateInstance(&CLSID_FileSaveDialog_, null, CLSCTX_INPROC_SERVER_,
                &IID_IFileSaveDialog_, &raw);
            assert(hr == S_OK_ && raw !is null, "CoCreateInstance(CLSID_FileSaveDialog) failed");
            auto dlg = cast(IFileSaveDialog_) raw;
            scope (exit)
                dlg.Release();

            FileDialogOptions opts;
            opts.title = "DUI COM Save Dialog Test";
            opts.filters = testFilters;
            opts.defaultExtension = "md";
            opts.defaultFileName = "report.md";
            configureDialog(dlg, opts, true);

            DWORD got = 0;
            assert(dlg.GetOptions(&got) == S_OK_);
            assert((got & FOS_OVERWRITEPROMPT_) != 0);
        }
    }
}
else
{
    import std.path : baseName;
    import std.process : Config, execute;
    import std.string : replace, splitLines;

    private string escapeAppleScript(string s) @safe pure
    {
        return s.replace("\\", "\\\\").replace("\"", "\\\"");
    }

    string[] openFilesDialog(in FileDialogOptions opts) @trusted
    {
        version (OSX)
        {
            try
            {
                string script;
                const prompt = opts.title.length ? escapeAppleScript(opts.title) : "Select";
                if (opts.pickFolders)
                    script = `POSIX path of (choose folder with prompt "` ~ prompt ~ `")`;
                else if (opts.allowMultiSelect)
                    script = `set picked to choose file with prompt "` ~ prompt ~ `" with multiple selections allowed`
                        ~ "\nset out to \"\""
                        ~ "\nrepeat with f in picked"
                        ~ "\nset out to out & POSIX path of f & linefeed"
                        ~ "\nend repeat"
                        ~ "\nreturn out";
                else
                    script = `POSIX path of (choose file with prompt "` ~ prompt ~ `")`;
                auto res = execute(["osascript", "-e", script], null, Config.suppressConsole);
                if (res.status == 0)
                {
                    string[] paths;
                    foreach (line; res.output.splitLines())
                    {
                        auto p = line.strip;
                        if (p.length)
                            paths ~= p;
                    }
                    return paths;
                }
            }
            catch (Exception) {}
            return null;
        }
        else
        {
            string[] zcmd = ["zenity", "--file-selection"];
            if (opts.title.length)
                zcmd ~= "--title=" ~ opts.title;
            if (opts.pickFolders)
                zcmd ~= "--directory";
            if (opts.allowMultiSelect)
                zcmd ~= ["--multiple", "--separator=\n"];
            if (opts.initialDir.length)
                zcmd ~= "--filename=" ~ opts.initialDir ~ "/";
            foreach (ref f; opts.filters)
            {
                if (f.label.length && f.pattern.length)
                    zcmd ~= "--file-filter=" ~ f.label ~ " | " ~ f.pattern.replace(";", " ");
            }
            string[] kcmd;
            if (opts.pickFolders)
                kcmd = ["kdialog", "--getexistingdirectory", opts.initialDir.length ? opts.initialDir : "."];
            else
                kcmd = ["kdialog", "--getopenfilename", opts.initialDir.length ? opts.initialDir : "."];
            foreach (cmd; [zcmd, kcmd])
            {
                try
                {
                    auto res = execute(cmd, null, Config.suppressConsole);
                    if (res.status == 0)
                    {
                        string[] paths;
                        foreach (line; res.output.splitLines())
                        {
                            auto p = line.strip;
                            if (p.length)
                                paths ~= p;
                        }
                        return paths;
                    }
                }
                catch (Exception) {}
            }
            return null;
        }
    }

    string saveFileDialog(in FileDialogOptions opts) @trusted
    {
        version (OSX)
        {
            try
            {
                const prompt = opts.title.length ? escapeAppleScript(opts.title) : "Save";
                string script = `POSIX path of (choose file name with prompt "` ~ prompt ~ `"`;
                if (opts.defaultFileName.length)
                    script ~= ` default name "` ~ escapeAppleScript(baseName(opts.defaultFileName)) ~ `"`;
                script ~= `)`;
                auto res = execute(["osascript", "-e", script], null, Config.suppressConsole);
                if (res.status == 0)
                    return res.output.strip;
            }
            catch (Exception) {}
            return "";
        }
        else
        {
            string[] zcmd = ["zenity", "--file-selection", "--save"];
            if (opts.overwritePrompt)
                zcmd ~= "--confirm-overwrite";
            if (opts.title.length)
                zcmd ~= "--title=" ~ opts.title;
            if (opts.defaultFileName.length)
                zcmd ~= "--filename=" ~ opts.defaultFileName;
            string[] kcmd = ["kdialog", "--getsavefilename",
                opts.defaultFileName.length ? opts.defaultFileName : "."];
            foreach (cmd; [zcmd, kcmd])
            {
                try
                {
                    auto res = execute(cmd, null, Config.suppressConsole);
                    if (res.status == 0)
                        return res.output.strip;
                }
                catch (Exception) {}
            }
            return "";
        }
    }
}

unittest
{
    auto parsed = parseWin32FilterString("Video recordings\0*.mp4;*.mkv\0All files\0*.*\0\0");
    assert(parsed.length == 2);
    assert(parsed[0].label == "Video recordings");
    assert(parsed[0].pattern == "*.mp4;*.mkv");
    assert(parsed[1].label == "All files");
    assert(parsed[1].pattern == "*.*");

    assert(parseWin32FilterString("").length == 0);
    assert(parseWin32FilterString("\0\0").length == 0);
    assert(parseWin32FilterString("DanglingOnly").length == 0);
    assert(normalizeExt(".md") == "md");
    assert(normalizeExt("mkv") == "mkv");
}
