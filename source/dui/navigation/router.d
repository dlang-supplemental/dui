/// Navigation controllers & de-facto mouse/keyboard navigation for DUI apps.
///
/// Two distinct semantics are provided:
/// - `TreeNavigator(Node)` (and `NavStack`): hierarchical parent/child tree traversal
///   where Back means "Up to parent" and switching sidebar branches does not pile up
///   lateral history. This is the default for structured desktop apps.
/// - `HistoryNavigator(Route)`: temporal linear visit tape where Back/Forward replay
///   visited locations (appropriate for browsers, file managers, docs, or graphs).
module dui.navigation.router;

import dew;
import dui.app;
import dui.state;

alias PageBuilder = RootBuilder;

/// Describes whether a navigation controller traverses a hierarchy or a visit history.
enum NavSemantics : ubyte
{
    hierarchy,
    history,
}

/// Duck-typed concept satisfied by navigation controllers (`TreeNavigator`, `HistoryNavigator`, `NavStack`).
enum bool isNavController(T) =
    __traits(compiles, (ref T n) {
        bool cb = n.canBack;
        bool cf = n.canForward;
        bool rb = n.back();
        bool rf = n.forward();
        string[] cs = n.currentCrumbs();
        bool sc = n.selectCrumb(size_t(0));
    });

struct NavPage
{
    string title;
    PageBuilder build;
}

/**
 * Stack navigator with optional re-descent trail for builder-based pages.
 *
 * `attach(app)` automatically wires `NavStack` to `app.dew.setNavHandler` so mouse
 * Back/Forward buttons and `Alt+Left`/`Alt+Right` work out of the box.
 */
struct NavStack
{
    enum NavSemantics navSemantics = NavSemantics.hierarchy;

    NavPage[] stack;
    NavPage[] forwardStack;
    DuiApp* app;

    void attach(ref DuiApp host) @trusted
    {
        app = &host;
        auto selfPtr = &this;
        host.dew.setNavHandler((NavDirection dir) @trusted {
            return dir == NavDirection.back ? selfPtr.pop() : selfPtr.forward();
        });
    }

    @property size_t depth() const @safe @nogc pure nothrow
    {
        return stack.length;
    }

    @property bool canBack() const @safe @nogc pure nothrow
    {
        return stack.length > 1;
    }

    @property bool canForward() const @safe @nogc pure nothrow
    {
        return forwardStack.length > 0;
    }

    @property string title() const @safe pure nothrow
    {
        return stack.length ? stack[$ - 1].title : "";
    }

    string[] breadcrumbs() const @safe pure nothrow
    {
        string[] out_;
        foreach (ref p; stack)
            out_ ~= p.title;
        return out_;
    }

    string[] currentCrumbs() const @safe pure nothrow
    {
        return breadcrumbs();
    }

    string backTooltip() const @safe pure nothrow
    {
        return stack.length > 1 && stack[$ - 2].title.length
            ? "Up to " ~ stack[$ - 2].title
            : "Up";
    }

    string forwardTooltip() const @safe pure nothrow
    {
        return forwardStack.length > 0 && forwardStack[$ - 1].title.length
            ? "Forward to " ~ forwardStack[$ - 1].title
            : "Forward";
    }

    void replaceRoot(string title, PageBuilder build) @safe
    {
        stack.length = 0;
        forwardStack.length = 0;
        push(title, build);
    }

    void push(string title, PageBuilder build) @safe
    {
        forwardStack.length = 0;
        stack ~= NavPage(title, build);
        applyTop();
    }

    bool pop() @safe
    {
        if (stack.length <= 1)
            return false;
        forwardStack ~= stack[$ - 1];
        stack = stack[0 .. $ - 1];
        applyTop();
        return true;
    }

    bool back() @safe
    {
        return pop();
    }

    bool forward() @safe
    {
        if (!forwardStack.length)
            return false;
        stack ~= forwardStack[$ - 1];
        forwardStack = forwardStack[0 .. $ - 1];
        applyTop();
        return true;
    }

    bool popTo(size_t index) @safe
    {
        if (index >= stack.length)
            return false;
        while (stack.length > index + 1)
            pop();
        return true;
    }

    bool selectCrumb(size_t index) @safe
    {
        return popTo(index);
    }

    private void applyTop() @safe
    {
        if (app is null || !stack.length)
            return;
        app.buildRoot = stack[$ - 1].build;
        app.requestRebuild();
    }
}

/**
 * Hierarchical tree navigator — the default navigation controller for structured apps.
 *
 * The active breadcrumb trail is derived 1:1 from `path`.
 * - `selectBranch(section, label)` switches top-level sections without pushing the old
 *   sibling onto a back stack.
 * - `push(child, label)` drills deeper into the active branch.
 * - `replaceLeaf(node, label)` swaps the sibling leaf at the current depth (e.g. picking
 *   another repository inside Browse).
 * - `up()` / `back()` ascends to the parent segment.
 * - `down()` / `forward()` optionally re-descends the last ascended child trail when
 *   `allowForwardDescent` is true.
 */
struct TreeNavigator(Node)
{
    enum NavSemantics navSemantics = NavSemantics.hierarchy;

    struct Segment
    {
        Node node;
        string label;
    }

    Segment[] path;
    Segment[] descentTrail;
    bool allowForwardDescent = true;
    void delegate(const(Segment)[]) @safe onPathChanged;
    void delegate(Node) @safe onNodeChanged;

    void initRoot(Node root, string label) @safe
    {
        path = [Segment(root, label)];
        descentTrail.length = 0;
    }

    void attach(ref DuiApp app, void delegate(Node) @safe onChange) @trusted
    {
        onNodeChanged = onChange;
        auto selfPtr = &this;
        app.dew.setNavHandler((NavDirection dir) @trusted {
            return dir == NavDirection.back ? selfPtr.up() : selfPtr.down();
        });
    }

    void attachPath(ref DuiApp app, void delegate(const(Segment)[]) @safe onChange) @trusted
    {
        onPathChanged = onChange;
        auto selfPtr = &this;
        app.dew.setNavHandler((NavDirection dir) @trusted {
            return dir == NavDirection.back ? selfPtr.up() : selfPtr.down();
        });
    }

    void selectBranch(Node section, string label) @safe
    {
        Segment[] nextPath;
        if (!path.length)
            nextPath = [Segment(section, label)];
        else if (path[0].node == section)
            nextPath = [Segment(section, label.length ? label : path[0].label)];
        else
            nextPath = [path[0], Segment(section, label)];

        descentTrail.length = 0;
        if (path == nextPath)
            return;
        path = nextPath;
        notify();
    }

    void setPath(const(Segment)[] newPath) @safe
    {
        if (!newPath.length)
            return;
        descentTrail.length = 0;
        if (path == newPath)
            return;
        path = newPath.dup;
        notify();
    }

    void push(Node child, string label) @safe
    {
        const nextSeg = Segment(child, label);
        if (path.length && path[$ - 1] == nextSeg)
            return;
        if (descentTrail.length && descentTrail[$ - 1] == nextSeg)
            descentTrail = descentTrail[0 .. $ - 1];
        else
            descentTrail.length = 0;
        path ~= nextSeg;
        notify();
    }

    void replaceLeaf(Node node, string label) @safe
    {
        const nextSeg = Segment(node, label);
        descentTrail.length = 0;
        if (!path.length)
        {
            path = [nextSeg];
            notify();
            return;
        }
        if (path[$ - 1] == nextSeg)
            return;
        path[$ - 1] = nextSeg;
        notify();
    }

    bool up() @safe
    {
        if (path.length <= 1)
            return false;
        if (allowForwardDescent)
            descentTrail ~= path[$ - 1];
        path = path[0 .. $ - 1];
        notify();
        return true;
    }

    bool back() @safe
    {
        return up();
    }

    bool down() @safe
    {
        if (!allowForwardDescent || !descentTrail.length)
            return false;
        path ~= descentTrail[$ - 1];
        descentTrail = descentTrail[0 .. $ - 1];
        notify();
        return true;
    }

    bool forward() @safe
    {
        return down();
    }

    bool selectCrumb(size_t idx) @safe
    {
        if (idx >= path.length || idx + 1 == path.length)
            return false;
        while (path.length > idx + 1)
        {
            if (allowForwardDescent)
                descentTrail ~= path[$ - 1];
            path = path[0 .. $ - 1];
        }
        notify();
        return true;
    }

    bool popTo(size_t idx) @safe
    {
        return selectCrumb(idx);
    }

    @property size_t depth() const @safe @nogc pure nothrow
    {
        return path.length;
    }

    bool canUp() const @safe @nogc pure nothrow
    {
        return path.length > 1;
    }

    bool canBack() const @safe @nogc pure nothrow
    {
        return canUp();
    }

    bool canDown() const @safe @nogc pure nothrow
    {
        return allowForwardDescent && descentTrail.length > 0;
    }

    bool canForward() const @safe @nogc pure nothrow
    {
        return canDown();
    }

    Node currentNode() const @safe @nogc pure nothrow
    {
        return path.length ? path[$ - 1].node : Node.init;
    }

    Node currentRoute() const @safe @nogc pure nothrow
    {
        return currentNode();
    }

    string currentLabel() const @safe pure nothrow
    {
        return path.length ? path[$ - 1].label : "";
    }

    const(Segment)[] currentPath() const @safe @nogc pure nothrow
    {
        return path;
    }

    string[] currentCrumbs() const @safe pure nothrow
    {
        string[] out_;
        out_.reserve(path.length);
        foreach (ref seg; path)
            out_ ~= seg.label;
        return out_;
    }

    string backTooltip() const @safe pure nothrow
    {
        return path.length > 1 && path[$ - 2].label.length
            ? "Up to " ~ path[$ - 2].label
            : "Up";
    }

    string forwardTooltip() const @safe pure nothrow
    {
        return canForward() && descentTrail[$ - 1].label.length
            ? "Forward to " ~ descentTrail[$ - 1].label
            : "Forward";
    }

    private void notify() @safe
    {
        if (!path.length)
            return;
        if (onPathChanged !is null)
            onPathChanged(path);
        if (onNodeChanged !is null)
            onNodeChanged(path[$ - 1].node);
    }
}

/// Temporal linear history navigator with back/forward visit tape, independent breadcrumbs,
/// and automatic mouse Back/Forward + Alt+Left/Right support.
/// Best suited for browsers, file managers, wikis, docs readers, or hyperlinked graphs.
struct HistoryNavigator(Route)
{
    enum NavSemantics navSemantics = NavSemantics.history;

    struct Entry
    {
        Route route;
        string[] crumbs;
    }

    Entry[] history;
    size_t index;
    void delegate(Route) @safe onRouteChanged;
    void delegate(size_t) @safe onCrumbSelect;

    void attach(ref DuiApp app, void delegate(Route) @safe onChange) @trusted
    {
        onRouteChanged = onChange;
        auto selfPtr = &this;
        app.dew.setNavHandler((NavDirection dir) @trusted {
            return dir == NavDirection.back ? selfPtr.back() : selfPtr.forward();
        });
    }

    void initRoot(Route root, string label) @safe
    {
        history = [Entry(root, [label])];
        index = 0;
    }

    void navigate(Route route, string[] crumbs) @safe
    {
        if (history.length && index < history.length && history[index].route == route
            && history[index].crumbs == crumbs)
            return;
        if (history.length && index + 1 < history.length)
            history = history[0 .. index + 1];
        history ~= Entry(route, crumbs.dup);
        index = history.length - 1;
        notify();
    }

    void updateCrumbs(string[] crumbs) @safe
    {
        if (history.length && index < history.length)
            history[index].crumbs = crumbs.dup;
    }

    bool selectCrumb(size_t idx) @safe
    {
        if (onCrumbSelect is null)
            return false;
        onCrumbSelect(idx);
        return true;
    }

    bool canBack() const @safe @nogc pure nothrow
    {
        return index > 0;
    }

    bool canForward() const @safe @nogc pure nothrow
    {
        return history.length > 0 && index + 1 < history.length;
    }

    bool back() @safe
    {
        if (!canBack())
            return false;
        index--;
        notify();
        return true;
    }

    bool forward() @safe
    {
        if (!canForward())
            return false;
        index++;
        notify();
        return true;
    }

    Route currentRoute() const @safe @nogc pure nothrow
    {
        return history.length && index < history.length ? history[index].route : Route.init;
    }

    string[] currentCrumbs() const @safe pure nothrow
    {
        return history.length && index < history.length ? history[index].crumbs.dup : null;
    }

    string backTooltip() const @safe pure nothrow
    {
        if (!canBack())
            return "Back";
        const prev = history[index - 1].crumbs;
        return prev.length && prev[$ - 1].length ? "Back to " ~ prev[$ - 1] : "Back";
    }

    string forwardTooltip() const @safe pure nothrow
    {
        if (!canForward())
            return "Forward";
        const next = history[index + 1].crumbs;
        return next.length && next[$ - 1].length ? "Forward to " ~ next[$ - 1] : "Forward";
    }

    private void notify() @safe
    {
        if (onRouteChanged !is null && history.length && index < history.length)
            onRouteChanged(history[index].route);
    }
}

deprecated("Use TreeNavigator for hierarchical app navigation or HistoryNavigator for temporal browser-style history.")
alias PageNavigator = HistoryNavigator;

/// Back button wired to `NavStack.pop`.
Widget backButton(ref NavStack nav, const(char)[] label = "Back") @safe
{
    return Button(label).touchFriendly().onClick(() { nav.pop(); });
}

unittest
{
    static assert(isNavController!NavStack);
    static assert(isNavController!(TreeNavigator!int));
    static assert(isNavController!(HistoryNavigator!int));
}

unittest
{
    DuiApp app;
    NavStack nav;
    nav.attach(app);

    State!string page = State!string("home");
    app.bind(page);

    app.init((ref UiBuilder ui) {
        return Text("boot");
    }, new SoftwareBackend(240, 160));

    nav.replaceRoot("home", (ref UiBuilder ui) {
        page = "home";
        return VStack(
            Text("Home"),
            Button("Open").touchFriendly().onClick(() {
                nav.push("detail", (ref UiBuilder ui2) {
                    page = "detail";
                    return VStack(
                        Text("Detail"),
                        backButton(nav)
                    ).spacing(8).padding(12);
                });
            })
        ).spacing(8).padding(12);
    });
    app.frame();
    assert(nav.title == "home");
    assert(page.value == "home");

    // Tap Open
    float bx, by, bw, bh;
    bool found;
    foreach (ref n; app.dew.ui.store.nodes)
        if (n.kind == NodeKind.Button && n.text == "Open")
        {
            bx = n.x;
            by = n.y;
            bw = n.w;
            bh = n.h;
            found = true;
            break;
        }
    assert(found);
    assert(app.tap(bx + bw / 2, by + bh / 2));
    assert(nav.title == "detail");
    assert(page.value == "detail");
    assert(nav.depth == 2);
    assert(nav.breadcrumbs() == ["home", "detail"]);
    assert(nav.backTooltip() == "Up to home");

    // Mouse Back button navigates back automatically!
    assert(app.pointerAndFrame(mouseBack(10, 10)));
    assert(nav.title == "home");
    assert(nav.depth == 1);
    assert(nav.canForward);
    assert(nav.forwardTooltip() == "Forward to detail");

    // Mouse Forward button restores detail!
    assert(app.pointerAndFrame(mouseForward(10, 10)));
    assert(nav.title == "detail");

    // Alt+ArrowLeft navigates back via keyboard!
    KeyEvent altLeft;
    altLeft.key = "ArrowLeft";
    altLeft.phase = KeyPhase.Down;
    altLeft.alt = true;
    assert(app.key(altLeft));
    app.frame();
    assert(nav.title == "home");
}

unittest
{
    DuiApp app;
    TreeNavigator!int nav;
    int current = -1;
    size_t lastDepth = 0;
    nav.initRoot(0, "Home");
    nav.attach(app, (int n) { current = n; });
    nav.onPathChanged = (const(TreeNavigator!int.Segment)[] p) { lastDepth = p.length; };
    app.init((ref UiBuilder ui) => Text("ok"), new SoftwareBackend(200, 100));

    // Switching sibling branches does not build lateral history: Up always goes to root.
    nav.selectBranch(1, "Browse");
    assert(current == 1 && lastDepth == 2 && nav.currentCrumbs() == ["Home", "Browse"]);
    nav.selectBranch(2, "Tools");
    assert(current == 2 && lastDepth == 2 && nav.currentCrumbs() == ["Home", "Tools"]);
    assert(nav.backTooltip() == "Up to Home");
    assert(!nav.canForward());
    assert(nav.up());
    assert(current == 0 && lastDepth == 1 && !nav.canBack() && nav.canForward());
    assert(nav.forwardTooltip() == "Forward to Tools");
    assert(nav.down());
    assert(current == 2 && nav.currentCrumbs() == ["Home", "Tools"]);

    // Drill down, replace sibling leaf without piling depth, and clear descent trail.
    nav.selectBranch(1, "Browse");
    nav.push(10, "dui");
    assert(current == 10 && nav.depth == 3 && nav.currentCrumbs() == ["Home", "Browse", "dui"]);
    assert(nav.up());
    assert(current == 1 && nav.canForward() && nav.forwardTooltip() == "Forward to dui");
    assert(nav.down());
    assert(current == 10 && !nav.canForward());
    nav.replaceLeaf(11, "devhome");
    assert(current == 11 && nav.depth == 3 && nav.currentCrumbs() == ["Home", "Browse", "devhome"]);
    assert(!nav.canForward());

    // Crumb jump from depth 3 to root preserves step-by-step re-descent.
    assert(nav.selectCrumb(0));
    assert(current == 0 && nav.depth == 1 && nav.canForward());
    assert(nav.forwardTooltip() == "Forward to Browse");
    assert(nav.down());
    assert(current == 1 && nav.forwardTooltip() == "Forward to devhome");
    assert(nav.down());
    assert(current == 11 && !nav.canForward());

    // Mouse Back/Forward and Alt+ArrowLeft route through TreeNavigator.
    assert(app.pointer(mouseBack(5, 5)));
    assert(current == 1 && nav.canBack() && nav.canForward());
    assert(app.pointer(mouseForward(5, 5)));
    assert(current == 11);

    KeyEvent altLeft;
    altLeft.key = "ArrowLeft";
    altLeft.phase = KeyPhase.Down;
    altLeft.alt = true;
    assert(app.key(altLeft));
    assert(current == 1);

    // allowForwardDescent = false makes TreeNavigator strictly Up-only.
    nav.allowForwardDescent = false;
    assert(!nav.canForward());
    assert(!nav.down());
    assert(nav.up());
    assert(current == 0 && !nav.canForward() && !nav.down());
}

unittest
{
    DuiApp app;
    HistoryNavigator!int nav;
    int current;
    size_t clickedCrumb = size_t.max;
    nav.attach(app, (int r) { current = r; });
    nav.onCrumbSelect = (size_t idx) { clickedCrumb = idx; };
    nav.initRoot(0, "Home");
    app.init((ref UiBuilder ui) => Text("ok"), new SoftwareBackend(200, 100));

    nav.navigate(1, ["Home", "Settings"]);
    assert(current == 1 && nav.canBack && !nav.canForward);
    assert(nav.backTooltip() == "Back to Home");
    assert(nav.selectCrumb(0) && clickedCrumb == 0);

    // Branching after back truncates forward history.
    assert(app.pointer(mouseBack(5, 5)));
    assert(current == 0 && !nav.canBack && nav.canForward);
    assert(nav.forwardTooltip() == "Forward to Settings");
    assert(app.pointer(mouseForward(5, 5)));
    assert(current == 1);
    assert(nav.back());
    nav.navigate(2, ["Home", "Browse"]);
    assert(!nav.canForward() && nav.backTooltip() == "Back to Home");
}
