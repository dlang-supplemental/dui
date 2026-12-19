/// Multi-transport Protobuf UI test probe and host service for `DuiApp`.
/// Self-contained over published `dew ~>0.1.17` and `protorpc ~>0.1.0`.
module dui.probe;

import dew;
import dew.inspect;
import dui.app;
import dui.theme;
import protorpc.envelope : RpcDispatcher;
import protorpc.transport;
import std.conv : to;
import std.string : strip, toLower;

public import protorpc.probe : probeAnchor, AssertTestableUi, uiTestProbeEnabled,
    uiRemoteControlEnabled, UiRect, UiNodeSnapshot, UiLayoutIssueMsg, UiSnapshot,
    UiCommandKind, UiCommand, UiCommandResult, ProbePingResponse, AuditLayoutResponse,
    UiProbeService, UiProbeClient;

private UiNodeSnapshot snapshotNode(ref NodeStore store, NodeId id, NodeId focused) @safe
{
    UiNodeSnapshot outNode;
    if (!id.valid || id.index >= store.length)
        return outNode;

    ref Node n = store[id];
    outNode.id = id.index;
    outNode.kind = to!string(n.kind);
    outNode.anchorId = n.anchorId.length ? n.anchorId.idup : (n.focusKey.length ? n.focusKey.idup : "");
    outNode.text = n.text.length ? n.text.idup : "";
    outNode.rect = UiRect(n.x, n.y, n.w, n.h);
    outNode.visible = (n.w > 0 && n.h > 0);
    outNode.focused = (id == focused);
    outNode.checked = n.checked;

    for (auto c = n.firstChild; c.valid; c = store[c].nextSibling)
        outNode.children ~= snapshotNode(store, c, focused);
    return outNode;
}

private UiLayoutIssueMsg[] snapshotIssues(const(LayoutIssue)[] issues) @safe
{
    UiLayoutIssueMsg[] res;
    res.reserve(issues.length);
    foreach (ref iss; issues)
    {
        UiLayoutIssueMsg m;
        m.kind = to!string(iss.kind);
        m.nodeId = iss.node.index;
        m.nodeKind = to!string(iss.nodeKind);
        m.text = iss.text;
        m.rect = UiRect(iss.x, iss.y, iss.w, iss.h);
        m.overflowPx = iss.overflowPx;
        m.detail = iss.detail;
        res ~= m;
    }
    return res;
}

private NodeId findAnchor(ref NodeStore store, NodeId root, string anchorId) @safe
{
    if (!anchorId.length || !root.valid || root.index >= store.length)
        return NodeId.init;

    NodeId walkExact(NodeId id) @safe
    {
        if (!id.valid || id.index >= store.length)
            return NodeId.init;
        ref Node n = store[id];
        if (n.anchorId == anchorId)
            return id;
        for (auto c = n.firstChild; c.valid; c = store[c].nextSibling)
        {
            auto found = walkExact(c);
            if (found.valid)
                return found;
        }
        return NodeId.init;
    }

    auto exact = walkExact(root);
    if (exact.valid)
        return exact;

    NodeId walkFocusKey(NodeId id) @safe
    {
        if (!id.valid || id.index >= store.length)
            return NodeId.init;
        ref Node n = store[id];
        if (n.focusKey == anchorId)
            return id;
        for (auto c = n.firstChild; c.valid; c = store[c].nextSibling)
        {
            auto found = walkFocusKey(c);
            if (found.valid)
                return found;
        }
        return NodeId.init;
    }

    return walkFocusKey(root);
}

private KeyEvent decodeKey(const UiCommand cmd) @safe pure nothrow
{
    KeyEvent ev;
    ev.key = cmd.text;
    ev.phase = KeyPhase.Down;
    ev.shift = (cmd.modifiers & 1u) != 0;
    ev.ctrl = (cmd.modifiers & 2u) != 0;
    ev.alt = (cmd.modifiers & 4u) != 0;
    ev.meta = (cmd.modifiers & 8u) != 0;
    return ev;
}

/// Capture a complete `UiSnapshot` (including active theme mode and layout audit) from a `DuiApp`.
UiSnapshot snapshotDuiApp(ref DuiApp app, ulong frameSeq = 0) @safe
{
    UiSnapshot snap;
    snap.appTitle = app.dew.title;
    snap.appVersion = app.dew.versionLabel.strip;
    snap.themeMode = app.theme.mode == ThemeMode.dark ? "dark" : "light";
    snap.viewportW = app.dew.width;
    snap.viewportH = app.dew.height;
    snap.contentScale = app.dew.effectiveScale.x;
    snap.frameSeq = frameSeq;
    snap.root = snapshotNode(app.dew.ui.store, app.dew.root, app.dew.focused);
    auto issues = auditLayout(app.dew.ui.store, app.dew.root, app.dew.list);
    app.lastAuditIssues = issues;
    snap.issues = snapshotIssues(issues);
    return snap;
}

/// Dispatch a Protobuf `UiCommand` onto a `DuiApp` and advance `frameSeq` when accepted.
UiCommandResult dispatchDuiCommand(ref DuiApp app, const UiCommand cmd, ref ulong frameSeq,
    bool delegate(string target) @safe onNavigate = null) @safe
{
    UiCommandResult res;

    final switch (cmd.kind)
    {
    case UiCommandKind.clickAnchor:
        auto id = findAnchor(app.dew.ui.store, app.dew.root, cmd.anchorId);
        if (!id.valid)
        {
            res.accepted = false;
            res.message = "Anchor not found: " ~ cmd.anchorId;
            res.frameSeq = frameSeq;
            return res;
        }
        const n = app.dew.ui.store[id];
        const cx = n.x + n.w * 0.5f;
        const cy = n.y + n.h * 0.5f;
        app.pointer(mouseDown(cx, cy));
        app.pointer(mouseUp(cx, cy));
        app.frame();
        frameSeq++;
        res.accepted = true;
        res.message = "clicked " ~ cmd.anchorId;
        res.frameSeq = frameSeq;
        return res;

    case UiCommandKind.clickPoint:
        app.pointer(mouseDown(cmd.x, cmd.y));
        app.pointer(mouseUp(cmd.x, cmd.y));
        app.frame();
        frameSeq++;
        res.accepted = true;
        res.message = "clicked point";
        res.frameSeq = frameSeq;
        return res;

    case UiCommandKind.typeText:
        if (cmd.anchorId.length)
        {
            auto id = findAnchor(app.dew.ui.store, app.dew.root, cmd.anchorId);
            if (!id.valid)
            {
                res.accepted = false;
                res.message = "Anchor not found: " ~ cmd.anchorId;
                res.frameSeq = frameSeq;
                return res;
            }
            const n = app.dew.ui.store[id];
            const cx = n.x + n.w * 0.5f;
            const cy = n.y + n.h * 0.5f;
            app.pointer(mouseDown(cx, cy));
            app.pointer(mouseUp(cx, cy));
            app.dew.focus(id);
        }
        app.textInput(textInput(cmd.text));
        app.frame();
        frameSeq++;
        res.accepted = true;
        res.message = "typed text";
        res.frameSeq = frameSeq;
        return res;

    case UiCommandKind.pressKey:
        app.key(decodeKey(cmd));
        app.frame();
        frameSeq++;
        res.accepted = true;
        res.message = "pressed key " ~ cmd.text;
        res.frameSeq = frameSeq;
        return res;

    case UiCommandKind.setViewport:
        if (cmd.x <= 0 || cmd.y <= 0)
        {
            res.accepted = false;
            res.message = "Viewport dimensions must be positive";
            res.frameSeq = frameSeq;
            return res;
        }
        app.resize(cmd.x, cmd.y);
        app.frame();
        frameSeq++;
        res.accepted = true;
        res.message = "viewport resized";
        res.frameSeq = frameSeq;
        return res;

    case UiCommandKind.setTheme:
        const mode = cmd.text.toLower.strip;
        if (mode == "dark")
            app.theme.reset(ThemeMode.dark);
        else if (mode == "light")
            app.theme.reset(ThemeMode.light);
        else
        {
            res.accepted = false;
            res.message = "Unknown theme mode: " ~ cmd.text;
            res.frameSeq = frameSeq;
            return res;
        }
        app.requestRebuild();
        app.frame();
        frameSeq++;
        res.accepted = true;
        res.message = "theme set to " ~ mode;
        res.frameSeq = frameSeq;
        return res;

    case UiCommandKind.setInspector:
        const v = cmd.text.toLower.strip;
        app.inspectorEnabled = (v == "on" || v == "true" || v == "1");
        app.frame();
        frameSeq++;
        res.accepted = true;
        res.message = app.inspectorEnabled ? "inspector enabled" : "inspector disabled";
        res.frameSeq = frameSeq;
        return res;

    case UiCommandKind.navigate:
        if (onNavigate is null)
        {
            res.accepted = false;
            res.message = "No navigate handler bound";
            res.frameSeq = frameSeq;
            return res;
        }
        const ok = onNavigate(cmd.text);
        if (ok)
        {
            app.frame();
            frameSeq++;
        }
        res.accepted = ok;
        res.message = ok ? ("navigated to " ~ cmd.text) : ("navigation rejected: " ~ cmd.text);
        res.frameSeq = frameSeq;
        return res;

    case UiCommandKind.requestFrame:
        app.frame();
        frameSeq++;
        res.accepted = true;
        res.message = "frame rendered";
        res.frameSeq = frameSeq;
        return res;

    case UiCommandKind.unspecified:
        res.accepted = false;
        res.message = "Unspecified UiCommandKind";
        res.frameSeq = frameSeq;
        return res;
    }
}

/// Bindable probe adapter wrapping a `DuiApp` pointer for `protorpc.probe.UiProbeService`.
struct DuiProbeBridge
{
    DuiApp* app;
    ulong frameSeq;
    bool delegate(string target) @safe onNavigate;

    UiSnapshot probeSnapshot() @safe
    {
        if (app is null)
            return UiSnapshot.init;
        return snapshotDuiApp(*app, frameSeq);
    }

    UiCommandResult probeDispatch(const UiCommand cmd) @safe
    {
        if (app is null)
            return UiCommandResult(false, "No DuiApp attached", frameSeq);
        return dispatchDuiCommand(*app, cmd, frameSeq, onNavigate);
    }

    UiProbeService makeService() @safe
    {
        const title = app !is null ? app.dew.title : "dui";
        const ver = app !is null ? app.dew.versionLabel.strip : "";
        return new UiProbeService(title, ver, &probeSnapshot, &probeDispatch);
    }

    mixin AssertTestableUi!DuiProbeBridge;
}

/// Hosts a `UiProbeService` on `mem://` and (when remote control is enabled) OS IPC or gRPC/TCP.
class DuiProbeHost
{
    private RpcDispatcher dispatcher;
    private string memName;
    private string activeEndpoint;
    private bool started;

    static if (uiRemoteControlEnabled)
    {
        import protorpc.grpc : GrpcTcpServer;

        private TcpRpcServer tcpServer;
        private GrpcTcpServer grpcServer;
        version (Windows)
            private PipeServer pipeServer;
        version (Posix)
            private UnixServer unixServer;
    }

    this(UiProbeService service) @safe
    {
        dispatcher = new RpcDispatcher();
        service.bind(dispatcher);
    }

    /// Start listening on `mem://`, `pipe://` (Windows), `unix://` (POSIX), `tcp://`, or `grpc://`.
    string start(string rawUri) @trusted
    {
        stop();
        const uri = parseEndpointUri(rawUri);
        if (!uri.valid)
            throw new Exception("Invalid probe URI: " ~ rawUri);

        if (uri.kind == TransportKind.mem)
        {
            memName = uri.target;
            registerMemEndpoint(memName, dispatcher);
            activeEndpoint = "mem://" ~ memName;
            started = true;
            return activeEndpoint;
        }

        static if (!uiRemoteControlEnabled)
        {
            throw new Exception("Remote/IPC probe transport disabled by DewNoRemote/ProtorpcNoNetwork: " ~ rawUri);
        }
        else
        {
            final switch (uri.kind)
            {
            case TransportKind.mem:
                assert(false);

            case TransportKind.namedPipe:
                version (Windows)
                {
                    pipeServer = new PipeServer(uri.target, dispatcher);
                    pipeServer.startBackground();
                    activeEndpoint = "pipe://" ~ uri.target;
                    started = true;
                    return activeEndpoint;
                }
                else
                    throw new Exception("pipe:// is only supported on Windows");

            case TransportKind.unixSocket:
                version (Posix)
                {
                    unixServer = new UnixServer(uri.target, dispatcher);
                    unixServer.startBackground();
                    activeEndpoint = "unix://" ~ uri.target;
                    started = true;
                    return activeEndpoint;
                }
                else
                    throw new Exception("unix:// is only supported on POSIX systems");

            case TransportKind.tcp:
                tcpServer = new TcpRpcServer(uri.target, uri.port, dispatcher);
                tcpServer.startBackground();
                activeEndpoint = "tcp://" ~ uri.target ~ ":" ~ to!string(tcpServer.boundPort);
                started = true;
                return activeEndpoint;

            case TransportKind.grpc:
                grpcServer = new GrpcTcpServer(uri.target, uri.port, dispatcher);
                grpcServer.startBackground();
                activeEndpoint = "grpc://" ~ uri.target ~ ":" ~ to!string(grpcServer.boundPort);
                started = true;
                return activeEndpoint;

            case TransportKind.auto_:
                version (Windows)
                {
                    pipeServer = new PipeServer(uri.target, dispatcher);
                    pipeServer.startBackground();
                    activeEndpoint = "pipe://" ~ uri.target;
                }
                else version (Posix)
                {
                    unixServer = new UnixServer(uri.target, dispatcher);
                    unixServer.startBackground();
                    activeEndpoint = "unix://" ~ uri.target;
                }
                else
                {
                    memName = uri.target;
                    registerMemEndpoint(memName, dispatcher);
                    activeEndpoint = "mem://" ~ memName;
                }
                started = true;
                return activeEndpoint;
            }
        }
    }

    string boundEndpoint() const @safe pure nothrow
    {
        return activeEndpoint;
    }

    void stop() @trusted
    {
        if (!started)
            return;
        if (memName.length)
        {
            unregisterMemEndpoint(memName);
            memName = "";
        }
        static if (uiRemoteControlEnabled)
        {
            if (tcpServer !is null)
            {
                tcpServer.stop();
                tcpServer = null;
            }
            if (grpcServer !is null)
            {
                grpcServer.stop();
                grpcServer = null;
            }
            version (Windows)
            {
                if (pipeServer !is null)
                {
                    pipeServer.stop();
                    pipeServer = null;
                }
            }
            version (Posix)
            {
                if (unixServer !is null)
                {
                    unixServer.stop();
                    unixServer = null;
                }
            }
        }
        activeEndpoint = "";
        started = false;
    }
}

unittest
{
    import dui.state : State;
    import protorpc.router : connect;
    import std.format : format;

    State!int clicks = State!int(0);
    DuiApp app;
    app.dew.title = "dui-probe-test";
    app.bind(clicks);
    app.init((ref UiBuilder ui) {
        return VStack(
            Text(format("clicks=%s", clicks.value)).fontSize(14),
            Button("Increment").anchorId("counter.inc").touchFriendly().onClick(() {
                clicks = clicks.value + 1;
            })
        ).spacing(8).padding(12);
    }, new SoftwareBackend(320, 240));
    app.dew.resize(320, 240);
    app.frame();

    DuiProbeBridge bridge;
    bridge.app = &app;

    auto host = new DuiProbeHost(bridge.makeService());
    host.start("mem://dui-probe-ut");
    scope (exit)
        host.stop();

    auto client = new UiProbeClient(connect("mem://dui-probe-ut"));

    ProbePingResponse pingResp;
    assert(client.ping(pingResp).isOk);
    assert(pingResp.appTitle == "dui-probe-test");

    UiSnapshot snap;
    assert(client.getSnapshot(snap).isOk);
    assert(snap.themeMode == "light");
    assert(snap.root.children.length == 2);

    UiCommandResult clickRes;
    assert(client.clickAnchor("counter.inc", clickRes).isOk);
    assert(clickRes.accepted);
    assert(clicks.value == 1);

    UiCommand themeCmd;
    themeCmd.kind = UiCommandKind.setTheme;
    themeCmd.text = "dark";
    UiCommandResult themeRes;
    assert(client.dispatch(themeCmd, themeRes).isOk);
    assert(themeRes.accepted);
    assert(app.theme.mode == ThemeMode.dark);

    UiCommand inspCmd;
    inspCmd.kind = UiCommandKind.setInspector;
    inspCmd.text = "on";
    UiCommandResult inspRes;
    assert(client.dispatch(inspCmd, inspRes).isOk);
    assert(inspRes.accepted);
    assert(app.inspectorEnabled);

    AuditLayoutResponse auditResp;
    assert(client.auditLayout(auditResp).isOk);

    static if (uiRemoteControlEnabled)
    {
        version (Windows)
        {
            import core.thread : Thread;
            import core.time : msecs;
            import std.process : thisProcessID;

            const pipeName = "dui-probe-ut-" ~ to!string(thisProcessID);
            auto pipeHost = new DuiProbeHost(bridge.makeService());
            pipeHost.start("pipe://" ~ pipeName);
            scope (exit)
                pipeHost.stop();
            Thread.sleep(50.msecs);

            auto tr = connect("auto://" ~ pipeName);
            assert(tr.isLocal());
            auto pipeClient = new UiProbeClient(tr);
            ProbePingResponse pp;
            auto ppRes = pipeClient.ping(pp);
            assert(ppRes.isOk, "pipe ping failed: " ~ ppRes.message);
            assert(pp.appTitle == "dui-probe-test");
            UiSnapshot ps;
            auto psRes = pipeClient.getSnapshot(ps);
            assert(psRes.isOk, "pipe snapshot failed: " ~ psRes.message);
            assert(ps.themeMode == "dark");
        }
    }
}
