/// Navigation stacks & de-facto mouse/keyboard back-forward history for DUI apps.
module dui.navigation.router;

import dew;
import dui.app;
import dui.state;

alias PageBuilder = RootBuilder;

struct NavPage
{
    string title;
    PageBuilder build;
}

/**
 * Stack navigator with forward history.
 *
 * `attach(app)` automatically wires `NavStack` to `app.dew.setNavHandler` so mouse
 * Back/Forward buttons and `Alt+Left`/`Alt+Right` work out of the box.
 */
struct NavStack
{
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

    private void applyTop() @safe
    {
        if (app is null || !stack.length)
            return;
        app.buildRoot = stack[$ - 1].build;
        app.requestRebuild();
    }
}

/// Generic multi-page route navigator with back/forward history, breadcrumbs, and
/// automatic mouse Back/Forward + Alt+Left/Right support for any paged DUI app.
struct PageNavigator(Route)
{
    struct Entry
    {
        Route route;
        string[] crumbs;
    }

    Entry[] history;
    size_t index;
    void delegate(Route) @safe onRouteChanged;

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

    private void notify() @safe
    {
        if (onRouteChanged !is null && history.length && index < history.length)
            onRouteChanged(history[index].route);
    }
}

/// Back button wired to `NavStack.pop`.
Widget backButton(ref NavStack nav, const(char)[] label = "Back") @safe
{
    return Button(label).touchFriendly().onClick(() { nav.pop(); });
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

    // Mouse Back button navigates back automatically!
    assert(app.pointerAndFrame(mouseBack(10, 10)));
    assert(nav.title == "home");
    assert(nav.depth == 1);
    assert(nav.canForward);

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
    PageNavigator!int nav;
    int current;
    nav.attach(app, (int r) { current = r; });
    nav.initRoot(0, "Home");
    app.init((ref UiBuilder ui) => Text("ok"), new SoftwareBackend(200, 100));
    nav.navigate(1, ["Home", "Settings"]);
    assert(current == 1 && nav.canBack && !nav.canForward);
    assert(app.pointer(mouseBack(5, 5)));
    assert(current == 0 && !nav.canBack && nav.canForward);
    assert(app.pointer(mouseForward(5, 5)));
    assert(current == 1);
}
