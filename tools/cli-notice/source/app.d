/// Notice helper for CLIs that cannot link DUI.
/// The caller detects a file-manager launch, then pipes the command output here.
/// `--probe` exits 0 when this process itself was started from a file manager.
module app;

import dui.cli_launch;
import dui.window.cli_launch_window : showCliLaunchWindow;
import std.conv : to;
import std.file : exists, readText;
import std.stdio : stdin, writeln;
import tgc.gcobj;

int main(string[] args)
{
    if (args.length > 1 && args[1] == "--probe")
        return launchedFromFileManager() ? 0 : 1;

    CliLaunchSpec spec;
    spec.toolName = "Command";
    int exitCode = 0;
    bool stillRunning = false;
    for (size_t i = 1; i < args.length; i++)
    {
        if (args[i] == "--tool" && i + 1 < args.length)
            spec.toolName = args[++i];
        else if (args[i] == "--gui" && i + 1 < args.length)
            spec.designatedGuiTitle = args[++i];
        else if (args[i] == "--exit" && i + 1 < args.length)
            exitCode = args[++i].to!int;
        else if (args[i] == "--running")
            stillRunning = true;
    }
    string output;
    string filePath;
    for (size_t i = 1; i < args.length; i++)
    {
        if (args[i] == "--file" && i + 1 < args.length)
            filePath = args[++i];
    }
    if (filePath.length && exists(filePath))
        output = readText(filePath);
    else
    {
        foreach (line; stdin.byLineCopy())
            output ~= line ~ "\n";
    }
    showCliLaunchWindow(spec, output, exitCode, stillRunning);
    return exitCode;
}
