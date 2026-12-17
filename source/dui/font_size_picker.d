/// Compound font-size stepper + dropdown preview menu (`[ A- | 14 pt ▾ | A+ ]`).
module dui.font_size_picker;

import dew;
import dui.components;
import dui.icons_lucide;
import dui.state;
import dui.theme;
import dui.theme_paint;
import std.algorithm : clamp;
import std.conv : to;
import std.format : format;

static immutable int[] standardFontSizes = [8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64];

final class FontSizePickerState
{
    State!string customSizeInput;
    float dropdownWidth = 280f;
    float dropdownHeight = 320f;

    this(int currentSize = 14) @safe
    {
        customSizeInput = State!string(to!string(currentSize));
    }
}

private ClickHandler makePickSizeHandler(void delegate(int) @safe onPick, void delegate() @safe onClose, int sz) @safe
{
    return () @safe {
        if (onPick !is null)
            onPick(sz);
        if (onClose !is null)
            onClose();
    };
}

/// Single bordered compound control `[ A- | 14 pt ▾ | A+ ]`.
Widget FontSizeControl(int currentSize, void delegate(int) @safe onSizeChanged,
    ClickHandler onOpenDropdown, bool dropdownOpen = false,
    int minPt = 8, int maxPt = 72) @safe
{
    auto decBtn = hintSurface(
        HStack(Label("A-", LabelStyle.secondary))
            .paddingXY(8, 4)
            .height(26)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @safe {
                if (onSizeChanged !is null)
                    onSizeChanged(clamp(currentSize - 1, minPt, maxPt));
            }),
        SurfaceRole.listRow, false, 4f);

    auto centerBtn = hintSurface(
        HStack(
            Label(format("%s pt", currentSize), LabelStyle.secondary),
            Icon(lucideChevronDown(), 12).width(12).height(12)
        )
        .spacing(4)
        .paddingXY(8, 4)
        .height(26)
        .alignItems(AlignItems.Center)
        .focusable(true)
        .touchFriendly(true)
        .cursor(CursorShape.Pointer)
        .onClick(onOpenDropdown),
        dropdownOpen ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 4f);

    auto incBtn = hintSurface(
        HStack(Label("A+", LabelStyle.secondary))
            .paddingXY(8, 4)
            .height(26)
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @safe {
                if (onSizeChanged !is null)
                    onSizeChanged(clamp(currentSize + 1, minPt, maxPt));
            }),
        SurfaceRole.listRow, false, 4f);

    return hintSurface(
        HStack(decBtn, Separator(true), centerBtn, Separator(true), incBtn)
            .spacing(0)
            .padding(1)
            .height(28)
            .alignItems(AlignItems.Center),
        SurfaceRole.tabActive, true, 6f);
}

/// Scrollable, resizable font-size dropdown menu with custom numeric input at top and live font-size previews.
Widget buildFontSizeDropdownMenu(int currentSize, FontSizePickerState st,
    void delegate(int) @safe onPick, void delegate() @safe onClose,
    int minPt = 8, int maxPt = 72) @safe
{
    void applyCustom() @safe
    {
        try
        {
            import std.string : strip;
            const v = clamp(to!int(st.customSizeInput.value.strip()), minPt, maxPt);
            if (onPick !is null)
                onPick(v);
            if (onClose !is null)
                onClose();
        }
        catch (Exception)
        {
        }
    }

    auto customRow = HStack(
        TextField(st.customSizeInput.value)
            .placeholder("Size (pt)")
            .height(28)
            .flexGrow(1)
            .focusKey("font-size-custom-input")
            .onTextInput((TextInputEvent ev) @safe {
                foreach (ch; ev.text)
                    if (ch >= '0' && ch <= '9')
                        st.customSizeInput = st.customSizeInput.value ~ [ch];
            })
            .onKey((KeyEvent ev) @safe {
                if (ev.phase != KeyPhase.Down && ev.phase != KeyPhase.Repeat) return;
                if (ev.key == "Backspace" && st.customSizeInput.value.length)
                    st.customSizeInput = st.customSizeInput.value[0 .. $ - 1];
                else if (ev.key == "Enter")
                    applyCustom();
            }),
        StyledButton("Set", ButtonVariant.bordered, &applyCustom).height(28)
    ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center);

    Widget[] rows;
    foreach (sz; standardFontSizes)
    {
        const bool sel = sz == currentSize;
        const float previewPt = cast(float) clamp(sz, 8, 42);
        auto row = hintSurface(
            HStack(
                Label(format("%s pt", sz), sel ? LabelStyle.headline : LabelStyle.secondary).width(52),
                Text("AaBbCc 123").fontSize(previewPt).bold(sel).flexGrow(1)
            )
            .spacing(8)
            .paddingXY(8, 5)
            .width(Length.percent(100))
            .alignItems(AlignItems.Center)
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(makePickSizeHandler(onPick, onClose, sz)),
            sel ? SurfaceRole.listRowSelected : SurfaceRole.listRow, false, 4f);
        rows ~= row;
    }

    return VStack(
        customRow,
        Separator(false),
        ScrollView(rows)
            .spacing(2)
            .padding(2)
            .width(Length.percent(100))
            .flexGrow(1)
            .alignItems(AlignItems.Stretch)
    )
    .spacing(6)
    .padding(4)
    .width(Length.percent(100))
    .height(Length.percent(100))
    .alignItems(AlignItems.Stretch);
}
