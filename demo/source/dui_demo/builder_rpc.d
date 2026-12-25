/// Multi-transport Protobuf/gRPC IPC service and CLI client for DUI Demo Builder (`dui.builder.v1.BuilderService`).
/// Mirrors `demo/proto/dui_builder.proto` field numbers identically and shares the `RpcDispatcher`
/// with `dui.probe.UiProbeService`.
module dui_demo.builder_rpc;

import dui;
import dui_demo.builder_io;
import dui_demo.builder_model;
import dui_demo.state;
import protorpc;
import std.conv : to;
import std.json;
import std.stdio : writeln, stderr;
import std.string : strip, toLower;

version (Windows)
    enum string defaultBuilderEndpoint = "pipe://dui-demo-builder";
else
    enum string defaultBuilderEndpoint = "unix:///tmp/dui-demo-builder.sock";

enum string methodGetState = "/dui.builder.v1.BuilderService/GetState";
enum string methodListPalette = "/dui.builder.v1.BuilderService/ListPalette";
enum string methodAddNode = "/dui.builder.v1.BuilderService/AddNode";
enum string methodUpdateProps = "/dui.builder.v1.BuilderService/UpdateProps";
enum string methodMoveNode = "/dui.builder.v1.BuilderService/MoveNode";
enum string methodDeleteNode = "/dui.builder.v1.BuilderService/DeleteNode";
enum string methodSelectNode = "/dui.builder.v1.BuilderService/SelectNode";
enum string methodSetEditorMode = "/dui.builder.v1.BuilderService/SetEditorMode";
enum string methodUndo = "/dui.builder.v1.BuilderService/Undo";
enum string methodRedo = "/dui.builder.v1.BuilderService/Redo";
enum string methodLoadDocument = "/dui.builder.v1.BuilderService/LoadDocument";
enum string methodExportDocument = "/dui.builder.v1.BuilderService/ExportDocument";
enum string methodSaveFile = "/dui.builder.v1.BuilderService/SaveFile";

// ---------------------------------------------------------------------------
// Wire messages matching demo/proto/dui_builder.proto field numbers
// ---------------------------------------------------------------------------

struct RpcEmpty
{
    mixin AssertValidProtoSchema!RpcEmpty;
}

struct PropEntry
{
    @protoField(1) string key;
    @protoField(2) string value;
    mixin AssertValidProtoSchema!PropEntry;
}

struct PropSpecMsg
{
    @protoField(1) string key;
    @protoField(2) string label;
    @protoField(3) string kind;
    @protoField(4) string defaultValue;
    @protoField(5) string[] enumValues;
    @protoField(6) double minVal;
    @protoField(7) double maxVal;
    @protoField(8) double step;
    mixin AssertValidProtoSchema!PropSpecMsg;
}

struct ComponentSpecMsg
{
    @protoField(1) string type;
    @protoField(2) string displayName;
    @protoField(3) string category;
    @protoField(4) bool isCanvas;
    @protoField(5) PropSpecMsg[] props;
    mixin AssertValidProtoSchema!ComponentSpecMsg;
}

struct BuilderNodeMsg
{
    @protoField(1) string id;
    @protoField(2) string type;
    @protoField(3) string displayName;
    @protoField(4) bool isCanvas;
    @protoField(5) string parentId;
    @protoField(6) string[] childIds;
    @protoField(7) PropEntry[] props;
    @protoField(8) bool hidden;
    mixin AssertValidProtoSchema!BuilderNodeMsg;
}

struct BuilderStateResponse
{
    @protoField(1) string appMode;
    @protoField(2) string editorMode;
    @protoField(3) string stageTab;
    @protoField(4) string viewport;
    @protoField(5) string rootId;
    @protoField(6) string selectedNodeId;
    @protoField(7) BuilderNodeMsg[] nodes;
    @protoField(8) ulong revision;
    @protoField(9) bool isNewUnsaved;
    @protoField(10) uint unsavedChangeCount;
    @protoField(11) bool savePromptOpen;
    @protoField(12) bool silenceSavePrompt;
    @protoField(13) string filePath;
    @protoField(14) bool canUndo;
    @protoField(15) bool canRedo;
    @protoField(16) string themeMode;
    mixin AssertValidProtoSchema!BuilderStateResponse;
}

struct PaletteResponse
{
    @protoField(1) ComponentSpecMsg[] items;
    mixin AssertValidProtoSchema!PaletteResponse;
}

struct AddNodeRequest
{
    @protoField(1) string parentId;
    @protoField(2) string type;
    @protoField(3) int index = -1;
    @protoField(4) string displayName;
    @protoField(5) PropEntry[] props;
    mixin AssertValidProtoSchema!AddNodeRequest;
}

struct UpdatePropsRequest
{
    @protoField(1) string nodeId;
    @protoField(2) PropEntry[] props;
    @protoField(3) string displayName;
    @protoField(4) bool hasHidden;
    @protoField(5) bool hidden;
    @protoField(6) bool hasIsCanvas;
    @protoField(7) bool isCanvas;
    mixin AssertValidProtoSchema!UpdatePropsRequest;
}

struct MoveNodeRequest
{
    @protoField(1) string nodeId;
    @protoField(2) string targetParentId;
    @protoField(3) int index = -1;
    mixin AssertValidProtoSchema!MoveNodeRequest;
}

struct DeleteNodeRequest
{
    @protoField(1) string nodeId;
    mixin AssertValidProtoSchema!DeleteNodeRequest;
}

struct SelectNodeRequest
{
    @protoField(1) string nodeId;
    mixin AssertValidProtoSchema!SelectNodeRequest;
}

struct SetEditorModeRequest
{
    @protoField(1) string appMode;
    @protoField(2) string editorMode;
    @protoField(3) string stageTab;
    @protoField(4) string viewport;
    @protoField(5) string themeMode;
    mixin AssertValidProtoSchema!SetEditorModeRequest;
}

struct LoadDocumentRequest
{
    @protoField(1) string format;
    @protoField(2) string content;
    @protoField(3) string filePath;
    @protoField(4) bool isNewUnsaved;
    mixin AssertValidProtoSchema!LoadDocumentRequest;
}

struct ExportDocumentRequest
{
    @protoField(1) string format;
    mixin AssertValidProtoSchema!ExportDocumentRequest;
}

struct ExportDocumentResponse
{
    @protoField(1) bool ok;
    @protoField(2) string format;
    @protoField(3) string content;
    @protoField(4) string message;
    mixin AssertValidProtoSchema!ExportDocumentResponse;
}

struct SaveFileRequest
{
    @protoField(1) string filePath;
    @protoField(2) string format;
    mixin AssertValidProtoSchema!SaveFileRequest;
}

struct BuilderMutationResponse
{
    @protoField(1) bool ok;
    @protoField(2) string message;
    @protoField(3) string nodeId;
    @protoField(4) ulong revision;
    @protoField(5) uint unsavedChangeCount;
    @protoField(6) bool savePromptOpen;
    mixin AssertValidProtoSchema!BuilderMutationResponse;
}

// ---------------------------------------------------------------------------
// Conversion helpers
// ---------------------------------------------------------------------------

private string appModeStr(AppMode m) @safe pure nothrow
{
    final switch (m)
    {
    case AppMode.launcher: return "launcher";
    case AppMode.demo: return "demo";
    case AppMode.builder: return "builder";
    }
}

private string propKindStr(PropKind k) @safe pure nothrow
{
    final switch (k)
    {
    case PropKind.str: return "str";
    case PropKind.num: return "num";
    case PropKind.boolean: return "boolean";
    case PropKind.enumChoice: return "enumChoice";
    case PropKind.color: return "color";
    }
}

private string[string] entriesToMap(const PropEntry[] entries) @safe
{
    string[string] map;
    foreach (ref e; entries)
        map[e.key] = e.value;
    return map;
}

BuilderStateResponse snapshotBuilderState(DemoAppState state) @safe
{
    BuilderStateResponse resp;
    if (state is null)
        return resp;
    resp.appMode = appModeStr(state.mode);
    resp.editorMode = state.builder.previewMode ? "preview" : "edit";
    resp.stageTab = state.builder.stageTab;
    resp.viewport = state.builder.viewport;
    resp.rootId = state.builder.doc.rootId;
    resp.selectedNodeId = state.builder.selectedId;
    resp.revision = state.builder.doc.revision;
    resp.isNewUnsaved = state.builder.isNewUnsaved;
    resp.unsavedChangeCount = state.builder.unsavedChangeCount;
    resp.savePromptOpen = state.builder.savePromptOpen;
    resp.silenceSavePrompt = state.builder.silenceSavePrompt;
    resp.filePath = state.builder.filePath;
    resp.canUndo = state.builder.history.canUndo();
    resp.canRedo = state.builder.history.canRedo();
    resp.themeMode = state.isDark ? "dark" : "light";

    // Stable preorder emit starting from root
    void emit(string id) @safe
    {
        auto p = id in state.builder.doc.nodes;
        if (p is null)
            return;
        BuilderNodeMsg m;
        m.id = p.id;
        m.type = p.type;
        m.displayName = p.displayName;
        m.isCanvas = p.isCanvas;
        m.parentId = p.parentId;
        m.childIds = p.childIds.dup;
        m.hidden = p.hidden;
        foreach (k, v; p.props)
            m.props ~= PropEntry(k, v);
        resp.nodes ~= m;
        foreach (cid; p.childIds)
            emit(cid);
    }

    emit(state.builder.doc.rootId);
    return resp;
}

PaletteResponse buildPaletteResponse() @safe
{
    PaletteResponse resp;
    foreach (ref spec; builderPalette)
    {
        ComponentSpecMsg cs;
        cs.type = spec.type;
        cs.displayName = spec.displayName;
        cs.category = spec.category;
        cs.isCanvas = spec.isCanvas;
        foreach (ref p; spec.props)
        {
            PropSpecMsg ps;
            ps.key = p.key;
            ps.label = p.label;
            ps.kind = propKindStr(p.kind);
            ps.defaultValue = p.defaultValue;
            foreach (ev; p.enumValues)
                ps.enumValues ~= ev;
            ps.minVal = p.minVal;
            ps.maxVal = p.maxVal;
            ps.step = p.step;
            cs.props ~= ps;
        }
        resp.items ~= cs;
    }
    return resp;
}

/// Bindable service wiring `dui.builder.v1.BuilderService` directly onto the live in-memory `DemoAppState`.
final class BuilderRpcService
{
    DemoAppState state;
    DuiApp* duiApp;
    /// Optional UI-thread marshaler for live GUI hosts (`PostMessageW` + wait).
    void delegate(void delegate() @trusted) @trusted uiMarshal;

    this(DemoAppState state, DuiApp* duiApp = null) @safe
    {
        this.state = state;
        this.duiApp = duiApp;
    }

    private void runOnUi(void delegate() @trusted fn) @trusted
    {
        if (uiMarshal !is null)
            uiMarshal(fn);
        else
            fn();
    }

    private void fillMutStats(ref BuilderMutationResponse resp, bool ok, string msg, string nodeId = "") @safe
    {
        resp.ok = ok;
        resp.message = msg;
        resp.nodeId = nodeId;
        if (state !is null)
        {
            resp.revision = state.builder.doc.revision;
            resp.unsavedChangeCount = state.builder.unsavedChangeCount;
            resp.savePromptOpen = state.builder.savePromptOpen;
        }
    }

    private void notifyChanged() @trusted
    {
        if (duiApp !is null)
            duiApp.requestRebuild();
        if (state !is null && state.onRequestRebuild !is null)
            state.onRequestRebuild();
    }

    void bind(RpcDispatcher dispatcher) @trusted
    {
        registerProto!(RpcEmpty, BuilderStateResponse)(dispatcher, methodGetState,
            (const ref RpcEmpty, out BuilderStateResponse resp) @trusted {
                runOnUi(() @trusted {
                    resp = snapshotBuilderState(state);
                });
                return RpcResult.ok();
            });

        registerProto!(RpcEmpty, PaletteResponse)(dispatcher, methodListPalette,
            (const ref RpcEmpty, out PaletteResponse resp) @safe {
                resp = buildPaletteResponse();
                return RpcResult.ok();
            });

        registerProto!(AddNodeRequest, BuilderMutationResponse)(dispatcher, methodAddNode,
            (const ref AddNodeRequest req, out BuilderMutationResponse resp) @trusted {
                runOnUi(() @trusted {
                    auto id = state.builder.addNode(req.parentId, req.type, req.index,
                        req.displayName, entriesToMap(req.props));
                    fillMutStats(resp, id.length > 0, state.builder.statusMessage, id);
                    if (id.length > 0)
                        notifyChanged();
                });
                return RpcResult.ok();
            });

        registerProto!(UpdatePropsRequest, BuilderMutationResponse)(dispatcher, methodUpdateProps,
            (const ref UpdatePropsRequest req, out BuilderMutationResponse resp) @trusted {
                runOnUi(() @trusted {
                    const ok = state.builder.updateProps(req.nodeId, entriesToMap(req.props),
                        req.displayName, req.hasHidden, req.hidden, req.hasIsCanvas, req.isCanvas);
                    fillMutStats(resp, ok, ok ? state.builder.statusMessage : ("Node not found: " ~ req.nodeId), req.nodeId);
                    if (ok)
                        notifyChanged();
                });
                return RpcResult.ok();
            });

        registerProto!(MoveNodeRequest, BuilderMutationResponse)(dispatcher, methodMoveNode,
            (const ref MoveNodeRequest req, out BuilderMutationResponse resp) @trusted {
                runOnUi(() @trusted {
                    const ok = state.builder.moveNode(req.nodeId, req.targetParentId, req.index);
                    fillMutStats(resp, ok, ok ? state.builder.statusMessage : "Invalid move target", req.nodeId);
                    if (ok)
                        notifyChanged();
                });
                return RpcResult.ok();
            });

        registerProto!(DeleteNodeRequest, BuilderMutationResponse)(dispatcher, methodDeleteNode,
            (const ref DeleteNodeRequest req, out BuilderMutationResponse resp) @trusted {
                runOnUi(() @trusted {
                    const ok = state.builder.deleteNode(req.nodeId);
                    fillMutStats(resp, ok, ok ? state.builder.statusMessage : "Cannot delete node", req.nodeId);
                    if (ok)
                        notifyChanged();
                });
                return RpcResult.ok();
            });

        registerProto!(SelectNodeRequest, BuilderMutationResponse)(dispatcher, methodSelectNode,
            (const ref SelectNodeRequest req, out BuilderMutationResponse resp) @trusted {
                runOnUi(() @trusted {
                    const ok = state.builder.doc.hasNode(req.nodeId);
                    if (ok)
                    {
                        state.builder.selectedId = req.nodeId;
                        notifyChanged();
                    }
                    fillMutStats(resp, ok, ok ? ("Selected " ~ req.nodeId) : ("Node not found: " ~ req.nodeId), req.nodeId);
                });
                return RpcResult.ok();
            });

        registerProto!(SetEditorModeRequest, BuilderMutationResponse)(dispatcher, methodSetEditorMode,
            (const ref SetEditorModeRequest req, out BuilderMutationResponse resp) @trusted {
                runOnUi(() @trusted {
                    if (req.appMode.length)
                    {
                        switch (req.appMode.toLower.strip)
                        {
                        case "launcher": state.mode = AppMode.launcher; break;
                        case "demo": state.mode = AppMode.demo; break;
                        case "builder": state.mode = AppMode.builder; break;
                        default: break;
                        }
                    }
                    if (req.editorMode.length)
                        state.builder.previewMode = (req.editorMode.toLower.strip == "preview");
                    if (req.stageTab.length)
                    {
                        const st = req.stageTab.toLower.strip;
                        if (st == "canvas" || st == "code")
                            state.builder.stageTab = st;
                    }
                    if (req.viewport.length)
                    {
                        const vp = req.viewport.toLower.strip;
                        if (vp == "fluid" || vp == "desktop" || vp == "tablet" || vp == "phone")
                            state.builder.viewport = vp;
                    }
                    if (req.themeMode.length)
                    {
                        const tm = req.themeMode.toLower.strip;
                        state.isDark = (tm == "dark");
                        if (duiApp !is null)
                            duiApp.theme.reset(state.isDark ? ThemeMode.dark : ThemeMode.light);
                        if (state.onThemeSync !is null)
                            state.onThemeSync();
                    }
                    notifyChanged();
                    fillMutStats(resp, true, "Mode updated");
                });
                return RpcResult.ok();
            });

        registerProto!(RpcEmpty, BuilderMutationResponse)(dispatcher, methodUndo,
            (const ref RpcEmpty, out BuilderMutationResponse resp) @trusted {
                runOnUi(() @trusted {
                    const ok = state.builder.undo();
                    fillMutStats(resp, ok, ok ? state.builder.statusMessage : "Nothing to undo");
                    if (ok)
                        notifyChanged();
                });
                return RpcResult.ok();
            });

        registerProto!(RpcEmpty, BuilderMutationResponse)(dispatcher, methodRedo,
            (const ref RpcEmpty, out BuilderMutationResponse resp) @trusted {
                runOnUi(() @trusted {
                    const ok = state.builder.redo();
                    fillMutStats(resp, ok, ok ? state.builder.statusMessage : "Nothing to redo");
                    if (ok)
                        notifyChanged();
                });
                return RpcResult.ok();
            });

        registerProto!(LoadDocumentRequest, BuilderMutationResponse)(dispatcher, methodLoadDocument,
            (const ref LoadDocumentRequest req, out BuilderMutationResponse resp) @trusted {
                runOnUi(() @trusted {
                    BuilderDocument doc;
                    string err;
                    const fmt = req.format.length ? req.format : inferDocFormat(req.filePath);
                    if (!loadDocumentFromString(fmt, req.content, doc, err))
                    {
                        fillMutStats(resp, false, err);
                        return;
                    }
                    state.builder.doc = doc;
                    state.builder.history.clear();
                    state.builder.selectedId = doc.rootId;
                    state.builder.filePath = req.filePath;
                    state.builder.isNewUnsaved = req.isNewUnsaved;
                    state.builder.unsavedChangeCount = 0;
                    state.builder.savePromptOpen = false;
                    state.builder.savePromptDismissed = false;
                    state.builder.hasDirtyChanges = false;
                    state.builder.statusMessage = req.filePath.length ? ("Loaded " ~ req.filePath) : "Loaded document";
                    state.mode = AppMode.builder;
                    notifyChanged();
                    fillMutStats(resp, true, state.builder.statusMessage, doc.rootId);
                });
                return RpcResult.ok();
            });

        registerProto!(ExportDocumentRequest, ExportDocumentResponse)(dispatcher, methodExportDocument,
            (const ref ExportDocumentRequest req, out ExportDocumentResponse resp) @trusted {
                runOnUi(() @trusted {
                    const fmt = req.format.length ? req.format.toLower.strip : "kdl";
                    resp.ok = true;
                    resp.format = fmt;
                    resp.content = exportDocumentToString(state.builder.doc, fmt);
                    resp.message = "exported " ~ fmt;
                });
                return RpcResult.ok();
            });

        registerProto!(SaveFileRequest, BuilderMutationResponse)(dispatcher, methodSaveFile,
            (const ref SaveFileRequest req, out BuilderMutationResponse resp) @trusted {
                runOnUi(() @trusted {
                    const path = req.filePath.length ? req.filePath : state.builder.filePath;
                    if (!path.length)
                    {
                        fillMutStats(resp, false, "No file path specified");
                        return;
                    }
                    string err;
                    if (!saveDocumentToFile(state.builder.doc, path, req.format, err))
                    {
                        fillMutStats(resp, false, err);
                        return;
                    }
                    state.builder.markSaved(path);
                    notifyChanged();
                    fillMutStats(resp, true, "Saved " ~ path);
                });
                return RpcResult.ok();
            });
    }
}

/// Hosts BOTH `BuilderService` and `dui.probe.UiProbeService` on one shared multi-transport endpoint.
final class DuiDemoRpcHost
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

    this(BuilderRpcService builderSvc, UiProbeService probeSvc = null) @trusted
    {
        dispatcher = new RpcDispatcher();
        builderSvc.bind(dispatcher);
        if (probeSvc !is null)
            probeSvc.bind(dispatcher);
    }

    string start(string rawUri) @trusted
    {
        stop();
        EndpointUri uri;
        if (rawUri.length > 9 && rawUri[0 .. 7] == "grpc://" && rawUri[$ - 2 .. $] == ":0")
        {
            uri.kind = TransportKind.grpc;
            uri.raw = rawUri;
            uri.target = rawUri[7 .. $ - 2];
            uri.port = 0;
            uri.valid = uri.target.length > 0;
        }
        else if (rawUri.length > 8 && rawUri[0 .. 6] == "tcp://" && rawUri[$ - 2 .. $] == ":0")
        {
            uri.kind = TransportKind.tcp;
            uri.raw = rawUri;
            uri.target = rawUri[6 .. $ - 2];
            uri.port = 0;
            uri.valid = uri.target.length > 0;
        }
        else
        {
            uri = parseEndpointUri(rawUri);
        }
        if (!uri.valid)
            throw new Exception("Invalid RPC endpoint URI: " ~ rawUri);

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
            throw new Exception("Remote/IPC transport disabled in minimal build: " ~ rawUri);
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

/// Thin client for `dui.builder.v1.BuilderService` over any `protorpc` transport.
final class BuilderRpcClient
{
    string endpointUri;

    this(string endpointUri = defaultBuilderEndpoint) @safe pure nothrow
    {
        this.endpointUri = endpointUri;
    }

    RpcResult call(Req, Resp)(string method, const ref Req req, out Resp resp) @trusted
    {
        auto t = connect(endpointUri);
        scope (exit) t.close();
        return callProto!(Req, Resp)(t, method, req, resp);
    }

    RpcResult getState(out BuilderStateResponse resp) @trusted
    {
        RpcEmpty empty;
        return call(methodGetState, empty, resp);
    }

    RpcResult listPalette(out PaletteResponse resp) @trusted
    {
        RpcEmpty empty;
        return call(methodListPalette, empty, resp);
    }

    RpcResult addNode(const AddNodeRequest req, out BuilderMutationResponse resp) @trusted
    {
        return call(methodAddNode, req, resp);
    }

    RpcResult updateProps(const UpdatePropsRequest req, out BuilderMutationResponse resp) @trusted
    {
        return call(methodUpdateProps, req, resp);
    }

    RpcResult moveNode(const MoveNodeRequest req, out BuilderMutationResponse resp) @trusted
    {
        return call(methodMoveNode, req, resp);
    }

    RpcResult deleteNode(string nodeId, out BuilderMutationResponse resp) @trusted
    {
        DeleteNodeRequest req;
        req.nodeId = nodeId;
        return call(methodDeleteNode, req, resp);
    }

    RpcResult selectNode(string nodeId, out BuilderMutationResponse resp) @trusted
    {
        SelectNodeRequest req;
        req.nodeId = nodeId;
        return call(methodSelectNode, req, resp);
    }

    RpcResult setEditorMode(const SetEditorModeRequest req, out BuilderMutationResponse resp) @trusted
    {
        return call(methodSetEditorMode, req, resp);
    }

    RpcResult undo(out BuilderMutationResponse resp) @trusted
    {
        RpcEmpty empty;
        return call(methodUndo, empty, resp);
    }

    RpcResult redo(out BuilderMutationResponse resp) @trusted
    {
        RpcEmpty empty;
        return call(methodRedo, empty, resp);
    }

    RpcResult loadDocument(const LoadDocumentRequest req, out BuilderMutationResponse resp) @trusted
    {
        return call(methodLoadDocument, req, resp);
    }

    RpcResult exportDocument(string fmt, out ExportDocumentResponse resp) @trusted
    {
        ExportDocumentRequest req;
        req.format = fmt;
        return call(methodExportDocument, req, resp);
    }

    RpcResult saveFile(string filePath, string fmt, out BuilderMutationResponse resp) @trusted
    {
        SaveFileRequest req;
        req.filePath = filePath;
        req.format = fmt;
        return call(methodSaveFile, req, resp);
    }
}

private JSONValue stateToJson(const ref BuilderStateResponse s) @trusted
{
    JSONValue[string] m;
    m["appMode"] = JSONValue(s.appMode);
    m["editorMode"] = JSONValue(s.editorMode);
    m["stageTab"] = JSONValue(s.stageTab);
    m["viewport"] = JSONValue(s.viewport);
    m["rootId"] = JSONValue(s.rootId);
    m["selectedNodeId"] = JSONValue(s.selectedNodeId);
    m["revision"] = JSONValue(s.revision);
    m["isNewUnsaved"] = JSONValue(s.isNewUnsaved);
    m["unsavedChangeCount"] = JSONValue(s.unsavedChangeCount);
    m["savePromptOpen"] = JSONValue(s.savePromptOpen);
    m["silenceSavePrompt"] = JSONValue(s.silenceSavePrompt);
    m["filePath"] = JSONValue(s.filePath);
    m["canUndo"] = JSONValue(s.canUndo);
    m["canRedo"] = JSONValue(s.canRedo);
    m["themeMode"] = JSONValue(s.themeMode);
    JSONValue[] narr;
    foreach (ref n; s.nodes)
    {
        JSONValue[string] jn;
        jn["id"] = JSONValue(n.id);
        jn["type"] = JSONValue(n.type);
        jn["displayName"] = JSONValue(n.displayName);
        jn["isCanvas"] = JSONValue(n.isCanvas);
        jn["parentId"] = JSONValue(n.parentId);
        jn["hidden"] = JSONValue(n.hidden);
        JSONValue[] kids;
        foreach (cid; n.childIds)
            kids ~= JSONValue(cid);
        jn["childIds"] = JSONValue(kids);
        JSONValue[string] props;
        foreach (ref pe; n.props)
            props[pe.key] = JSONValue(pe.value);
        jn["props"] = JSONValue(props);
        narr ~= JSONValue(jn);
    }
    m["nodes"] = JSONValue(narr);
    return JSONValue(m);
}

private JSONValue mutToJson(const ref BuilderMutationResponse mr) @trusted
{
    JSONValue[string] m;
    m["ok"] = JSONValue(mr.ok);
    m["message"] = JSONValue(mr.message);
    m["nodeId"] = JSONValue(mr.nodeId);
    m["revision"] = JSONValue(mr.revision);
    m["unsavedChangeCount"] = JSONValue(mr.unsavedChangeCount);
    m["savePromptOpen"] = JSONValue(mr.savePromptOpen);
    return JSONValue(m);
}

private void parsePropKv(string arg, ref PropEntry[] entries) @safe
{
    import std.string : indexOf;
    const eq = arg.indexOf('=');
    if (eq > 0)
        entries ~= PropEntry(arg[0 .. eq], arg[eq + 1 .. $]);
}

/// CLI handler for `dui-demo rpc <verb> [--endpoint=<uri>] [--json] ...`.
int runRpcCli(string[] args) @trusted
{
    if (!args.length)
    {
        stderr.writeln("Usage: dui-demo rpc <state|palette|add|update|move|delete|select|mode|undo|redo|export|load|save> [--endpoint=<uri>] [--json] ...");
        return 1;
    }
    const verb = args[0].toLower;
    string endpoint = defaultBuilderEndpoint;
    bool asJson;
    string[] pos;
    PropEntry[] kvProps;
    string parentId = "ROOT";
    string displayName;
    int index = -1;
    string fmt = "kdl";
    string appMode, editorMode, stageTab, viewport, themeMode;

    foreach (a; args[1 .. $])
    {
        if (a.length > 11 && a[0 .. 11] == "--endpoint=")
            endpoint = a[11 .. $];
        else if (a == "--json")
            asJson = true;
        else if (a.length > 9 && a[0 .. 9] == "--parent=")
            parentId = a[9 .. $];
        else if (a.length > 7 && a[0 .. 7] == "--name=")
            displayName = a[7 .. $];
        else if (a.length > 8 && a[0 .. 8] == "--index=")
            index = to!int(a[8 .. $]);
        else if (a.length > 9 && a[0 .. 9] == "--format=")
            fmt = a[9 .. $];
        else if (a.length > 7 && a[0 .. 7] == "--prop=")
            parsePropKv(a[7 .. $], kvProps);
        else if (a.length > 11 && a[0 .. 11] == "--app-mode=")
            appMode = a[11 .. $];
        else if (a.length > 14 && a[0 .. 14] == "--editor-mode=")
            editorMode = a[14 .. $];
        else if (a.length > 12 && a[0 .. 12] == "--stage-tab=")
            stageTab = a[12 .. $];
        else if (a.length > 11 && a[0 .. 11] == "--viewport=")
            viewport = a[11 .. $];
        else if (a.length > 8 && a[0 .. 8] == "--theme=")
            themeMode = a[8 .. $];
        else
            pos ~= a;
    }

    auto client = new BuilderRpcClient(endpoint);
    try
    {
        switch (verb)
        {
        case "state":
            BuilderStateResponse resp;
            auto r = client.getState(resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            if (asJson) writeln(stateToJson(resp).toPrettyString());
            else writeln("mode=", resp.appMode, " editor=", resp.editorMode, " nodes=", resp.nodes.length,
                " rev=", resp.revision, " unsaved=", resp.unsavedChangeCount, " savePrompt=", resp.savePromptOpen);
            return 0;

        case "palette":
            PaletteResponse resp;
            auto r = client.listPalette(resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            if (asJson)
            {
                JSONValue[] arr;
                foreach (ref it; resp.items)
                {
                    JSONValue[string] jm;
                    jm["type"] = JSONValue(it.type);
                    jm["displayName"] = JSONValue(it.displayName);
                    jm["category"] = JSONValue(it.category);
                    jm["isCanvas"] = JSONValue(it.isCanvas);
                    arr ~= JSONValue(jm);
                }
                writeln(JSONValue(arr).toPrettyString());
            }
            else
            {
                foreach (ref it; resp.items)
                    writeln(it.category, ": ", it.type, " (", it.displayName, ")", it.isCanvas ? " [canvas]" : "");
            }
            return 0;

        case "add":
            if (!pos.length) { stderr.writeln("Usage: dui-demo rpc add <Type> [--parent=<id>] [--prop=k=v]"); return 1; }
            AddNodeRequest req;
            req.parentId = parentId;
            req.type = pos[0];
            req.index = index;
            req.displayName = displayName;
            req.props = kvProps;
            BuilderMutationResponse resp;
            auto r = client.addNode(req, resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            writeln(asJson ? mutToJson(resp).toPrettyString() : (resp.ok ? ("added " ~ resp.nodeId) : resp.message));
            return resp.ok ? 0 : 1;

        case "update":
            if (!pos.length) { stderr.writeln("Usage: dui-demo rpc update <nodeId> --prop=k=v [...]"); return 1; }
            UpdatePropsRequest req;
            req.nodeId = pos[0];
            req.props = kvProps;
            req.displayName = displayName;
            BuilderMutationResponse resp;
            auto r = client.updateProps(req, resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            writeln(asJson ? mutToJson(resp).toPrettyString() : resp.message);
            return resp.ok ? 0 : 1;

        case "move":
            if (pos.length < 2) { stderr.writeln("Usage: dui-demo rpc move <nodeId> <targetParentId> [--index=N]"); return 1; }
            MoveNodeRequest req;
            req.nodeId = pos[0];
            req.targetParentId = pos[1];
            req.index = index;
            BuilderMutationResponse resp;
            auto r = client.moveNode(req, resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            writeln(asJson ? mutToJson(resp).toPrettyString() : resp.message);
            return resp.ok ? 0 : 1;

        case "delete":
            if (!pos.length) { stderr.writeln("Usage: dui-demo rpc delete <nodeId>"); return 1; }
            BuilderMutationResponse resp;
            auto r = client.deleteNode(pos[0], resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            writeln(asJson ? mutToJson(resp).toPrettyString() : resp.message);
            return resp.ok ? 0 : 1;

        case "select":
            if (!pos.length) { stderr.writeln("Usage: dui-demo rpc select <nodeId>"); return 1; }
            BuilderMutationResponse resp;
            auto r = client.selectNode(pos[0], resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            writeln(asJson ? mutToJson(resp).toPrettyString() : resp.message);
            return resp.ok ? 0 : 1;

        case "mode":
            SetEditorModeRequest req;
            req.appMode = appMode;
            req.editorMode = editorMode;
            req.stageTab = stageTab;
            req.viewport = viewport;
            req.themeMode = themeMode;
            BuilderMutationResponse resp;
            auto r = client.setEditorMode(req, resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            writeln(asJson ? mutToJson(resp).toPrettyString() : resp.message);
            return resp.ok ? 0 : 1;

        case "undo":
            BuilderMutationResponse resp;
            auto r = client.undo(resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            writeln(asJson ? mutToJson(resp).toPrettyString() : resp.message);
            return resp.ok ? 0 : 1;

        case "redo":
            BuilderMutationResponse resp;
            auto r = client.redo(resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            writeln(asJson ? mutToJson(resp).toPrettyString() : resp.message);
            return resp.ok ? 0 : 1;

        case "export":
            ExportDocumentResponse resp;
            auto r = client.exportDocument(pos.length ? pos[0] : fmt, resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            if (asJson)
            {
                JSONValue[string] jm;
                jm["ok"] = JSONValue(resp.ok);
                jm["format"] = JSONValue(resp.format);
                jm["content"] = JSONValue(resp.content);
                writeln(JSONValue(jm).toPrettyString());
            }
            else
                writeln(resp.content);
            return resp.ok ? 0 : 1;

        case "load":
            if (!pos.length) { stderr.writeln("Usage: dui-demo rpc load <filePath>"); return 1; }
            import std.file : readText;
            LoadDocumentRequest req;
            req.filePath = pos[0];
            req.format = inferDocFormat(pos[0]);
            req.content = readText(pos[0]);
            BuilderMutationResponse resp;
            auto r = client.loadDocument(req, resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            writeln(asJson ? mutToJson(resp).toPrettyString() : resp.message);
            return resp.ok ? 0 : 1;

        case "save":
            BuilderMutationResponse resp;
            auto r = client.saveFile(pos.length ? pos[0] : "", fmt, resp);
            if (!r.isOk) { stderr.writeln("RPC error: ", r.message); return 2; }
            writeln(asJson ? mutToJson(resp).toPrettyString() : resp.message);
            return resp.ok ? 0 : 1;

        default:
            stderr.writeln("Unknown rpc verb: ", verb);
            return 1;
        }
    }
    catch (Exception ex)
    {
        stderr.writeln("RPC connection failed (", endpoint, "): ", ex.msg);
        return 2;
    }
}

unittest
{
    auto st = new DemoAppState(true);
    st.mode = AppMode.builder;
    st.builder.initWithTemplate("blank", true);

    auto svc = new BuilderRpcService(st);
    auto host = new DuiDemoRpcHost(svc);
    host.start("mem://dui-demo-rpc-ut");
    scope (exit) host.stop();

    auto client = new BuilderRpcClient("mem://dui-demo-rpc-ut");

    PaletteResponse pal;
    assert(client.listPalette(pal).isOk);
    assert(pal.items.length >= 20);

    BuilderStateResponse snap;
    assert(client.getState(snap).isOk);
    assert(snap.appMode == "builder");
    assert(snap.nodes.length == 3);

    // 7 live mutations over mem:// RPC trigger savePromptOpen (> 6 edits)
    string addedBtnId;
    foreach (i; 0 .. 7)
    {
        AddNodeRequest addReq;
        addReq.parentId = "ROOT";
        addReq.type = i == 0 ? "StyledButton" : "Badge";
        addReq.props = [PropEntry("text", "Item " ~ to!string(i))];
        BuilderMutationResponse mr;
        assert(client.addNode(addReq, mr).isOk && mr.ok);
        if (i == 0) addedBtnId = mr.nodeId;
        if (i < 6)
            assert(!mr.savePromptOpen);
        else
            assert(mr.savePromptOpen);
    }

    UpdatePropsRequest upReq;
    upReq.nodeId = addedBtnId;
    upReq.props = [PropEntry("text", "Updated Live")];
    BuilderMutationResponse upResp;
    assert(client.updateProps(upReq, upResp).isOk && upResp.ok);
    assert(st.builder.doc.nodes[addedBtnId].prop("text") == "Updated Live");

    ExportDocumentResponse expResp;
    assert(client.exportDocument("kdl", expResp).isOk && expResp.ok);
    import std.string : indexOf;
    assert(expResp.content.indexOf("Updated Live") >= 0);

    BuilderMutationResponse undoResp;
    assert(client.undo(undoResp).isOk && undoResp.ok);
    assert(st.builder.doc.nodes[addedBtnId].prop("text") == "Item 0");

    BuilderMutationResponse redoResp;
    assert(client.redo(redoResp).isOk && redoResp.ok);
    assert(st.builder.doc.nodes[addedBtnId].prop("text") == "Updated Live");

    static if (uiRemoteControlEnabled)
    {
        import core.thread : Thread;
        import core.time : msecs;
        import std.process : thisProcessID;

        version (Windows)
        {
            const pipeUri = "pipe://dui-demo-ut-" ~ to!string(thisProcessID);
            auto pipeHost = new DuiDemoRpcHost(svc);
            pipeHost.start(pipeUri);
            scope (exit) pipeHost.stop();
            Thread.sleep(40.msecs);

            auto pClient = new BuilderRpcClient(pipeUri);
            BuilderStateResponse ps;
            auto pr = pClient.getState(ps);
            assert(pr.isOk, "pipe GetState failed: " ~ pr.message);
            assert(ps.nodes.length == 10);
        }

        auto grpcHost = new DuiDemoRpcHost(svc);
        const grpcEp = grpcHost.start("grpc://127.0.0.1:0");
        scope (exit) grpcHost.stop();
        Thread.sleep(40.msecs);

        auto gClient = new BuilderRpcClient(grpcEp);
        BuilderStateResponse gs;
        auto gr = gClient.getState(gs);
        assert(gr.isOk, "grpc GetState failed: " ~ gr.message);
        assert(gs.appMode == "builder");
    }
}
