/// Tab strips, tabbed views, and stacked page switchers (`TabBar`, `TabView`, `PageStack`, `AnimatedPageStack`).
module dui.navigation.tabs;

import dew;
import dew.layout : measureText;
import dui.anim : AnimationRegistry, EasingCurve, TransitionDirection, evaluatePageTransition;
import dui.controls.button : StyledButton;
import dui.state;
import dui.theme : ButtonVariant, ThemeTokens;
import dui.theme_paint : SurfaceRole, hintCustomPaint, hintPostPaint, hintSurface;
import std.algorithm : max;

private final class TabIndicatorBox
{
    float baseX = 0f;
}

private ClickHandler makeSelectHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted { *statePtr = idx; };
}

private ClickHandler makeAnimatedSelectHandler(State!size_t* statePtr, size_t idx,
    AnimationRegistry* anims, string transKey, string dirKey) @trusted
{
    return () @trusted {
        if (statePtr.value == idx)
            return;
        if (anims !is null && dirKey.length && transKey.length)
        {
            anims.setImmediate(dirKey, idx > statePtr.value ? 1.0f : -1.0f);
            anims.restartTo(transKey, 0.0f, 1.0f, 220f, EasingCurve.winuiDecelerate);
        }
        *statePtr = idx;
    };
}

/// Stacked page switcher (replaces `dlangui` `FrameLayout`); renders only `pages[activeIndex]`.
Widget PageStack(size_t activeIndex, Widget[] pages...) @safe
{
    if (!pages.length)
        return Container().flexGrow(1);
    const clamped = activeIndex < pages.length ? activeIndex : 0;
    return Container(pages[clamped])
        .width(Length.percent(100))
        .flexGrow(1);
}

/// Animated page switcher with WinUI-style decelerate slide + cross-fade.
Widget AnimatedPageStack(size_t activeIndex, AnimationRegistry* anims, string key,
    Widget[] pages, bool vertical = false, float slidePx = 22f) @trusted
{
    auto inner = PageStack(activeIndex, pages);
    if (anims is null || !key.length)
        return inner;
    const float t = anims.get(key, 1.0f);
    if (t >= 0.999f)
        return inner;
    const float dirVal = anims.get(key ~ ".dir", 1.0f);
    const dir = dirVal < 0f ? TransitionDirection.backward : TransitionDirection.forward;
    const f = evaluatePageTransition(t, dir, slidePx, vertical, anims.reducedMotion);
    if (f.offsetX != 0f || f.offsetY != 0f)
        inner = inner.translate(f.offsetX, f.offsetY);
    if (f.opacity < 0.999f)
        inner = inner.opacity(f.opacity);
    return inner.overflow(Overflow.clip);
}

/// Horizontal tab strip bound to `State!size_t activeTab`, with optional sliding underline indicator.
Widget TabBar(const(char)[][] tabs, ref State!size_t activeTab,
    AnimationRegistry* anims = null, string animKey = null) @trusted
{
    Widget[] buttons;
    buttons.reserve(tabs.length);
    auto ptr = &activeTab;
    const bool useAnim = anims !is null && animKey.length;
    TabIndicatorBox box = useAnim ? new TabIndicatorBox() : null;

    foreach (idx, label; tabs)
    {
        const active = activeTab.value == idx;
        auto handler = useAnim
            ? makeAnimatedSelectHandler(ptr, idx, anims, animKey ~ ".page", animKey ~ ".page.dir")
            : makeSelectHandler(ptr, idx);
        auto btn = StyledButton(label, ButtonVariant.segmented, handler, false, active);
        if (useAnim && active)
        {
            btn = hintCustomPaint(btn, (ref DisplayList, const ref ThemeTokens, float tx, float, float tw, float) @safe
            {
                anims.setIndicatorTarget(animKey ~ ".bar", tx - box.baseX, tw);
            });
        }
        buttons ~= btn;
    }

    auto bar = hintSurface(
        HStack(buttons).spacing(4f).padding(4).alignItems(AlignItems.Center),
        SurfaceRole.muted, true);

    if (useAnim)
    {
        bar = hintCustomPaint(bar, (ref DisplayList, const ref ThemeTokens, float bx, float, float, float) @safe
        {
            box.baseX = bx;
        });
        bar = hintPostPaint(bar, (ref DisplayList list, const ref ThemeTokens tokens,
            float bx, float by, float, float bh) @safe
        {
            float indX = 0f;
            float indW = 0f;
            if (anims.getIndicator(animKey ~ ".bar", indX, indW) && indW > 4f)
                list.fillRoundedRect(bx + indX + 6f, by + bh - 3.5f, max(6f, indW - 12f), 2.5f, 1.25f, tokens.colors.focusRing);
        });
    }
    return bar;
}

/// Tab bar + active tab content panel (with optional WinUI slide + cross-fade when `anims` is supplied).
Widget TabView(const(char)[][] tabs, ref State!size_t activeTab, Widget[] panels...) @safe
{
    return VStack(
        TabBar(tabs, activeTab),
        PageStack(activeTab.value, panels)
    ).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

/// Animated `TabView` with sliding tab underline and decelerate slide + fade page transitions.
Widget AnimatedTabView(const(char)[][] tabs, ref State!size_t activeTab,
    AnimationRegistry* anims, string animKey, Widget[] panels...) @trusted
{
    return VStack(
        TabBar(tabs, activeTab, anims, animKey),
        AnimatedPageStack(activeTab.value, anims, animKey ~ ".page", panels, false, 20f)
    ).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}
