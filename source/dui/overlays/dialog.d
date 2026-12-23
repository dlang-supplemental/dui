/// Modal dialog overlay widget (`Dialog`).
module dui.overlays.dialog;

import dew;
import dui.controls.button : IconButton;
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
        IconButton("X", () { open = false; }, ButtonVariant.plain)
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
