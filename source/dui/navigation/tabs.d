/// Tab strips, tabbed views, and stacked page switchers (`TabBar`, `TabView`, `PageStack`).
module dui.navigation.tabs;

import dew;
import dui.controls.button : StyledButton;
import dui.state;
import dui.theme : ButtonVariant;
import dui.theme_paint : SurfaceRole, hintSurface;

private ClickHandler makeSelectHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted { *statePtr = idx; };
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

/// Horizontal tab strip bound to `State!size_t activeTab`.
Widget TabBar(const(char)[][] tabs, ref State!size_t activeTab) @trusted
{
    Widget[] buttons;
    buttons.reserve(tabs.length);
    auto ptr = &activeTab;
    foreach (idx, label; tabs)
    {
        const active = activeTab.value == idx;
        buttons ~= StyledButton(label, ButtonVariant.segmented, makeSelectHandler(ptr, idx), false, active);
    }
    return hintSurface(
        HStack(buttons).spacing(4).padding(4).alignItems(AlignItems.Center),
        SurfaceRole.muted, true);
}

/// Tab bar + active tab content panel (replaces `TabWidget`).
Widget TabView(const(char)[][] tabs, ref State!size_t activeTab, Widget[] panels...) @safe
{
    return VStack(
        TabBar(tabs, activeTab),
        PageStack(activeTab.value, panels)
    ).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}
