/// Craft.js-inspired normalized component tree, palette schema, undo/redo, and save-prompt state.
module dui_demo.builder_model;

import dui.undo : UndoStack;
import std.algorithm : canFind, countUntil, max, min;
import std.conv : to;
import std.format : format;
import std.string : strip, toLower;

/// Property editor widget kind in the Craft-style Inspector.
enum PropKind : ubyte
{
    str,
    num,
    boolean,
    enumChoice,
    color,
}

/// Schema describing one editable property on a palette component.
struct PropSpec
{
    string key;
    string label;
    PropKind kind;
    string defaultValue;
    immutable(string)[] enumValues;
    double minVal = 0;
    double maxVal = 200;
    double step = 1;
}

/// Palette catalog entry defining a stock DUI component usable in the Builder.
struct ComponentSpec
{
    string type;
    string displayName;
    string category; /// "Layout" | "Controls" | "Display" | "Navigation"
    bool isCanvas;
    immutable(PropSpec)[] props;
}

/// Normalized node stored by ID in `BuilderDocument.nodes` (mirrors Craft.js node map).
struct BuilderNode
{
    string id;
    string type;
    string displayName;
    bool isCanvas;
    string parentId;
    string[] childIds;
    string[string] props;
    bool hidden;

    BuilderNode deepCopy() const @safe
    {
        BuilderNode c;
        c.id = id;
        c.type = type;
        c.displayName = displayName;
        c.isCanvas = isCanvas;
        c.parentId = parentId;
        c.childIds = childIds.dup;
        foreach (k, v; props)
            c.props[k] = v;
        c.hidden = hidden;
        return c;
    }

    string prop(string key, string fallback = "") const @safe pure nothrow
    {
        if (auto p = key in props)
            return *p;
        return fallback;
    }

    double propNum(string key, double fallback = 0) const @safe
    {
        if (auto p = key in props)
        {
            try
                return to!double((*p).strip);
            catch (Exception)
                return fallback;
        }
        return fallback;
    }

    bool propBool(string key, bool fallback = false) const @safe pure
    {
        if (auto p = key in props)
        {
            const lv = (*p).strip.toLower;
            if (lv == "true" || lv == "1" || lv == "yes")
                return true;
            if (lv == "false" || lv == "0" || lv == "no")
                return false;
        }
        return fallback;
    }
}

/// Complete serializable Craft-style UI document.
struct BuilderDocument
{
    string rootId = "ROOT";
    BuilderNode[string] nodes;
    ulong revision;
    uint nextId = 1;

    BuilderDocument deepCopy() const @safe
    {
        BuilderDocument d;
        d.rootId = rootId;
        d.revision = revision;
        d.nextId = nextId;
        foreach (k, ref v; nodes)
            d.nodes[k] = v.deepCopy();
        return d;
    }

    bool hasNode(string id) const @safe pure nothrow
    {
        return (id in nodes) !is null;
    }

    string allocId() @safe
    {
        string id;
        do
        {
            id = format("node-%s", nextId++);
        }
        while (id in nodes);
        return id;
    }
}

/// Stock DUI component catalog exposed in both the Toolbox UI and `BuilderService.ListPalette`.
static immutable ComponentSpec[] builderPalette = [
    // --- Layout ---
    ComponentSpec("VStack", "Vertical Stack", "Layout", true, [
        PropSpec("spacing", "Spacing (px)", PropKind.num, "10", null, 0, 64, 2),
        PropSpec("padding", "Padding (px)", PropKind.num, "12", null, 0, 64, 2),
        PropSpec("align", "Align Items", PropKind.enumChoice, "Stretch", ["Start", "Center", "End", "Stretch"]),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("HStack", "Horizontal Stack", "Layout", true, [
        PropSpec("spacing", "Spacing (px)", PropKind.num, "8", null, 0, 64, 2),
        PropSpec("padding", "Padding (px)", PropKind.num, "6", null, 0, 64, 2),
        PropSpec("align", "Align Items", PropKind.enumChoice, "Center", ["Start", "Center", "End", "Stretch"]),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("Card", "Card", "Layout", true, [
        PropSpec("padding", "Padding (px)", PropKind.num, "14", null, 0, 48, 2),
        PropSpec("spacing", "Spacing (px)", PropKind.num, "10", null, 0, 48, 2),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("GroupBox", "Group Box", "Layout", true, [
        PropSpec("title", "Title", PropKind.str, "Settings Group"),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("Expander", "Expander", "Layout", true, [
        PropSpec("title", "Title", PropKind.str, "More options"),
        PropSpec("expanded", "Expanded", PropKind.boolean, "true"),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("Separator", "Separator", "Layout", false, [
        PropSpec("vertical", "Vertical", PropKind.boolean, "false"),
    ]),
    ComponentSpec("Spacer", "Spacer", "Layout", false, [
        PropSpec("size", "Min Height (px)", PropKind.num, "8", null, 0, 128, 4),
    ]),

    // --- Controls ---
    ComponentSpec("StyledButton", "Button", "Controls", false, [
        PropSpec("text", "Label", PropKind.str, "Action"),
        PropSpec("variant", "Variant", PropKind.enumChoice, "accent",
            ["accent", "secondary", "bordered", "plain", "destructive", "link"]),
        PropSpec("disabled", "Disabled", PropKind.boolean, "false"),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("TextField", "Text Field", "Controls", false, [
        PropSpec("placeholder", "Placeholder", PropKind.str, "Enter value…"),
        PropSpec("text", "Default Text", PropKind.str, ""),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("SearchField", "Search Field", "Controls", false, [
        PropSpec("placeholder", "Placeholder", PropKind.str, "Search…"),
        PropSpec("text", "Query", PropKind.str, ""),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("Switch", "Switch", "Controls", false, [
        PropSpec("label", "Label", PropKind.str, "Enable feature"),
        PropSpec("checked", "Checked", PropKind.boolean, "true"),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("CheckBox", "Check Box", "Controls", false, [
        PropSpec("label", "Label", PropKind.str, "Accept defaults"),
        PropSpec("checked", "Checked", PropKind.boolean, "false"),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("Slider", "Slider", "Controls", false, [
        PropSpec("value", "Value", PropKind.num, "45", null, 0, 100, 5),
        PropSpec("min", "Min", PropKind.num, "0", null, -100, 100, 1),
        PropSpec("max", "Max", PropKind.num, "100", null, 1, 1000, 10),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("SegmentedControl", "Segmented Control", "Controls", false, [
        PropSpec("options", "Options (comma-sep)", PropKind.str, "Overview,Details,Logs"),
        PropSpec("selected", "Selected Index", PropKind.num, "0", null, 0, 10, 1),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("RadioGroup", "Radio Group", "Controls", false, [
        PropSpec("options", "Options (comma-sep)", PropKind.str, "Automatic,Light,Dark"),
        PropSpec("selected", "Selected Index", PropKind.num, "0", null, 0, 10, 1),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),

    // --- Display ---
    ComponentSpec("Label", "Label", "Display", false, [
        PropSpec("text", "Text", PropKind.str, "Sample text"),
        PropSpec("style", "Style", PropKind.enumChoice, "body",
            ["largeTitle", "title1", "title2", "title3", "headline", "body", "secondary", "tertiary", "caption"]),
        PropSpec("wrap", "Wrap Text", PropKind.boolean, "true"),
        PropSpec("anchorId", "Anchor ID", PropKind.str, ""),
    ]),
    ComponentSpec("CardHeader", "Card Header", "Display", false, [
        PropSpec("title", "Title", PropKind.str, "Card title"),
        PropSpec("subtitle", "Subtitle", PropKind.str, "Supporting description text."),
    ]),
    ComponentSpec("SectionHeader", "Section Header", "Display", false, [
        PropSpec("title", "Title", PropKind.str, "Section"),
    ]),
    ComponentSpec("Badge", "Badge", "Display", false, [
        PropSpec("text", "Text", PropKind.str, "Beta"),
        PropSpec("variant", "Variant", PropKind.enumChoice, "secondary",
            ["accent", "secondary", "outline", "destructive"]),
    ]),
    ComponentSpec("StatusTag", "Status Tag", "Display", false, [
        PropSpec("text", "Text", PropKind.str, "Ready"),
        PropSpec("status", "Status", PropKind.enumChoice, "ready",
            ["neutral", "active", "running", "ready", "success", "info", "warning", "error", "stopped", "disabled", "pending"]),
    ]),
    ComponentSpec("Alert", "Alert", "Display", false, [
        PropSpec("title", "Title", PropKind.str, "Notice"),
        PropSpec("message", "Message", PropKind.str, "Changes apply immediately in the live preview."),
        PropSpec("variant", "Variant", PropKind.enumChoice, "info",
            ["info", "success", "warning", "destructive"]),
    ]),
    ComponentSpec("ProgressBar", "Progress Bar", "Display", false, [
        PropSpec("value", "Value (0..100)", PropKind.num, "64", null, 0, 100, 2),
        PropSpec("height", "Height (px)", PropKind.num, "8", null, 4, 28, 2),
    ]),
    ComponentSpec("MeterBar", "Meter Bar", "Display", false, [
        PropSpec("value", "Value (0..100)", PropKind.num, "72", null, 0, 100, 2),
        PropSpec("style", "Style", PropKind.enumChoice, "segmentedRounded",
            ["continuous", "continuousSquared", "segmentedRounded", "segmentedSquared"]),
        PropSpec("severity", "Severity Hue", PropKind.boolean, "true"),
    ]),
    ComponentSpec("MetricStatCard", "Metric KPI Card", "Display", false, [
        PropSpec("title", "Label", PropKind.str, "Active Users"),
        PropSpec("value", "Value", PropKind.str, "1,284"),
        PropSpec("delta", "Delta / Note", PropKind.str, "+12% this week"),
    ]),
    ComponentSpec("Sparkline", "Sparkline", "Display", false, [
        PropSpec("values", "Values (comma-sep)", PropKind.str, "12,18,15,24,22,31,29,38,34,42"),
        PropSpec("filled", "Filled Area", PropKind.boolean, "true"),
        PropSpec("height", "Height (px)", PropKind.num, "36", null, 18, 120, 4),
    ]),
    ComponentSpec("LaunchSplash", "Launch Splash", "Display", false, [
        PropSpec("appName", "App Name", PropKind.str, "DUI App"),
        PropSpec("versionText", "Version Badge", PropKind.str, "v1.0.0"),
        PropSpec("editionTag", "Edition / Subtitle", PropKind.str, "Preview Build"),
        PropSpec("statusText", "Status Line", PropKind.str, "Starting…"),
        PropSpec("shape", "Silhouette Shape", PropKind.enumChoice, "puzzleTile",
            ["puzzleTile", "chamferOctagon", "squircle", "diamondCrest"]),
        PropSpec("finish", "Metallic Finish", PropKind.enumChoice, "moltenCrimson",
            ["brushedObsidian", "liquidTitanium", "moltenCrimson", "prismChrome"]),
        PropSpec("progress", "Progress (-1=auto)", PropKind.num, "-1", null, -1, 100, 5),
        PropSpec("animated", "Animated Sheen", PropKind.boolean, "true"),
        PropSpec("checkerboard", "Transparency Grid", PropKind.boolean, "true"),
        PropSpec("useDemoArtwork", "DUI Demo Emblem", PropKind.boolean, "true"),
        PropSpec("size", "Preview Size (px)", PropKind.num, "290", null, 200, 360, 10),
    ]),

    // --- Navigation ---
    ComponentSpec("TabBar", "Tab Bar", "Navigation", false, [
        PropSpec("tabs", "Tabs (comma-sep)", PropKind.str, "General,Appearance,Advanced"),
        PropSpec("active", "Active Index", PropKind.num, "0", null, 0, 10, 1),
    ]),
    ComponentSpec("Breadcrumb", "Breadcrumb", "Navigation", false, [
        PropSpec("crumbs", "Crumbs (comma-sep)", PropKind.str, "Home,Projects,Settings"),
    ]),
];

const(ComponentSpec)* findComponentSpec(string type) @safe pure nothrow
{
    foreach (i; 0 .. builderPalette.length)
        if (builderPalette[i].type == type)
            return &builderPalette[i];
    return null;
}

string[string] defaultPropsFor(string type) @safe
{
    string[string] props;
    if (auto spec = findComponentSpec(type))
    {
        foreach (ref p; spec.props)
            props[p.key] = p.defaultValue;
    }
    return props;
}

/// Threshold above which a new unsaved app prompts the user to save (triggers on change #7).
enum uint unsavedSavePromptThreshold = 6;

/// Live Builder editor state with undo/redo, selection, drag target, and save-prompt gating.
struct BuilderState
{
    BuilderDocument doc;
    UndoStack!BuilderDocument history;
    string selectedId = "ROOT";
    string hoveredId;
    string draggingNodeId;      /// Non-empty when dragging an existing node on stage
    string draggingPaletteType; /// Non-empty when dragging a new component from Toolbox
    string filePath;
    bool isNewUnsaved = true;
    uint unsavedChangeCount;
    bool savePromptOpen;
    bool savePromptDismissed;
    bool silenceSavePrompt;
    bool previewMode;
    string stageTab = "canvas"; /// "canvas" | "code"
    string viewport = "fluid";  /// "fluid" | "desktop" | "tablet" | "phone"
    string leftTab = "toolbox"; /// "toolbox" | "layers"
    string toolboxSearch;
    string codeFormat = "kdl";  /// "kdl" | "d" | "json"
    string statusMessage;
    bool hasDirtyChanges;

    void initWithTemplate(string templateId, bool asNewUnsaved = true) @safe
    {
        doc = makeTemplateDocument(templateId);
        history.clear();
        selectedId = doc.rootId;
        hoveredId = "";
        draggingNodeId = "";
        draggingPaletteType = "";
        filePath = "";
        isNewUnsaved = asNewUnsaved;
        unsavedChangeCount = 0;
        savePromptOpen = false;
        savePromptDismissed = false;
        hasDirtyChanges = false;
        statusMessage = "Loaded template: " ~ templateId;
    }

    bool shouldPromptSave() const @safe @nogc pure nothrow
    {
        return isNewUnsaved && !silenceSavePrompt && !savePromptDismissed
            && unsavedChangeCount > unsavedSavePromptThreshold;
    }

    private void recordMutation(string msg) @safe
    {
        doc.revision++;
        hasDirtyChanges = true;
        if (isNewUnsaved)
        {
            unsavedChangeCount++;
            if (shouldPromptSave())
                savePromptOpen = true;
        }
        statusMessage = msg;
    }

    private void snapshotForUndo() @safe
    {
        history.push(doc.deepCopy());
    }

    /// Resolve a valid canvas parent ID for adding new nodes.
    string resolveCanvasParent(string requestedParentId) const @safe
    {
        if (requestedParentId.length)
        {
            if (auto p = requestedParentId in doc.nodes)
            {
                if (p.isCanvas)
                    return requestedParentId;
                if (p.parentId.length && (p.parentId in doc.nodes) !is null && doc.nodes[p.parentId].isCanvas)
                    return p.parentId;
            }
        }
        if (selectedId.length)
        {
            if (auto s = selectedId in doc.nodes)
            {
                if (s.isCanvas)
                    return selectedId;
                if (s.parentId.length && (s.parentId in doc.nodes) !is null && doc.nodes[s.parentId].isCanvas)
                    return s.parentId;
            }
        }
        return doc.rootId;
    }

    bool isDescendantOf(string candidateId, string ancestorId) const @safe
    {
        string cur = candidateId;
        size_t guard = 0;
        while (cur.length && guard++ < 512)
        {
            if (cur == ancestorId)
                return true;
            if (auto p = cur in doc.nodes)
                cur = p.parentId;
            else
                break;
        }
        return false;
    }

    string addNode(string parentId, string type, int index = -1,
        string displayName = "", const(string[string]) propOverrides = null) @safe
    {
        auto spec = findComponentSpec(type);
        if (spec is null)
        {
            statusMessage = "Unknown component type: " ~ type;
            return "";
        }
        const targetParent = resolveCanvasParent(parentId);
        if (targetParent !in doc.nodes)
            return "";

        snapshotForUndo();
        BuilderNode node;
        node.id = doc.allocId();
        node.type = spec.type;
        node.displayName = displayName.length ? displayName : spec.displayName;
        node.isCanvas = spec.isCanvas;
        node.parentId = targetParent;
        node.props = defaultPropsFor(spec.type);
        if (propOverrides !is null)
        {
            foreach (k, v; propOverrides)
                node.props[k] = v;
        }
        doc.nodes[node.id] = node;

        auto par = targetParent in doc.nodes;
        if (index < 0 || cast(size_t) index >= par.childIds.length)
            par.childIds ~= node.id;
        else
            par.childIds = par.childIds[0 .. index] ~ [node.id] ~ par.childIds[index .. $];

        selectedId = node.id;
        recordMutation("Added " ~ node.displayName);
        return node.id;
    }

    bool updateProps(string nodeId, const(string[string]) updates,
        string newDisplayName = "", bool hasHidden = false, bool hiddenVal = false,
        bool hasIsCanvas = false, bool isCanvasVal = false) @safe
    {
        auto n = nodeId in doc.nodes;
        if (n is null)
            return false;
        snapshotForUndo();
        foreach (k, v; updates)
            n.props[k] = v;
        if (newDisplayName.length)
            n.displayName = newDisplayName;
        if (hasHidden)
            n.hidden = hiddenVal;
        if (hasIsCanvas && nodeId != doc.rootId)
            n.isCanvas = isCanvasVal;
        recordMutation("Updated " ~ n.displayName);
        return true;
    }

    bool updateProp(string nodeId, string key, string value) @safe
    {
        string[string] m;
        m[key] = value;
        return updateProps(nodeId, m);
    }

    bool moveNode(string nodeId, string targetParentId, int index = -1) @safe
    {
        if (nodeId == doc.rootId)
            return false;
        auto node = nodeId in doc.nodes;
        auto dst = targetParentId in doc.nodes;
        if (node is null || dst is null || !dst.isCanvas)
            return false;
        if (isDescendantOf(targetParentId, nodeId))
            return false;

        snapshotForUndo();
        // Remove from old parent
        const oldParentId = node.parentId;
        int adjustedIndex = index;
        if (auto oldP = oldParentId in doc.nodes)
        {
            const oldPos = oldP.childIds.countUntil(nodeId);
            if (oldPos >= 0)
            {
                if (oldParentId == targetParentId && adjustedIndex > oldPos)
                    adjustedIndex--;
                oldP.childIds = oldP.childIds[0 .. oldPos] ~ oldP.childIds[oldPos + 1 .. $];
            }
        }
        // Re-fetch dst pointer after possible mutation
        dst = targetParentId in doc.nodes;
        node = nodeId in doc.nodes;
        node.parentId = targetParentId;
        if (adjustedIndex < 0 || cast(size_t) adjustedIndex >= dst.childIds.length)
            dst.childIds ~= nodeId;
        else
            dst.childIds = dst.childIds[0 .. adjustedIndex] ~ [nodeId] ~ dst.childIds[adjustedIndex .. $];

        selectedId = nodeId;
        recordMutation("Moved " ~ node.displayName);
        return true;
    }

    bool moveSibling(string nodeId, int delta) @safe
    {
        if (nodeId == doc.rootId)
            return false;
        auto n = nodeId in doc.nodes;
        if (n is null)
            return false;
        auto p = n.parentId in doc.nodes;
        if (p is null)
            return false;
        const pos = p.childIds.countUntil(nodeId);
        if (pos < 0)
            return false;
        const nextPos = cast(ptrdiff_t) pos + delta;
        if (nextPos < 0 || nextPos >= cast(ptrdiff_t) p.childIds.length)
            return false;
        snapshotForUndo();
        const tmp = p.childIds[pos];
        p.childIds[pos] = p.childIds[nextPos];
        p.childIds[nextPos] = tmp;
        recordMutation("Reordered " ~ n.displayName);
        return true;
    }

    bool deleteNode(string nodeId) @safe
    {
        if (nodeId == doc.rootId)
            return false;
        auto n = nodeId in doc.nodes;
        if (n is null)
            return false;
        snapshotForUndo();
        const parentId = n.parentId;
        const name = n.displayName;
        if (auto p = parentId in doc.nodes)
        {
            const pos = p.childIds.countUntil(nodeId);
            if (pos >= 0)
                p.childIds = p.childIds[0 .. pos] ~ p.childIds[pos + 1 .. $];
        }
        removeSubtree(nodeId);
        selectedId = parentId in doc.nodes ? parentId : doc.rootId;
        recordMutation("Deleted " ~ name);
        return true;
    }

    private void removeSubtree(string id) @safe
    {
        if (auto n = id in doc.nodes)
        {
            auto kids = n.childIds.dup;
            doc.nodes.remove(id);
            foreach (cid; kids)
                removeSubtree(cid);
        }
    }

    string duplicateNode(string nodeId) @safe
    {
        if (nodeId == doc.rootId)
            return "";
        auto src = nodeId in doc.nodes;
        if (src is null)
            return "";
        auto parent = src.parentId in doc.nodes;
        if (parent is null)
            return "";

        snapshotForUndo();
        const pos = parent.childIds.countUntil(nodeId);
        const newId = cloneSubtree(nodeId, src.parentId);
        parent = src.parentId in doc.nodes;
        if (pos >= 0 && cast(size_t)(pos + 1) < parent.childIds.length)
            parent.childIds = parent.childIds[0 .. pos + 1] ~ [newId] ~ parent.childIds[pos + 1 .. $];
        else
            parent.childIds ~= newId;
        selectedId = newId;
        recordMutation("Duplicated " ~ doc.nodes[newId].displayName);
        return newId;
    }

    private string cloneSubtree(string srcId, string newParentId) @safe
    {
        auto srcCopy = doc.nodes[srcId].deepCopy();
        const newId = doc.allocId();
        auto oldKids = srcCopy.childIds;
        srcCopy.id = newId;
        srcCopy.parentId = newParentId;
        srcCopy.childIds = [];
        doc.nodes[newId] = srcCopy;
        string[] clonedKids;
        foreach (cid; oldKids)
        {
            if (cid in doc.nodes)
                clonedKids ~= cloneSubtree(cid, newId);
        }
        doc.nodes[newId].childIds = clonedKids;
        return newId;
    }

    bool undo() @safe
    {
        if (!history.popUndo(doc))
            return false;
        if (selectedId !in doc.nodes)
            selectedId = doc.rootId;
        statusMessage = "Undid last change";
        return true;
    }

    bool redo() @safe
    {
        if (!history.popRedo(doc))
            return false;
        if (selectedId !in doc.nodes)
            selectedId = doc.rootId;
        statusMessage = "Redid change";
        return true;
    }

    void markSaved(string path) @safe
    {
        filePath = path;
        isNewUnsaved = false;
        unsavedChangeCount = 0;
        savePromptOpen = false;
        savePromptDismissed = false;
        hasDirtyChanges = false;
        statusMessage = "Saved " ~ path;
    }

    void dismissSavePrompt(bool forever = false) @safe @nogc pure nothrow
    {
        savePromptOpen = false;
        if (forever)
            savePromptDismissed = true;
    }
}

/// Create a starter `BuilderDocument` (`"blank"`, `"settings_form"`, or `"dashboard"`).
BuilderDocument makeTemplateDocument(string templateId) @safe
{
    BuilderDocument doc;
    doc.rootId = "ROOT";
    BuilderNode root;
    root.id = "ROOT";
    root.type = "VStack";
    root.displayName = "Root Canvas";
    root.isCanvas = true;
    root.props = ["spacing": "12", "padding": "16", "align": "Stretch"];
    doc.nodes["ROOT"] = root;

    string push(string parentId, string type, string displayName, string[string] props) @safe
    {
        BuilderNode n;
        n.id = doc.allocId();
        n.type = type;
        n.displayName = displayName;
        auto spec = findComponentSpec(type);
        n.isCanvas = spec !is null && spec.isCanvas;
        n.parentId = parentId;
        n.props = defaultPropsFor(type);
        foreach (k, v; props)
            n.props[k] = v;
        doc.nodes[n.id] = n;
        doc.nodes[parentId].childIds ~= n.id;
        return n.id;
    }

    if (templateId == "blank")
    {
        push("ROOT", "Label", "Welcome Title", ["text": "Untitled DUI App", "style": "title1"]);
        push("ROOT", "Label", "Hint", ["text": "Select or drag components from the Toolbox into this canvas.", "style": "secondary"]);
    }
    else if (templateId == "splash")
    {
        push("ROOT", "SectionHeader", "Splash Header", ["title": "Artistic Launch Splash Overlay"]);
        push("ROOT", "Label", "Splash Hint", [
            "text": "Customize the tesselatable puzzle-piece silhouette, metallic finish, version pill, and artwork in the Inspector.",
            "style": "secondary",
        ]);
        push("ROOT", "LaunchSplash", "Launch Splash", [
            "appName": "DUI Demo",
            "versionText": "v0.6.2",
            "editionTag": "Stock Showcase & Builder",
            "statusText": "Loading workspace…",
            "shape": "puzzleTile",
            "finish": "moltenCrimson",
            "progress": "-1",
            "animated": "true",
            "checkerboard": "true",
            "useDemoArtwork": "true",
            "size": "300",
        ]);
        auto row = push("ROOT", "HStack", "Splash Meta", ["spacing": "8", "padding": "0", "align": "Center"]);
        push(row, "Badge", "Shape Badge", ["text": "Tesselatable Puzzle SDF", "variant": "outline"]);
        push(row, "StatusTag", "Alpha Status", ["text": "Layered Alpha", "status": "active"]);
    }
    else if (templateId == "dashboard")
    {
        push("ROOT", "SectionHeader", "Header", ["title": "Service Dashboard"]);
        auto row = push("ROOT", "HStack", "KPI Row", ["spacing": "12", "padding": "0", "align": "Stretch"]);
        push(row, "MetricStatCard", "Requests KPI", ["title": "Requests / s", "value": "4,280", "delta": "+8.4% vs last hour"]);
        push(row, "MetricStatCard", "Latency KPI", ["title": "p95 Latency", "value": "18 ms", "delta": "-3 ms improvement"]);
        push(row, "MetricStatCard", "Uptime KPI", ["title": "Uptime", "value": "99.98%", "delta": "Healthy"]);
        auto card = push("ROOT", "Card", "Health Card", ["padding": "14", "spacing": "10"]);
        push(card, "CardHeader", "Card Header", ["title": "Cluster Health", "subtitle": "Live snapshot generated inside DUI Builder."]);
        push(card, "MeterBar", "Load Meter", ["value": "68", "style": "segmentedRounded", "severity": "true"]);
        push(card, "Sparkline", "Throughput", ["values": "20,24,22,29,34,31,38,44,41,49", "filled": "true", "height": "42"]);
        auto actions = push(card, "HStack", "Actions", ["spacing": "8", "padding": "0", "align": "Center"]);
        push(actions, "StatusTag", "Status", ["text": "Healthy", "status": "success"]);
        push(actions, "StyledButton", "Refresh", ["text": "Refresh", "variant": "bordered"]);
        push(actions, "StyledButton", "Deploy", ["text": "Deploy", "variant": "accent"]);
    }
    else
    {
        // Default: settings_form
        push("ROOT", "Breadcrumb", "Crumbs", ["crumbs": "Home,Workspace,Preferences"]);
        push("ROOT", "Label", "Page Title", ["text": "Workspace Preferences", "style": "title1"]);
        auto card = push("ROOT", "Card", "General Card", ["padding": "14", "spacing": "10"]);
        push(card, "CardHeader", "Header", ["title": "General", "subtitle": "Configure project defaults and notifications."]);
        push(card, "TextField", "Project Name", ["placeholder": "my-dui-app", "text": "my-dui-app"]);
        push(card, "Switch", "Auto Save", ["label": "Save changes automatically", "checked": "true"]);
        push(card, "Slider", "Refresh Interval", ["value": "30", "min": "5", "max": "120"]);
        push(card, "Separator", "Divider", ["vertical": "false"]);
        auto btnRow = push(card, "HStack", "Footer Actions", ["spacing": "8", "padding": "0", "align": "Center"]);
        push(btnRow, "Badge", "Status Badge", ["text": "Stock DUI", "variant": "outline"]);
        push(btnRow, "StyledButton", "Cancel", ["text": "Reset", "variant": "bordered"]);
        push(btnRow, "StyledButton", "Save", ["text": "Save Changes", "variant": "accent"]);
    }
    return doc;
}

unittest
{
    BuilderState st;
    st.initWithTemplate("blank", true);
    assert(st.doc.nodes.length == 3);
    assert(!st.savePromptOpen);

    // 6 mutations should NOT trigger prompt
    foreach (i; 0 .. 6)
    {
        auto id = st.addNode("ROOT", "Label");
        assert(id.length > 0);
    }
    assert(st.unsavedChangeCount == 6);
    assert(!st.savePromptOpen);

    // 7th mutation (> 6) triggers save prompt
    auto id7 = st.addNode("ROOT", "StyledButton");
    assert(id7.length > 0);
    assert(st.unsavedChangeCount == 7);
    assert(st.savePromptOpen);

    // Silenced mode suppresses save prompt even past 6 edits
    BuilderState silenced;
    silenced.silenceSavePrompt = true;
    silenced.initWithTemplate("blank", true);
    foreach (i; 0 .. 9)
        silenced.addNode("ROOT", "Badge");
    assert(silenced.unsavedChangeCount == 9);
    assert(!silenced.savePromptOpen);

    // Undo / redo & cycle guard
    auto stackA = st.addNode("ROOT", "VStack");
    auto stackB = st.addNode(stackA, "VStack");
    assert(!st.moveNode(stackA, stackB)); // cannot move parent into child
    assert(st.deleteNode(stackA));
    assert(!st.doc.hasNode(stackA) && !st.doc.hasNode(stackB));
    assert(st.undo());
    assert(st.doc.hasNode(stackA) && st.doc.hasNode(stackB));
    assert(st.redo());
    assert(!st.doc.hasNode(stackA));

    // Saving resets unsaved counter and suppresses prompt
    st.markSaved("demo.dui.kdl");
    assert(!st.isNewUnsaved && st.unsavedChangeCount == 0 && !st.savePromptOpen);
}
