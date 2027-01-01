/// Detect a CLI started from a file manager and describe what that launch did.
///
/// A desktop launch owns a fresh console (`GetConsoleProcessList` count 1) and
/// stdout is that console, not a pipe. A shell launch shares the console with
/// the parent shell. Redirected stdout is a script or agent and never opens
/// the notice window.
module dui.cli_launch;

import std.process : environment;
import std.string : strip, toLower;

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
    // A pipe or file is a shell, a script, or an agent. Leave that output alone.
    if (!p.stdoutIsConsole && !p.stderrIsConsole)
        return p.stdoutMissing && isFileManagerExe(p.parentExe);
    // This process is the only one on the console: Explorer, a shortcut, or `start`.
    if (p.consoleProcessCount == 1)
        return true;
    // Some launchers attach a console the shell also holds. The parent still names the file manager.
    return isFileManagerExe(p.parentExe);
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
    }
    else
    {
        import core.sys.posix.unistd : isatty, STDERR_FILENO, STDOUT_FILENO;
        p.stdoutIsConsole = isatty(STDOUT_FILENO) != 0;
        p.stderrIsConsole = isatty(STDERR_FILENO) != 0;
        p.consoleProcessCount = (p.stdoutIsConsole || p.stderrIsConsole) ? 2 : 0;
        p.parentExe = parentExeName();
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
        return true;
    default:
        return false;
    }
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
}

private string parentExeName() @trusted
{
    version (Windows)
    {
        import core.sys.windows.windows;
        import std.path : baseName;
        import std.utf : toUTF8;
        DWORD pid = GetCurrentProcessId();
        HANDLE snap = CreateToolhelp32Snapshot(0x00000002, 0); // TH32CS_SNAPPROCESS
        if (snap == INVALID_HANDLE_VALUE)
            return "";
        scope (exit) CloseHandle(snap);
        CliLaunchProcessEntry pe;
        pe.dwSize = CliLaunchProcessEntry.sizeof;
        DWORD parent = 0;
        if (Process32FirstW(snap, &pe))
        {
            do
            {
                if (pe.th32ProcessID == pid)
                {
                    parent = pe.th32ParentProcessID;
                    break;
                }
            }
            while (Process32NextW(snap, &pe));
        }
        if (parent == 0)
            return "";
        wchar[MAX_PATH] buf;
        HANDLE proc = OpenProcess(0x1000, FALSE, parent); // PROCESS_QUERY_LIMITED_INFORMATION
        if (proc is null)
            return "";
        scope (exit) CloseHandle(proc);
        DWORD len = MAX_PATH;
        if (!QueryFullProcessImageNameW(proc, 0, buf.ptr, &len))
            return "";
        return asciiLower(baseName(toUTF8(buf[0 .. len])));
    }
    else
    {
        import std.file : readLink;
        import std.path : baseName;
        import std.conv : to;
        try
        {
            import core.sys.posix.unistd : getppid;
            auto link = readLink("/proc/" ~ to!string(getppid()) ~ "/exe");
            return asciiLower(baseName(link));
        }
        catch (Exception)
            return "";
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
    import core.sys.windows.windows : BOOL, DWORD, HANDLE, LONG, ULONG_PTR, WCHAR;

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
