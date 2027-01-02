/// Modal dialog overlay widget (`Dialog`).
module dui.overlays.dialog;

import dew;
import dui.controls.button : DialogCloseButton;
import dui.display.text : Label;
import dui.layout.stack : Separator;
import dui.state;
import dui.theme : ButtonVariant, LabelStyle;
import dui.theme_paint : SurfaceRole, hintSurface;

/// Modal dialog overlay (replaces `Dialog`). Returns empty container when `!open.value`.
Widget Dialog(ref State!bool open, const(char)[] title, Widget bodyContent, Widget[] actions...) @safe
{
    if (!open.value)
        return Container().width(0).height(0);

    auto header = HStack(
        Label(title, LabelStyle.title2),
        Spacer(),
        DialogCloseButton(() @safe { open = false; })
    ).width(Length.percent(100)).alignItems(AlignItems.Center);

    Widget[] dialogKids = [header, Separator(false), bodyContent];
    if (actions.length)
        dialogKids ~= HStack(Spacer(), HStack(actions).spacing(8))
            .width(Length.percent(100))
            .alignItems(AlignItems.Center);

    auto surface = hintSurface(
        VStack(dialogKids).spacing(12).padding(16).width(420).alignItems(AlignItems.Stretch),
        SurfaceRole.dialogSurface, true);

    return hintSurface(
        VStack(surface)
            .padding(24)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .alignItems(AlignItems.Center)
            .justifyContent(JustifyContent.Center),
        SurfaceRole.dialogBackdrop);
}

unittest
{
    import dew.backend.software : SoftwareBackend;
    import dui.app : DuiApp;
    import dui.controls.button : StyledButton;

    State!bool open = State!bool(true);
    DuiApp app;
    app.bind(open);
    app.init((ref UiBuilder ui) @trusted {
        return Dialog(open, "Example", Label("Body", LabelStyle.body),
            StyledButton("OK", ButtonVariant.accent, () @safe { open = false; }));
    }, new SoftwareBackend(520, 360));
    app.dew.resize(520, 360);
    app.requestRebuild();
    app.frame(0);

    bool sawTitle;
    bool sawLiteralX;
    bool sawCloseIcon;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.text == "Example")
            sawTitle = true;
        if ((n.kind == NodeKind.Text || n.kind == NodeKind.Button)
            && (n.text == "X" || n.text == "x" || n.text == "×"))
            sawLiteralX = true;
        if (n.kind == NodeKind.Icon && n.icon !is null)
            sawCloseIcon = true;
    }
    assert(sawTitle);
    assert(!sawLiteralX);
    assert(sawCloseIcon);
}
