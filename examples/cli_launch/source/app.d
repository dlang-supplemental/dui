module app;

import dui;
import dui.window.cli_launch_window : runCliWithLaunchWindow;
import std.stdio : writeln;
import tgc.gcobj;

int main()
{
    CliLaunchSpec spec;
    spec.toolName = "DUI CLI launch";
    spec.designatedGuiTitle = "DUI Demo";
    return runCliWithLaunchWindow(spec, () {
        writeln("status: example command finished");
        writeln("attention: this line is the command output");
        return 0;
    });
}
