/// Craft.js-inspired 3-pane visual UI builder using stock `import dui;` components.
module dui_demo.builder_view;

import dui;
import dui_demo.builder_io : exportDocumentToString;
import dui_demo.builder_model;
import dui_demo.demo_splash : drawDuiDemoSplashArtwork;
import dui_demo.state;
import std.conv : to;
import std.format : format;
import std.functional : toDelegate;
import std.string : split, strip, toLower;

private ButtonVariant parseButtonVariant(string s) @safe pure nothrow
{
    switch (s)
    {
    case "secondary":   return ButtonVariant.secondary;
    case "bordered":    return ButtonVariant.bordered;
    case "plain":       return ButtonVariant.plain;
    case "destructive": return ButtonVariant.destructive;
    case "link":        return ButtonVariant.link;
    default:            return ButtonVariant.accent;
    }
}

private LabelStyle parseLabelStyle(string s) @safe pure nothrow
{
    switch (s)
    {
    case "largeTitle": return LabelStyle.largeTitle;
    case "title1":     return LabelStyle.title1;
    case "title2":     return LabelStyle.title2;
    case "title3":     return LabelStyle.title3;
    case "headline":   return LabelStyle.headline;
    case "secondary":  return LabelStyle.secondary;
    case "tertiary":   return LabelStyle.tertiary;
    case "caption":    return LabelStyle.caption;
    default:           return LabelStyle.body;
    }
}

private BadgeVariant parseBadgeVariant(string s) @safe pure nothrow
{
    switch (s)
    {
    case "accent":      return BadgeVariant.accent;
    case "outline":     return BadgeVariant.outline;
    case "destructive": return BadgeVariant.destructive;
    default:            return BadgeVariant.secondary;
    }
}

private AlertVariant parseAlertVariant(string s) @safe pure nothrow
{
    switch (s)
    {
    case "success":     return AlertVariant.success;
    case "warning":     return AlertVariant.warning;
    case "destructive": return AlertVariant.destructive;
    default:            return AlertVariant.info;
    }
}

private UiStatus parseUiStatus(string s) @safe pure nothrow
{
    switch (s)
    {
    case "neutral":  return UiStatus.neutral;
    case "active":   return UiStatus.active;
    case "running":  return UiStatus.running;
    case "success":  return UiStatus.success;
    case "info":     return UiStatus.info;
    case "warning":  return UiStatus.warning;
    case "error":    return UiStatus.error;
    case "stopped":  return UiStatus.stopped;
    case "disabled": return UiStatus.disabled;
    case "pending":  return UiStatus.pending;
    default:         return UiStatus.ready;
    }
}

private MeterStyle parseMeterStyle(string s) @safe pure nothrow
{
    switch (s)
    {
    case "continuous":        return MeterStyle.continuous;
    case "continuousSquared": return MeterStyle.continuousSquared;
    case "segmentedSquared":  return MeterStyle.segmentedSquared;
    default:                  return MeterStyle.segmentedRounded;
    }
}

private AlignItems parseAlign(string s) @safe pure nothrow
{
    switch (s)
    {
    case "Start":  return AlignItems.Start;
    case "Center": return AlignItems.Center;
    case "End":    return AlignItems.End;
    default:       return AlignItems.Stretch;
    }
}

private const(char)[][] splitList(string csv) @safe pure
{
    const(char)[][] res;
    foreach (p; csv.split(','))
    {
        auto t = p.strip;
        if (t.length)
            res ~= t;
    }
    return res.length ? res : [cast(const(char)[]) "Item 1", cast(const(char)[]) "Item 2"];
}

private double[] splitDoubles(string csv) @safe
{
    double[] res;
    foreach (p; csv.split(','))
    {
        auto t = p.strip;
        if (!t.length)
            continue;
        try
            res ~= to!double(t);
        catch (Exception)
            res ~= 10.0;
    }
    return res.length ? res : [10.0, 20.0, 15.0, 30.0];
}

private LaunchSplashConfig splashConfigFromNode(const(BuilderNode)* p) @safe
{
    LaunchSplashConfig cfg;
    cfg.appName = p.prop("appName", "DUI App");
    cfg.versionText = p.prop("versionText", "v1.0.0");
    cfg.editionTag = p.prop("editionTag", "");
    cfg.statusText = p.prop("statusText", "Starting…");
    cfg.shape = parseSplashShape(p.prop("shape", "puzzleTile"));
    cfg.finish = parseSplashFinish(p.prop("finish", "moltenCrimson"));
    const pr = p.propNum("progress", -1);
    cfg.progress = pr < 0 ? -1.0f : cast(float)(pr / 100.0);
    cfg.animated = p.propBool("animated", true);
    if (p.propBool("useDemoArtwork", true))
    {
        cfg.customArtwork = toDelegate(&drawDuiDemoSplashArtwork);
        cfg.accent = ColorRgba.rgb(0xD2, 0x4B, 0x42);
    }
    else
    {
        cfg.accent = ColorRgba.rgb(0x3B, 0x82, 0xF6);
    }
    cfg.width = 360;
    cfg.height = 360;
    return cfg;
}

private float viewportTargetWidth(string vp) @safe pure nothrow
{
    switch (vp)
    {
    case "desktop": return 1024f;
    case "tablet":  return 768f;
    case "phone":   return 390f;
    default:        return 0f;
    }
}

/// Build the live Craft.js-inspired 3-pane Sandbox Builder view.
Widget buildBuilderView(ref DuiApp app, DemoAppState st) @trusted
{
    auto b = &st.builder;
    static State!float leftW = State!float(230f);
    static State!float rightW = State!float(264f);
    static State!size_t leftTabIdx = State!size_t(0);
    static State!string toolSearch = State!string("");
    static State!size_t vpIdx = State!size_t(0);
    static State!size_t stageIdx = State!size_t(0);
    static bool initialized;
    if (!initialized)
    {
        initialized = true;
        app.bind(leftW);
        app.bind(rightW);
        app.bind(leftTabIdx);
        app.bind(toolSearch);
        app.bind(vpIdx);
        app.bind(stageIdx);
    }

    // Keep state indices synced with RPC-driven changes
    leftTabIdx.value = b.leftTab == "layers" ? 1 : 0;
    stageIdx.value = b.stageTab == "code" ? 1 : 0;
    switch (b.viewport)
    {
    case "desktop": vpIdx.value = 1; break;
    case "tablet":  vpIdx.value = 2; break;
    case "phone":   vpIdx.value = 3; break;
    default:        vpIdx.value = 0; break;
    }

    void triggerRebuild() @safe
    {
        if (st.onRequestRebuild !is null)
            st.onRequestRebuild();
    }

    // --- Builder action toolbar ---
    Widget unsavedBadge = b.isNewUnsaved
        ? Badge(format("Unsaved edits: %s", b.unsavedChangeCount),
                b.unsavedChangeCount > unsavedSavePromptThreshold ? BadgeVariant.destructive : BadgeVariant.outline)
        : Badge(b.filePath.length ? "Saved" : "Opened", BadgeVariant.secondary);

    Widget actionBar = hintSurface(
        HStack(
            StyledButton("Templates: Blank", ButtonVariant.plain, () @safe {
                b.initWithTemplate("blank", true);
                triggerRebuild();
            }),
            StyledButton("Form", ButtonVariant.plain, () @safe {
                b.initWithTemplate("settings_form", true);
                triggerRebuild();
            }),
            StyledButton("Dashboard", ButtonVariant.plain, () @safe {
                b.initWithTemplate("dashboard", true);
                triggerRebuild();
            }),
            StyledButton("Splash", ButtonVariant.plain, () @safe {
                b.initWithTemplate("splash", true);
                triggerRebuild();
            }),
            Separator(true).height(20),
            IconLabelButton(lucideFolderOpen(), "Open…", () @safe {
                if (st.onRequestOpenFile !is null) st.onRequestOpenFile();
            }, ButtonVariant.bordered).anchorId("builder.open"),
            IconLabelButton(lucideSave(), "Save", () @safe {
                if (st.onRequestSaveFile !is null) st.onRequestSaveFile();
            }, ButtonVariant.accent).anchorId("builder.save"),
            StyledButton("Export .d", ButtonVariant.bordered, () @safe {
                if (st.onRequestExportD !is null) st.onRequestExportD();
            }),
            VectorIconButton(lucideUndo2(), () @safe { b.undo(); triggerRebuild(); },
                ButtonVariant.plain, !b.history.canUndo(), 28, 15, SurfaceRole.listRow, "Undo (Ctrl+Z)"),
            VectorIconButton(lucideRedo2(), () @safe { b.redo(); triggerRebuild(); },
                ButtonVariant.plain, !b.history.canRedo(), 28, 15, SurfaceRole.listRow, "Redo (Ctrl+Y)"),
            Spacer(),
            unsavedBadge,
            b.silenceSavePrompt ? Badge("Prompt silenced", BadgeVariant.outline) : Container().width(0),
            ModeToggleSlider("builder-edit-preview", "Edit", lucideWrench(), "Preview", lucideMonitor(),
                b.previewMode, (bool isPrev) @safe {
                    b.previewMode = isPrev;
                    triggerRebuild();
                }),
            SegmentedButtonGroup("builder-stage-tab",
                [SegmentItem("Canvas", lucideLayoutGrid(), true), SegmentItem("Code", lucideCode(), true)],
                stageIdx.value, (size_t idx) @safe {
                    b.stageTab = idx == 1 ? "code" : "canvas";
                    triggerRebuild();
                })
        ).spacing(6).paddingXY(10, 6).flexWrap(FlexWrap.Wrap).width(Length.percent(100)).alignItems(AlignItems.Center),
        SurfaceRole.toolbar
    );

    // --- Left Pane: Toolbox / Layers ---
    Widget leftBody;
    if (leftTabIdx.value == 0)
    {
        const q = toolSearch.value.strip.toLower;
        Widget[] catWidgets;
        foreach (cat; ["Layout", "Controls", "Display", "Navigation"])
        {
            Widget[] itemBtns;
            foreach (ref spec; builderPalette)
            {
                if (spec.category != cat)
                    continue;
                if (q.length && spec.displayName.toLower.indexOf(q) < 0 && spec.type.toLower.indexOf(q) < 0)
                    continue;
                const specType = spec.type;
                const isCvs = spec.isCanvas;
                itemBtns ~= HStack(
                    StyledButton(spec.displayName, ButtonVariant.bordered, () @safe {
                        b.addNode(b.selectedId, specType);
                        triggerRebuild();
                    }).flexGrow(1).minWidth(0).anchorId("palette." ~ specType),
                    isCvs ? Badge("box", BadgeVariant.outline) : Container().width(0)
                ).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Center);
            }
            if (itemBtns.length)
            {
                catWidgets ~= Label(cat, LabelStyle.headline).marginTop(4);
                catWidgets ~= VStack(itemBtns).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Stretch);
            }
        }
        const activeCanvas = b.resolveCanvasParent(b.selectedId);
        leftBody = VStack(
            Label("Target canvas: " ~ activeCanvas, LabelStyle.caption),
            SearchField(toolSearch, "Filter components…").width(Length.percent(100)),
            ScrollView(
                VStack(catWidgets).spacing(4).paddingXY(0, 4).width(Length.percent(100)).alignItems(AlignItems.Stretch)
            ).paddingXY(0, 0).margin(0).flexGrow(1).width(Length.percent(100)).clipContent(true)
        ).spacing(8).paddingXY(8, 8).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    }
    else
    {
        TreeNode buildLayerNode(string id) @safe
        {
            auto p = id in b.doc.nodes;
            if (p is null)
                return TreeNode(id, id, null, "");
            TreeNode tn;
            tn.id = p.id;
            tn.label = p.displayName.length ? p.displayName : p.type;
            tn.icon = p.isCanvas ? lucideLayoutGrid() : lucideCode();
            tn.badge = p.type;
            foreach (cid; p.childIds)
                tn.children ~= buildLayerNode(cid);
            return tn;
        }
        TreeNode[] roots = [buildLayerNode(b.doc.rootId)];
        leftBody = ScrollView(
            VStack(
                TreeView(roots, b.selectedId,
                    (string) @safe => true,
                    (string) @safe {},
                    (string id) @safe {
                        b.selectedId = id;
                        triggerRebuild();
                    })
            ).padding(8).width(Length.percent(100)).alignItems(AlignItems.Stretch)
        ).flexGrow(1).width(Length.percent(100)).clipContent(true);
    }

    auto leftPane = hintSurface(
        VStack(
            SegmentedButtonGroup("builder-left-tab",
                [SegmentItem("Toolbox", lucidePlus(), true), SegmentItem("Layers", lucideLayers(), true)],
                leftTabIdx.value, (size_t idx) @safe {
                    b.leftTab = idx == 1 ? "layers" : "toolbox";
                    triggerRebuild();
                }),
            leftBody
        ).spacing(6).padding(6).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar
    );

    // --- Center Pane: Live Stage / Code ---
    Widget centerPane;
    if (b.stageTab == "code")
    {
        const codeTxt = exportDocumentToString(b.doc, b.codeFormat);
        centerPane = VStack(
            HStack(
                SegmentedButtonGroup("builder-code-fmt",
                    [SegmentItem(".dui.kdl"), SegmentItem(".d (Pure D)"), SegmentItem(".json")],
                    b.codeFormat == "d" ? 1 : (b.codeFormat == "json" ? 2 : 0),
                    (size_t idx) @safe {
                        b.codeFormat = idx == 1 ? "d" : (idx == 2 ? "json" : "kdl");
                        triggerRebuild();
                    }),
                Spacer(),
                IconLabelButton(lucideCopy(), "Copy Code", () @safe {
                    if (st.onCopyText !is null) st.onCopyText(codeTxt);
                    b.statusMessage = "Copied " ~ b.codeFormat ~ " source";
                    triggerRebuild();
                }, ButtonVariant.bordered)
            ).spacing(8).paddingXY(12, 8).width(Length.percent(100)).alignItems(AlignItems.Center),
            Separator(false),
            ScrollView(
                hintSurface(
                    VStack(Label(codeTxt, LabelStyle.body).wrap(true).width(Length.percent(100))).padding(14),
                    SurfaceRole.muted, true, 6f
                )
            ).flexGrow(1).width(Length.percent(100)).padding(12).clipContent(true)
        ).spacing(0).flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
    }
    else
    {
        Widget vpBar = HStack(
            Label("Viewport:", LabelStyle.caption),
            SegmentedButtonGroup("builder-vp",
                [SegmentItem("Fluid"), SegmentItem("Desktop"), SegmentItem("Tablet"), SegmentItem("Phone")],
                vpIdx.value, (size_t idx) @safe {
                    final switch (idx)
                    {
                    case 0: b.viewport = "fluid"; break;
                    case 1: b.viewport = "desktop"; break;
                    case 2: b.viewport = "tablet"; break;
                    case 3: b.viewport = "phone"; break;
                    }
                    triggerRebuild();
                }),
            Spacer(),
            st.rpcEndpoint.length
                ? Badge("RPC: " ~ st.rpcEndpoint, BadgeVariant.outline)
                : Badge("RPC off", BadgeVariant.outline)
        ).spacing(8).paddingXY(12, 6).width(Length.percent(100)).alignItems(AlignItems.Center);

        auto stageRoot = renderBuilderNode(st, b.doc.rootId, &triggerRebuild);
        const vpW = viewportTargetWidth(b.viewport);
        auto framedStage = vpW > 0
            ? hintSurface(VStack(stageRoot).width(vpW).alignItems(AlignItems.Stretch), SurfaceRole.window, true, 8f)
            : hintSurface(VStack(stageRoot).width(Length.percent(100)).alignItems(AlignItems.Stretch), SurfaceRole.window, true, 8f);

        centerPane = VStack(
            vpBar,
            Separator(false),
            ScrollView(
                VStack(framedStage).padding(16).width(Length.percent(100))
                    .alignItems(vpW > 0 ? AlignItems.Center : AlignItems.Stretch)
            ).flexGrow(1).width(Length.percent(100)).clipContent(true).middleClickScroll(true)
        ).spacing(0).flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch);
    }

    // --- Right Pane: Contextual Inspector ---
    auto rightPane = buildInspectorPane(st, &triggerRebuild);

    // --- Save Prompt Modal (> 6 unsaved edits on new app) ---
    static State!bool promptOpenState = State!bool(false);
    promptOpenState.value = b.savePromptOpen;
    Widget savePromptOverlay = Dialog(
        promptOpenState,
        "Save your new DUI design?",
        VStack(
            Label(format("You have made %s edits to this new unsaved design.", b.unsavedChangeCount), LabelStyle.body).wrap(true).width(380),
            Label("Save it as a .dui.kdl, .json, or Pure D (.d) file, or pass --no-save-prompt for automated sessions.", LabelStyle.secondary).wrap(true).width(380)
        ).spacing(8).width(380),
        StyledButton("Silence", ButtonVariant.plain, () @safe {
            b.dismissSavePrompt(true);
            triggerRebuild();
        }),
        StyledButton("Later", ButtonVariant.bordered, () @safe {
            b.dismissSavePrompt(false);
            triggerRebuild();
        }),
        StyledButton("Save As…", ButtonVariant.accent, () @safe {
            b.savePromptOpen = false;
            if (st.onRequestSaveFileAs !is null) st.onRequestSaveFileAs();
            triggerRebuild();
        }).anchorId("builder.save_prompt.save_as")
    );

    auto threePane = ThreePane("builder-three-pane", leftPane, centerPane, rightPane,
        leftW, rightW, 190f, 360f, 220f, 400f, 320f);

    Widget[] rootKids = [
        actionBar,
        Separator(false),
        threePane,
    ];
    auto mainView = VStack(rootKids).spacing(0).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    if (b.savePromptOpen)
        return VStack(mainView, savePromptOverlay).flexGrow(1).width(Length.percent(100));
    return mainView;
}

private State!string[string] gPropFieldStates;
private string gPropFieldsLastNode;
private ulong gPropFieldsLastRev = ulong.max;

private import std.string : indexOf;

private Widget renderBuilderNode(DemoAppState st, string id, void delegate() @safe triggerRebuild) @trusted
{
    auto b = &st.builder;
    auto p = id in b.doc.nodes;
    if (p is null)
        return Container().height(0);
    if (p.hidden && b.previewMode)
        return Container().height(0);

    Widget[] childWidgets;
    if (p.isCanvas)
    {
        foreach (cid; p.childIds)
            childWidgets ~= renderBuilderNode(st, cid, triggerRebuild);
    }

    Widget inner;
    switch (p.type)
    {
    case "VStack":
        inner = childWidgets.length
            ? VStack(childWidgets).spacing(cast(float) p.propNum("spacing", 10)).padding(cast(float) p.propNum("padding", 12))
                .alignItems(parseAlign(p.prop("align", "Stretch"))).width(Length.percent(100))
            : hintSurface(VStack(Label("Drop or add widgets here", LabelStyle.caption)).padding(14).width(Length.percent(100)).alignItems(AlignItems.Center), SurfaceRole.muted, true, 6f);
        break;
    case "HStack":
        inner = childWidgets.length
            ? HStack(childWidgets).spacing(cast(float) p.propNum("spacing", 8)).padding(cast(float) p.propNum("padding", 6))
                .alignItems(parseAlign(p.prop("align", "Center"))).flexWrap(FlexWrap.Wrap).width(Length.percent(100))
            : hintSurface(HStack(Label("Empty HStack", LabelStyle.caption)).padding(10).width(Length.percent(100)), SurfaceRole.muted, true, 6f);
        break;
    case "Card":
        inner = Card(childWidgets.length ? childWidgets : [Label("Empty Card — add child widgets", LabelStyle.caption)]);
        break;
    case "GroupBox":
        inner = GroupBox(p.prop("title", "Group"), childWidgets.length ? childWidgets : [Label("Empty GroupBox", LabelStyle.caption)]);
        break;
    case "Expander":
        State!bool ex = State!bool(p.propBool("expanded", true));
        inner = Expander(p.prop("title", "Details"), ex,
            childWidgets.length ? VStack(childWidgets).spacing(6) : Label("Empty expander", LabelStyle.caption));
        break;
    case "Separator":
        inner = Separator(p.propBool("vertical", false));
        break;
    case "Spacer":
        inner = Container().height(cast(float) p.propNum("size", 8)).width(Length.percent(100));
        break;
    case "StyledButton":
        inner = StyledButton(p.prop("text", "Action"), parseButtonVariant(p.prop("variant", "accent")),
            () @safe {}, p.propBool("disabled", false));
        break;
    case "TextField":
        State!string tf = State!string(p.prop("text", ""));
        inner = boundTextField(tf, p.prop("placeholder", "Enter text…")).width(Length.percent(100));
        break;
    case "SearchField":
        State!string sf = State!string(p.prop("text", ""));
        inner = SearchField(sf, p.prop("placeholder", "Search…")).width(Length.percent(100));
        break;
    case "Switch":
        State!bool sw = State!bool(p.propBool("checked", true));
        inner = SwitchControl(sw, p.prop("label", "Enable feature"));
        break;
    case "CheckBox":
        State!bool cb = State!bool(p.propBool("checked", false));
        inner = boundCheckBox(cb, p.prop("label", "Option"));
        break;
    case "Slider":
        State!float sl = State!float(cast(float) p.propNum("value", 45));
        inner = Slider(sl, cast(float) p.propNum("min", 0), cast(float) p.propNum("max", 100)).width(Length.percent(100));
        break;
    case "SegmentedControl":
        State!size_t sc = State!size_t(cast(size_t) p.propNum("selected", 0));
        inner = SegmentedControl(splitList(p.prop("options", "Overview,Details,Logs")), sc);
        break;
    case "RadioGroup":
        State!size_t rg = State!size_t(cast(size_t) p.propNum("selected", 0));
        inner = RadioGroup(splitList(p.prop("options", "Auto,Light,Dark")), rg);
        break;
    case "Label":
        inner = Label(p.prop("text", "Text"), parseLabelStyle(p.prop("style", "body")))
            .wrap(p.propBool("wrap", true)).width(Length.percent(100));
        break;
    case "CardHeader":
        inner = CardHeader(p.prop("title", "Card Title"), p.prop("subtitle", ""));
        break;
    case "SectionHeader":
        inner = SectionHeader(p.prop("title", "Section"));
        break;
    case "Badge":
        inner = Badge(p.prop("text", "Badge"), parseBadgeVariant(p.prop("variant", "secondary")));
        break;
    case "StatusTag":
        inner = StatusTag(p.prop("text", "Ready"), parseUiStatus(p.prop("status", "ready")));
        break;
    case "Alert":
        inner = Alert(p.prop("title", "Notice"), p.prop("message", ""), parseAlertVariant(p.prop("variant", "info")));
        break;
    case "ProgressBar":
        inner = ProgressBar(cast(float)(p.propNum("value", 64) / 100.0), cast(float) p.propNum("height", 8));
        break;
    case "MeterBar":
        MeterBarOptions opts;
        opts.style = parseMeterStyle(p.prop("style", "segmentedRounded"));
        opts.segmentSeverityHue = p.propBool("severity", true);
        opts.height = 14f;
        inner = MeterBar(cast(float)(p.propNum("value", 72) / 100.0), opts);
        break;
    case "MetricStatCard":
        inner = MetricStatCard(p.prop("title", "Metric"), p.prop("value", "0"), p.prop("delta", "")).flexGrow(1);
        break;
    case "Sparkline":
        inner = Sparkline(splitDoubles(p.prop("values", "10,20,15,30")),
            cast(float) p.propNum("height", 36), p.propBool("filled", true));
        break;
    case "LaunchSplash":
        {
            auto cfg = splashConfigFromNode(p);
            const sz = cast(float) p.propNum("size", 290);
            inner = LaunchSplashPreview(cfg, sz, sz, p.propBool("checkerboard", true), cfg.animated ? -1.0f : 0.36f);
        }
        break;
    case "TabBar":
        State!size_t tb = State!size_t(cast(size_t) p.propNum("active", 0));
        inner = TabBar(splitList(p.prop("tabs", "General,Appearance,Advanced")), tb);
        break;
    case "Breadcrumb":
        inner = Breadcrumb(splitList(p.prop("crumbs", "Home,Workspace,Page")));
        break;
    default:
        inner = Label(p.displayName);
        break;
    }

    if (b.previewMode)
        return inner;

    const bool isSel = (b.selectedId == id);
    const nodeId = id;
    Widget[] frameKids;
    if (isSel)
    {
        Widget[] tools = [
            Badge(p.displayName ~ " (" ~ p.type ~ ")", BadgeVariant.accent),
            Spacer(),
        ];
        if (id != b.doc.rootId)
        {
            tools ~= IconButton("^", () @safe { b.moveSibling(nodeId, -1); triggerRebuild(); }, ButtonVariant.plain, false, "Move up");
            tools ~= IconButton("v", () @safe { b.moveSibling(nodeId, 1); triggerRebuild(); }, ButtonVariant.plain, false, "Move down");
            tools ~= VectorIconButton(lucideCopy(), () @safe { b.duplicateNode(nodeId); triggerRebuild(); }, ButtonVariant.plain, false, 24, 13, SurfaceRole.listRow, "Duplicate");
            tools ~= VectorIconButton(lucideTrash(), () @safe { b.deleteNode(nodeId); triggerRebuild(); }, ButtonVariant.plain, false, 24, 13, SurfaceRole.listRow, "Delete");
        }
        frameKids ~= HStack(tools).spacing(4).paddingXY(4, 2).width(Length.percent(100)).alignItems(AlignItems.Center);
    }
    frameKids ~= inner;

    auto wrapped = VStack(frameKids)
        .spacing(2)
        .padding(isSel ? 4 : 2)
        .alignItems(p.isCanvas ? AlignItems.Stretch : AlignItems.Start)
        .cursor(CursorShape.Pointer)
        .onClick(() @safe {
            b.selectedId = nodeId;
            triggerRebuild();
        });
    if (isSel || p.isCanvas)
        wrapped.width(Length.percent(100));

    if (isSel)
        return hintSurface(wrapped, SurfaceRole.highlightTarget, true, 6f);
    return wrapped;
}

private Widget buildInspectorPane(DemoAppState st, void delegate() @safe triggerRebuild) @trusted
{
    auto b = &st.builder;
    auto nodePtr = b.selectedId in b.doc.nodes;
    if (nodePtr is null)
        return hintSurface(VStack(Label("Select a node to inspect", LabelStyle.secondary)).padding(12), SurfaceRole.sidebar);

    const nodeId = nodePtr.id;
    auto spec = findComponentSpec(nodePtr.type);

    Widget[] fields;
    fields ~= HStack(
        Label(nodePtr.displayName, LabelStyle.title3),
        Spacer(),
        Badge(nodePtr.type, BadgeVariant.outline)
    ).width(Length.percent(100)).alignItems(AlignItems.Center);
    fields ~= Label("id: " ~ nodePtr.id ~ (nodePtr.isCanvas ? " · canvas" : ""), LabelStyle.caption);
    fields ~= Separator(false);

    // Common meta: Hidden toggle
    fields ~= CheckBox("Hidden in Preview", nodePtr.hidden).cursor(CursorShape.Pointer).onClick(() @safe {
        b.updateProps(nodeId, null, "", true, !b.doc.nodes[nodeId].hidden);
        triggerRebuild();
    });

    if (gPropFieldsLastNode != nodeId || gPropFieldsLastRev != b.doc.revision)
    {
        gPropFieldsLastNode = nodeId;
        gPropFieldsLastRev = b.doc.revision;
        gPropFieldStates.clear();
    }

    if (spec !is null)
    {
        foreach (ref prop; spec.props)
        {
            const key = prop.key;
            const curVal = nodePtr.prop(key, prop.defaultValue);
            fields ~= Label(prop.label, LabelStyle.headline).marginTop(4);

            final switch (prop.kind)
            {
            case PropKind.str:
            case PropKind.color:
                if (key !in gPropFieldStates)
                    gPropFieldStates[key] = State!string(curVal);
                auto sPtr = key in gPropFieldStates;
                fields ~= boundTextField(*sPtr, prop.label, () @safe {
                    b.updateProp(nodeId, key, sPtr.value);
                    triggerRebuild();
                }).width(Length.percent(100));
                break;

            case PropKind.num:
                int iv = cast(int) nodePtr.propNum(key, 0);
                fields ~= NumericUpDown(iv, cast(int) prop.minVal, cast(int) prop.maxVal,
                    cast(int)(prop.step >= 1 ? prop.step : 1),
                    (int next) @safe {
                        b.updateProp(nodeId, key, to!string(next));
                        triggerRebuild();
                    });
                break;

            case PropKind.boolean:
                const bv = nodePtr.propBool(key, false);
                fields ~= StyledButton(bv ? "On (true)" : "Off (false)",
                    bv ? ButtonVariant.accent : ButtonVariant.bordered, () @safe {
                        b.updateProp(nodeId, key, bv ? "false" : "true");
                        triggerRebuild();
                    }).width(Length.percent(100));
                break;

            case PropKind.enumChoice:
                Widget[] opts;
                foreach (ev; prop.enumValues)
                {
                    const choice = ev;
                    opts ~= StyledButton(choice, choice == curVal ? ButtonVariant.accent : ButtonVariant.plain,
                        () @safe {
                            b.updateProp(nodeId, key, choice);
                            triggerRebuild();
                        });
                }
                fields ~= HStack(opts).spacing(4).flexWrap(FlexWrap.Wrap).width(Length.percent(100));
                break;
            }
        }
    }

    if (nodePtr.type == "LaunchSplash")
    {
        auto splashNode = nodePtr;
        fields ~= Separator(false);
        fields ~= IconLabelButton(lucideSparkles(), "Launch Real Window", () @safe {
            if (st.onLaunchSplashDemo !is null)
                st.onLaunchSplashDemo(splashConfigFromNode(splashNode));
        }, ButtonVariant.accent).width(Length.percent(100)).anchorId("builder.launch_splash");
    }

    if (nodeId != b.doc.rootId)
    {
        fields ~= Separator(false);
        fields ~= Label("Parent Canvas", LabelStyle.headline).marginTop(4);
        Widget[] parentBtns;
        void addParentChoices(string cid) @safe
        {
            auto cp = cid in b.doc.nodes;
            if (cp is null)
                return;
            if (cp.isCanvas && !b.isDescendantOf(cid, nodeId))
            {
                const targetCid = cid;
                const isCur = (nodePtr.parentId == cid);
                parentBtns ~= StyledButton(cp.displayName ~ " (" ~ cid ~ ")",
                    isCur ? ButtonVariant.accent : ButtonVariant.plain, () @safe {
                        b.moveNode(nodeId, targetCid, -1);
                        triggerRebuild();
                    });
            }
            foreach (chId; cp.childIds)
                addParentChoices(chId);
        }
        addParentChoices(b.doc.rootId);
        if (parentBtns.length)
            fields ~= HStack(parentBtns).spacing(4).flexWrap(FlexWrap.Wrap).width(Length.percent(100));

        fields ~= Separator(false);
        fields ~= HStack(
            StyledButton("Duplicate", ButtonVariant.bordered, () @safe { b.duplicateNode(nodeId); triggerRebuild(); }).flexGrow(1),
            StyledButton("Delete", ButtonVariant.destructive, () @safe { b.deleteNode(nodeId); triggerRebuild(); }).flexGrow(1)
        ).spacing(6).width(Length.percent(100));
    }

    return hintSurface(
        ScrollView(
            VStack(fields).spacing(6).padding(12).width(Length.percent(100)).alignItems(AlignItems.Stretch)
        ).flexGrow(1).width(Length.percent(100)).height(Length.percent(100)).clipContent(true),
        SurfaceRole.sidebar
    );
}
