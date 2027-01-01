/// Detect a CLI started from a file manager and describe what that launch did.
///
/// A desktop launch owns a fresh console (`GetConsoleProcessList` count 1) and
/// stdout is that console, not a pipe. A shell launch shares the console with
/// the parent shell. Redirected stdout is a script or agent and never opens
/// the notice window.
///
/// Count 1 is not enough by itself. Cursor, VS Code, and other IDE terminals
/// start a ConPTY whose root process is also alone on that console, and stdout
/// is that console. Those launches are a terminal the person is already
/// watching. The ConPTY window class is `PseudoConsoleWindow`. A file-manager
/// start that Windows hands to Windows Terminal is also a ConPTY, so that case
/// still counts when a file manager is in the ancestry and no shell sits in
/// between. A shim between Explorer and the tool leaves more than one process
/// on the console; walking ancestors still finds the file manager.
module dui.cli_launch;

import std.process : environment;
import std.string : strip;

/// Facts the detector uses. Tests fill this without touching the real console.
struct CliLaunchProbe
{
    /// `DUI_CLI_WINDOW`: empty, `0`, or `1`/`force`.
    string windowOverride;
    bool ci;
    bool stdoutIsConsole;
    bool stderrIsConsole;
    /// No stdout handle at all. A windowed binary started from a file manager looks like this.
    bool stdoutMissing;
    /// Processes attached to this console. `0` when there is no console.
    uint consoleProcessCount;
    /// Parent executable file name, lower case, for example `explorer.exe`.
    string parentExe;
    /// Cursor, VS Code, an agent host, or another IDE terminal is in the ancestry
    /// or the process environment.
    bool watchedTerminal;
    /// A file manager or desktop launcher is in the ancestry, with no shell in between.
    bool fileManagerAncestor;
    /// The attached console is a ConPTY (`PseudoConsoleWindow`), used by IDE
    /// terminals and by Windows Terminal.
    bool pseudoConsole;
}

/// Identity the notice window prints.
struct CliLaunchSpec
{
    /// Short tool name, shown in the window title.
    string toolName;
    /// Window title of the designated GUI, when the tool has one. Empty means none.
    /// The notice names this title and never launches it.
    string designatedGuiTitle;
    /// Command line the person started, for the explanation.
    string commandLine;
}

/// True when this process should show the file-manager notice instead of
/// relying on a console the person is already watching.
bool shouldShowCliLaunchWindow(const CliLaunchProbe p) @safe pure
{
    auto ov = asciiLower(p.windowOverride.strip);
    if (ov == "0" || ov == "off" || ov == "false")
        return false;
    if (ov == "1" || ov == "force" || ov == "on" || ov == "true")
        return true;
    if (p.ci)
        return false;
    // An IDE terminal or agent host is a terminal the person is already watching.
    if (p.watchedTerminal)
        return false;
    // A pipe or file is a shell, a script, or an agent. Leave that output alone.
    if (!p.stdoutIsConsole && !p.stderrIsConsole)
        return p.stdoutMissing && (isFileManagerExe(p.parentExe) || p.fileManagerAncestor);
    // This process is the only one on the console: Explorer, a shortcut, or `start`.
    // A ConPTY root is also alone on its console. That is an IDE or Windows
    // Terminal session unless a file manager started it.
    if (p.consoleProcessCount == 1)
        return !p.pseudoConsole || isFileManagerExe(p.parentExe) || p.fileManagerAncestor;
    // Some launchers attach a console the shell also holds. The parent still names the file manager.
    // A public shim sits between Explorer and the tool, so the parent is the shim.
    return isFileManagerExe(p.parentExe) || p.fileManagerAncestor;
}

/// Live probe of this process.
CliLaunchProbe probeCliLaunch() @trusted
{
    CliLaunchProbe p;
    p.windowOverride = environment.get("DUI_CLI_WINDOW", "");
    auto ci = environment.get("CI", "");
    p.ci = ci.length > 0 && ci != "0" && ci != "false";
    version (Windows)
    {
        import core.sys.windows.windows;
        auto outH = GetStdHandle(STD_OUTPUT_HANDLE);
        p.stdoutMissing = outH is null || outH == INVALID_HANDLE_VALUE;
        p.stdoutIsConsole = handleIsConsole(outH);
        p.stderrIsConsole = handleIsConsole(GetStdHandle(STD_ERROR_HANDLE));
        DWORD[64] ids;
        auto n = GetConsoleProcessList(ids.ptr, cast(DWORD) ids.length);
        p.consoleProcessCount = n;
        p.parentExe = parentExeName();
        p.pseudoConsole = consoleIsPseudo();
        auto facts = walkLaunchAncestors();
        p.watchedTerminal = facts.watchedTerminal || envMarksWatchedTerminal();
        p.fileManagerAncestor = facts.fileManagerInChain;
    }
    else
    {
        import core.sys.posix.unistd : isatty, STDERR_FILENO, STDOUT_FILENO;
        p.stdoutIsConsole = isatty(STDOUT_FILENO) != 0;
        p.stderrIsConsole = isatty(STDERR_FILENO) != 0;
        p.consoleProcessCount = (p.stdoutIsConsole || p.stderrIsConsole) ? 2 : 0;
        p.parentExe = parentExeName();
        auto facts = walkLaunchAncestors();
        p.watchedTerminal = facts.watchedTerminal || envMarksWatchedTerminal();
        p.fileManagerAncestor = facts.fileManagerInChain || isFileManagerExe(p.parentExe);
        if (isFileManagerExe(p.parentExe) && (p.stdoutIsConsole || !stdoutRedirectedPosix()))
            p.consoleProcessCount = 1;
    }
    return p;
}

bool launchedFromFileManager() @trusted
{
    return shouldShowCliLaunchWindow(probeCliLaunch());
}

/// Plain explanation of a file-manager launch.
string cliLaunchExplanation(const CliLaunchSpec spec, int exitCode, bool stillRunning = false) @safe
{
    auto name = spec.toolName.length ? spec.toolName : "This command";
    string text = "You started " ~ name ~ " from a file manager, not from a terminal that stays open. ";
    if (stillRunning)
        text ~= "It is running now. Closing this window leaves it running. ";
    else if (exitCode == 0)
        text ~= "It finished. ";
    else
        text ~= "It stopped with an error. ";
    text ~= "The text below is what it printed. This window stays open after the command ends.";
    auto gui = designatedGuiNotice(spec.designatedGuiTitle);
    if (gui.length)
        text ~= " " ~ gui;
    return text;
}

/// Names the designated GUI by its window title. Does not offer to launch it.
string designatedGuiNotice(string title) @safe pure
{
    auto t = title.strip;
    if (!t.length)
        return "";
    return "This tool also has a window titled \"" ~ t ~ "\". Look for that title in your launcher. This notice does not open it.";
}

bool isFileManagerExe(string exe) @safe pure
{
    auto n = asciiLower(exe);
    switch (n)
    {
    case "explorer.exe":
    case "explorer":
    case "nautilus":
    case "nautilus-desktop":
    case "dolphin":
    case "nemo":
    case "thunar":
    case "pcmanfm":
    case "pcmanfm-qt":
    case "caja":
    case "finder":
    case "startmenuexperiencehost.exe":
    case "startmenuexperiencehost":
        return true;
    default:
        return false;
    }
}

bool isWatchedHostExe(string exe) @safe pure
{
    auto n = asciiLower(exe);
    switch (n)
    {
    case "cursor.exe":
    case "cursor":
    case "code.exe":
    case "code":
    case "code - insiders.exe":
    case "code - insiders":
    case "vscodium.exe":
    case "vscodium":
    case "windsurf.exe":
    case "windsurf":
    case "devenv.exe":
    case "devenv":
        return true;
    default:
        return false;
    }
}

bool isShellExe(string exe) @safe pure
{
    auto n = asciiLower(exe);
    switch (n)
    {
    case "cmd.exe":
    case "cmd":
    case "powershell.exe":
    case "powershell":
    case "pwsh.exe":
    case "pwsh":
    case "bash.exe":
    case "bash":
    case "sh.exe":
    case "sh":
    case "zsh":
    case "fish":
    case "fish.exe":
    case "nu.exe":
    case "nu":
    case "wsl.exe":
    case "wsl":
        return true;
    default:
        return false;
    }
}

private bool envMarksWatchedTerminal() @trusted
{
    auto agent = environment.get("CURSOR_AGENT", "");
    if (agent.length && agent != "0" && asciiLower(agent) != "false")
        return true;
    auto termProgram = asciiLower(environment.get("TERM_PROGRAM", "").strip);
    if (termProgram == "vscode" || termProgram == "cursor")
        return true;
    return environment.get("VSCODE_PID", "").strip.length > 0;
}

private struct LaunchAncestorFacts
{
    bool watchedTerminal;
    bool fileManagerInChain;
}

private string asciiLower(string s) @safe pure
{
    char[] buf;
    buf.length = s.length;
    foreach (i, char c; s)
        buf[i] = (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
    return buf.idup;
}

version (Windows)
{
    import core.sys.windows.windows : DWORD, GetConsoleMode, HANDLE, INVALID_HANDLE_VALUE;

    private extern (Windows) nothrow @nogc
    {
        DWORD GetConsoleProcessList(DWORD* list, DWORD count);
    }

    private bool handleIsConsole(HANDLE h) @trusted nothrow
    {
        if (h is null || h == INVALID_HANDLE_VALUE)
            return false;
        DWORD mode;
        return GetConsoleMode(h, &mode) != 0;
    }

    private bool consoleIsPseudo() @trusted nothrow
    {
        import core.sys.windows.windows : GetConsoleWindow, HWND;
        HWND hwnd = GetConsoleWindow();
        if (hwnd is null)
            return false;
        wchar[64] cls;
        int n = GetClassNameW(hwnd, cls.ptr, 64);
        if (n <= 0)
            return false;
        // PseudoConsoleWindow
        return n == 19
            && cls[0] == 'P' && cls[1] == 's' && cls[2] == 'e' && cls[3] == 'u'
            && cls[4] == 'd' && cls[5] == 'o' && cls[6] == 'C' && cls[7] == 'o'
            && cls[8] == 'n' && cls[9] == 's' && cls[10] == 'o' && cls[11] == 'l'
            && cls[12] == 'e' && cls[13] == 'W' && cls[14] == 'i' && cls[15] == 'n'
            && cls[16] == 'd' && cls[17] == 'o' && cls[18] == 'w';
    }
}

private string parentExeName() @trusted
{
    version (Windows)
        return exeNameForPid(parentPidOf(currentPidWindows()));
    else
    {
        import core.sys.posix.unistd : getppid;
        return exeNameForPidPosix(getppid());
    }
}

private LaunchAncestorFacts walkLaunchAncestors() @trusted
{
    LaunchAncestorFacts facts;
    version (Windows)
    {
        DWORD pid = currentPidWindows();
        bool sawShell = false;
        foreach (_; 0 .. 12)
        {
            auto parent = parentPidOf(pid);
            if (parent == 0 || parent == pid)
                break;
            auto name = exeNameForPid(parent);
            if (isWatchedHostExe(name))
            {
                facts.watchedTerminal = true;
                break;
            }
            if (isShellExe(name))
                sawShell = true;
            else if (!sawShell && isFileManagerExe(name))
            {
                facts.fileManagerInChain = true;
                break;
            }
            pid = parent;
        }
    }
    else
    {
        import core.sys.posix.unistd : getppid;
        int pid = getppid();
        bool sawShell = false;
        foreach (_; 0 .. 12)
        {
            if (pid <= 1)
                break;
            auto name = exeNameForPidPosix(pid);
            if (isWatchedHostExe(name))
            {
                facts.watchedTerminal = true;
                break;
            }
            if (isShellExe(name))
                sawShell = true;
            else if (!sawShell && isFileManagerExe(name))
            {
                facts.fileManagerInChain = true;
                break;
            }
            auto next = parentPidOfPosix(pid);
            if (next <= 1 || next == pid)
                break;
            pid = next;
        }
    }
    return facts;
}

version (Windows)
{
    private DWORD currentPidWindows() @trusted nothrow
    {
        import core.sys.windows.windows : GetCurrentProcessId;
        return GetCurrentProcessId();
    }

    private DWORD parentPidOf(DWORD pid) @trusted
    {
        import core.sys.windows.windows : CloseHandle, FALSE, HANDLE, INVALID_HANDLE_VALUE;
        HANDLE snap = CreateToolhelp32Snapshot(0x00000002, 0); // TH32CS_SNAPPROCESS
        if (snap == INVALID_HANDLE_VALUE)
            return 0;
        scope (exit) CloseHandle(snap);
        CliLaunchProcessEntry pe;
        pe.dwSize = CliLaunchProcessEntry.sizeof;
        if (Process32FirstW(snap, &pe))
        {
            do
            {
                if (pe.th32ProcessID == pid)
                    return pe.th32ParentProcessID;
            }
            while (Process32NextW(snap, &pe));
        }
        return 0;
    }

    private string exeNameForPid(DWORD pid) @trusted
    {
        import core.sys.windows.windows : CloseHandle, DWORD, FALSE, HANDLE, MAX_PATH, OpenProcess;
        import std.path : baseName;
        import std.utf : toUTF8;
        if (pid == 0)
            return "";
        wchar[MAX_PATH] buf;
        HANDLE proc = OpenProcess(0x1000, FALSE, pid); // PROCESS_QUERY_LIMITED_INFORMATION
        if (proc is null)
            return "";
        scope (exit) CloseHandle(proc);
        DWORD len = MAX_PATH;
        if (!QueryFullProcessImageNameW(proc, 0, buf.ptr, &len))
            return "";
        return asciiLower(baseName(toUTF8(buf[0 .. len])));
    }
}
else
{
    private string exeNameForPidPosix(int pid) @trusted
    {
        import std.file : readLink;
        import std.path : baseName;
        import std.conv : to;
        try
        {
            auto link = readLink("/proc/" ~ to!string(pid) ~ "/exe");
            return asciiLower(baseName(link));
        }
        catch (Exception)
            return "";
    }

    private int parentPidOfPosix(int pid) @trusted
    {
        import std.conv : to;
        import std.file : readText;
        import std.string : lastIndexOf, split;
        try
        {
            auto stat = readText("/proc/" ~ to!string(pid) ~ "/stat");
            auto close = stat.lastIndexOf(')');
            if (close < 0)
                return 0;
            auto rest = stat[close + 1 .. $].split();
            if (rest.length < 2)
                return 0;
            return rest[1].to!int;
        }
        catch (Exception)
            return 0;
    }
}

version (Posix)
{
    private bool stdoutRedirectedPosix() @trusted
    {
        import core.sys.posix.unistd : isatty, STDOUT_FILENO;
        return isatty(STDOUT_FILENO) == 0;
    }
}

version (Windows)
{
    import core.sys.windows.windows : BOOL, DWORD, HANDLE, HWND, LONG, ULONG_PTR, WCHAR;

    private struct CliLaunchProcessEntry
    {
        DWORD dwSize;
        DWORD cntUsage;
        DWORD th32ProcessID;
        ULONG_PTR th32DefaultHeapID;
        DWORD th32ModuleID;
        DWORD cntThreads;
        DWORD th32ParentProcessID;
        LONG pcPriClassBase;
        DWORD dwFlags;
        WCHAR[260] szExeFile;
    }

    private extern (Windows) nothrow @nogc
    {
        DWORD GetConsoleProcessList(DWORD* list, DWORD count);
        HANDLE CreateToolhelp32Snapshot(DWORD flags, DWORD pid);
        BOOL Process32FirstW(HANDLE snap, CliLaunchProcessEntry* entry);
        BOOL Process32NextW(HANDLE snap, CliLaunchProcessEntry* entry);
        BOOL QueryFullProcessImageNameW(HANDLE process, DWORD flags, wchar* name, DWORD* size);
        int GetClassNameW(HWND hwnd, wchar* lpClassName, int nMaxCount);
    }
}

unittest
{
    CliLaunchProbe shell;
    shell.stdoutIsConsole = true;
    shell.stderrIsConsole = true;
    shell.consoleProcessCount = 2;
    shell.parentExe = "pwsh.exe";
    assert(!shouldShowCliLaunchWindow(shell));

    CliLaunchProbe explorer;
    explorer.stdoutIsConsole = true;
    explorer.stderrIsConsole = true;
    explorer.consoleProcessCount = 1;
    explorer.parentExe = "explorer.exe";
    assert(shouldShowCliLaunchWindow(explorer));

    CliLaunchProbe ideRoot;
    ideRoot.stdoutIsConsole = true;
    ideRoot.stderrIsConsole = true;
    ideRoot.consoleProcessCount = 1;
    ideRoot.parentExe = "node.exe";
    ideRoot.watchedTerminal = true;
    assert(!shouldShowCliLaunchWindow(ideRoot));

    CliLaunchProbe idePty;
    idePty.stdoutIsConsole = true;
    idePty.stderrIsConsole = true;
    idePty.consoleProcessCount = 1;
    idePty.parentExe = "node.exe";
    idePty.pseudoConsole = true;
    assert(!shouldShowCliLaunchWindow(idePty));

    CliLaunchProbe explorerWt;
    explorerWt.stdoutIsConsole = true;
    explorerWt.stderrIsConsole = true;
    explorerWt.consoleProcessCount = 1;
    explorerWt.parentExe = "openconsole.exe";
    explorerWt.pseudoConsole = true;
    explorerWt.fileManagerAncestor = true;
    assert(shouldShowCliLaunchWindow(explorerWt));

    CliLaunchProbe shimmedExplorer;
    shimmedExplorer.stdoutIsConsole = true;
    shimmedExplorer.stderrIsConsole = true;
    shimmedExplorer.consoleProcessCount = 2;
    shimmedExplorer.parentExe = "pathman.exe";
    shimmedExplorer.fileManagerAncestor = true;
    assert(shouldShowCliLaunchWindow(shimmedExplorer));

    CliLaunchProbe piped;
    piped.stdoutIsConsole = false;
    piped.stderrIsConsole = false;
    piped.consoleProcessCount = 0;
    piped.parentExe = "explorer.exe";
    assert(!shouldShowCliLaunchWindow(piped));

    CliLaunchProbe windowed;
    windowed.stdoutMissing = true;
    windowed.parentExe = "explorer.exe";
    assert(shouldShowCliLaunchWindow(windowed));

    CliLaunchProbe forced = piped;
    forced.windowOverride = "force";
    assert(shouldShowCliLaunchWindow(forced));

    CliLaunchProbe off = explorer;
    off.windowOverride = "0";
    assert(!shouldShowCliLaunchWindow(off));

    CliLaunchProbe ci = explorer;
    ci.ci = true;
    assert(!shouldShowCliLaunchWindow(ci));

    assert(isWatchedHostExe("Cursor.exe"));
    assert(isShellExe("pwsh.exe"));
    assert(!isShellExe("osh-shim.exe"));
    assert(isFileManagerExe("StartMenuExperienceHost.exe"));

    CliLaunchSpec spec;
    spec.toolName = "App Updater";
    spec.designatedGuiTitle = "App Updater";
    auto text = cliLaunchExplanation(spec, 0);
    assert(text.canFind("file manager"));
    assert(text.canFind("App Updater"));
    assert(text.canFind("does not open"));
    assert(text.canFind("stays open"));
    assert(!text.canFind("Launch"));
    assert(designatedGuiNotice("").length == 0);
}

private bool canFind(string hay, string needle) @safe pure
{
    import std.string : indexOf;
    return hay.indexOf(needle) >= 0;
}
