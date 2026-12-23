/// Navigation sidebar widget (`Sidebar`).
module dui.navigation.sidebar;

import dew;
import dui.controls.button : StyledButton;
import dui.state;
import dui.theme : ButtonVariant;
import dui.theme_paint : SurfaceRole, hintSurface;

private ClickHandler makeSelectHandler(State!size_t* statePtr, size_t idx) @trusted
{
    return () @trusted { *statePtr = idx; };
}

/// Navigation sidebar with stacked selectable items (defaults to 200px width).
Widget Sidebar(const(char)[][] items, ref State!size_t activeIndex, float sidebarWidth = 200) @trusted
{
    Widget[] rows;
    rows.reserve(items.length);
    auto ptr = &activeIndex;
    foreach (idx, item; items)
    {
        const isSelected = activeIndex.value == idx;
        rows ~= StyledButton(item, ButtonVariant.plain, makeSelectHandler(ptr, idx), false, isSelected)
            .width(Length.percent(100));
    }
    return hintSurface(
        VStack(rows)
            .spacing(4)
            .padding(8)
            .width(sidebarWidth)
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar, true);
}
