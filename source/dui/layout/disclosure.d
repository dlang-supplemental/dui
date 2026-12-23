/// Collapsible disclosure containers (`Expander`, `Accordion`, `AccordionSection`, `RevealBody`).
module dui.layout.disclosure;

import dew;
import dui.anim;
import dui.controls.button : StyledButton;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.text : Label;
import dui.icons_lucide;
import dui.layout.stack : Separator;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : max, min;

private ClickHandler makeAccordionToggleHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted {
        *statePtr = ((*statePtr).value == idx) ? size_t.max : idx;
    };
}

/// Shared animation registry for component animations (expanders). `DuiApp` ticks it.
AnimationRegistry componentAnims;

/// Default reveal duration.
enum float revealDurationMs = 220f;

private bool[string] revealSeen;
private float[string] revealHeights;

/// Eased 0..1 open progress for `key`, animating toward `open` with the sigmoid S-curve.
float revealProgress(string key, bool open, float durationMs = revealDurationMs) @trusted
{
    const target = open ? 1f : 0f;
    if (key !in revealSeen)
    {
        // First appearance: snap to the current state instead of animating from closed.
        revealSeen[key] = true;
        componentAnims.setImmediate(key, target);
        return target;
    }
    componentAnims.animateTo(key, target, durationMs, target, EasingCurve.easeInOutSigmoid);
    return componentAnims.get(key, target);
}

/// True while any reveal animation is running.
bool revealAnimating() @safe
{
    return componentAnims.hasActive();
}

/// Last measured natural height of the reveal body for `key` (0 if never measured).
float revealMeasuredHeight(string key) @trusted
{
    if (auto p = key in revealHeights)
        return *p;
    return 0f;
}

/// Clip container for expander contents. Give it a key unique within the app.
/// While animating, its height is `progress * natural height`, it clips its children, and a
/// gradient from transparent to `fadeTo` covers the lower part and ends at the bottom edge.
Widget RevealBody(string key, float progress, Widget content, ColorRgba fadeTo = ColorRgba.init, float fadeBandPx = 28f) @trusted
{
    const k = key.idup;
    const p = progress < 0 ? 0f : (progress > 1 ? 1f : progress);
    auto inner = VStack(content).spacing(0).width(Length.percent(100)).alignItems(AlignItems.Stretch);
    inner = hintPostPaint(inner, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h) @safe {
        if (h > revealMeasuredHeight(k))
            revealHeights[k] = h;
    });
    auto body = ScrollView(inner).width(Length.percent(100)).alignItems(AlignItems.Stretch).clipContent(true);
    const measured = revealMeasuredHeight(k);
    if (measured > 0f)
        body = body.height(measured * p);
    else if (p < 0.999f)
        body = body.height(0f); // 0 until first measured
    if (p < 0.999f)
    {
        const band = fadeBandPx;
        body = hintPostPaint(body, (ref DisplayList list, const ref ThemeTokens tokens,
            float x, float y, float w, float h) @safe {
            if (h <= 0 || w <= 0)
                return;
            const bh = min(band, h);
            const fade = fadeTo.a == 0 ? tokens.colors.cardBackground : fadeTo;
            const clear = ColorRgba(fade.r, fade.g, fade.b, 0);
            // Gradient band whose bottom edge coincides with the container's bottom edge.
            list.fillGradientRoundedRect(x, y + h - bh, w, bh, 0f, clear, fade, 180f);
        });
    }
    return body;
}

/// Single-section collapsible disclosure (HTML `<details><summary>` / .NET `Expander`).
Widget Expander(const(char)[] title, ref State!bool expanded, Widget content,
    const(char)[] summary = null, bool animate = true, string animKey = null) @trusted
{
    auto expPtr = &expanded;
    const isOpen = expanded.value;

    Widget[] hdrKids;
    hdrKids ~= Icon(isOpen ? lucideChevronDown() : lucideChevronRight(), 14).width(14).height(14);
    hdrKids ~= Label(title, LabelStyle.headline).flexGrow(1);
    if (summary.length)
        hdrKids ~= Badge(summary, BadgeVariant.secondary);

    auto header = hintSurface(
        HStack(hdrKids)
            .spacing(8)
            .paddingXY(8, 6)
            .width(Length.percent(100))
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @trusted { expPtr.value = !expPtr.value; }),
        SurfaceRole.listRow,
        false,
        4f);

    const key = "expander:" ~ (animKey.length ? animKey : title).idup;
    const progress = animate ? revealProgress(key, isOpen) : (isOpen ? 1f : 0f);

    if (progress <= 0.001f)
        return hintSurface(
            VStack(header).spacing(0).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch),
            SurfaceRole.card, true);

    auto bodyContent = Container(content).paddingXY(8, 6).width(Length.percent(100));
    return hintSurface(
        VStack(
            header,
            Separator(false),
            RevealBody(key, progress, bodyContent)
        ).spacing(4).padding(4).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);
}

/// Single collapsible section in an `Accordion`.
struct AccordionSection
{
    const(char)[] title;
    Widget content;
}

/// Collapsible accordion bound to `State!size_t openIndex` (`size_t.max` = all closed).
Widget Accordion(AccordionSection[] sections, ref State!size_t openIndex) @trusted
{
    Widget[] rows;
    auto ptr = &openIndex;
    foreach (idx, sec; sections)
    {
        const isOpen = openIndex.value == idx;
        auto caret = Icon(isOpen ? lucideChevronDown() : lucideChevronRight(), 14).width(14).height(14);
        auto hdr = StyledButton(sec.title, ButtonVariant.plain,
            makeAccordionToggleHandler(ptr, idx), false, isOpen).width(Length.percent(100));
        rows ~= HStack(caret, hdr).spacing(6).alignItems(AlignItems.Center).width(Length.percent(100));
        const akey = "accordion:" ~ sec.title.idup;
        const progress = revealProgress(akey, isOpen);
        if (progress > 0.001f)
            rows ~= RevealBody(akey, progress, Container(sec.content).padding(8).width(Length.percent(100)));
        if (idx + 1 < sections.length)
            rows ~= Separator(false);
    }
    return hintSurface(
        VStack(rows).spacing(4).padding(6).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);
}



unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;
    import dui.display.text : Label;
    assert(revealProgress("reveal-test", true) == 1f);
    assert(revealProgress("reveal-test-closed", false) == 0f);
    DuiApp app;
    app.init((ref UiBuilder ui) => VStack(
        RevealBody("rb", 0.5f, Label("Hidden content"), ColorRgba.rgb(25, 25, 30)),
        RevealBody("rb2", 1f, Label("Shown content"), ColorRgba.rgb(25, 25, 30))
    ).spacing(4).padding(8).width(300), new SoftwareBackend(320, 200));
    app.frame();
    app.frame();
    assert(revealMeasuredHeight("rb") > 0f);
    assert(revealMeasuredHeight("rb2") > 0f);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;
        import dui.state : State;
    import dui.display.text : Label;
    import core.thread : Thread;
    import core.time : msecs;

    State!bool open = State!bool(false);
    DuiApp app;
    app.bind(open);
    app.init((ref UiBuilder ui) => VStack(
        Expander("Details", open, VStack(Label("Line 1"), Label("Line 2"), Label("Line 3")).spacing(4), null, true, "ut")
    ).padding(8).width(300), new SoftwareBackend(320, 300));
    app.frame();
    float rootH()
    {
        return app.dew.ui.store[app.dew.root].h;
    }
    const closedH = rootH();
    open = true;
    float[] hs;
    bool sawGradient = false;
    foreach (i; 0 .. 60)
    {
        app.frame();
        hs ~= rootH();
        foreach (ref cmd; app.dew.list.cmds)
            if (cmd.hasGradient)
                sawGradient = true;
        if (!revealAnimating() && i > 2)
            break;
        app.tickAnimations();
        Thread.sleep(12.msecs);
    }
    const openH = hs[$ - 1];
    assert(openH > closedH + 20f, "expanded content should add height");
    bool sawIntermediate = false;
    foreach (h; hs)
        if (h > closedH + 2f && h < openH - 2f)
            sawIntermediate = true;
    assert(sawIntermediate, "expander should grow through intermediate heights");
    assert(sawGradient, "reveal should paint the fading transparency gradient");
    for (size_t i = 1; i < hs.length; i++)
        assert(hs[i] >= hs[i - 1] - 0.5f, "reveal height should grow monotonically");
}
