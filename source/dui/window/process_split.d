/// Default DUI launch split: a thin host process owns the HWND, the renderer publishes frames.
module dui.window.process_split;

public import dew.isolate.launch : IsolateLaunch, IsolateRole, isolateRendererActive,
    maybeRunWindowHost, parseIsolateLaunch;
public import dew.isolate.renderer : attachRendererPublisher, closeRendererPublisher,
    pollRendererInput, publishRendererFrame;
version (Windows)
    public import dew.isolate.renderer : hideRendererWindow;
public import dew.isolate.frame : IsolateChrome, IsolateInput, IsolateInputKind;

/// Call at the start of a GUI `main`. Returns `int.min` when this process should continue as the app/renderer.
int duiMaybeRunWindowHost(string[] args, string title, uint width, uint height)
{
    return maybeRunWindowHost(args, title, width, height);
}
