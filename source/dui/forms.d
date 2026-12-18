/// Form helpers bound to `State` cells with full caret, selection, and `TextInputEvent` handling.
module dui.forms;

import dew;
import dui.context_menu : showContextMenu, standardTextContextMenuItems;
import dui.state;
import dui.text_edit;
import dui.theme_paint : hintTextEdit;
import std.conv : to;

/**
 * Text field bound to `State!string`.
 * Uses `TextEditState` for click-to-position, selection, UTF-8 editing, and `TextInputEvent`.
 */
Widget boundTextField(ref State!string text, const(char)[] placeholder = "…",
    void delegate() @safe onEnter = null, TextEditState explicitState = null,
    string fieldKey = null) @trusted
{
    auto ptr = &text;
    const key = fieldKey.length ? fieldKey : ("tf:" ~ to!string(cast(size_t) ptr));
    auto es = explicitState !is null ? explicitState : textEditStateFor(key, text.value.length);
    es.clampTo(text.value);

    auto w = TextField(text.value)
        .placeholder(placeholder)
        .width(Length.percent(100))
        .height(36)
        .clipContent(true)
        .cursor(CursorShape.IBeam)
        .focusable()
        .focusKey(key)
        .caret(cast(int) es.caret, cast(int) es.anchor, cast(int) es.caret)
        .textScroll(es.scrollX, es.scrollY)
        .onTextInput((TextInputEvent ev) @trusted {
            if (!ev.text.length) return;
            const cur = ptr.value;
            const beforeCaret = es.caret;
            const beforeAnchor = es.anchor;
            const kind = (es.hasSelection() || ev.text.length > 1 || ev.text == "\n" || ev.text == "\r")
                ? TextEditKind.atomic : TextEditKind.insert;
            es.notifyBeforeEdit(cur, beforeCaret, beforeAnchor, kind, ev.text);
            auto next = es.insertText(cur, ev.text);
            const isSp = ev.text.length == 1 && (ev.text[0] == ' ' || ev.text[0] == '\t');
            es.commitAfterEdit(es.caret, kind, ev.text.length, isSp);
            *ptr = next;
        })
        .onKey((KeyEvent ev) @trusted {
            bool changed;
            string cur = ptr.value;
            if (es.handleKey(ev, cur, false, changed, onEnter))
            {
                if (changed)
                    *ptr = cur;
            }
        })
        .onContextMenu((float x, float y) @trusted {
            showContextMenu(x, y, standardTextContextMenuItems(es, ptr, false));
        })
        .onPointer((PointerEvent ev) @trusted {
            if (ev.phase == PointerPhase.Down
                && (ev.kind != PointerKind.Mouse || ev.button == PointerButton.Left
                    || ev.button == PointerButton.Contact))
            {
                es.dragging = true;
                const pos = es.byteOffsetAtPoint(ptr.value, ev.x, ev.y);
                es.setCaret(pos, false, ptr.value);
            }
            else if (ev.phase == PointerPhase.Move && es.dragging)
            {
                const pos = es.byteOffsetAtPoint(ptr.value, ev.x, ev.y);
                es.setCaret(pos, true, ptr.value);
            }
            else if (ev.phase == PointerPhase.Up || ev.phase == PointerPhase.Cancel)
            {
                es.dragging = false;
            }
        });
    return hintTextEdit(w, es);
}

/// Checkbox bound to `State!bool`.
Widget boundCheckBox(ref State!bool flag, const(char)[] label) @safe
{
    return CheckBox(label, flag.value)
        .onClick(() { flag = !flag.value; });
}

/// Label + control column for forms.
Widget formRow(const(char)[] label, Widget control) @safe
{
    return VStack(
        Text(label).fontSize(12).bold(),
        control
    ).spacing(4).alignItems(AlignItems.Stretch);
}

unittest
{
    import dui.app;

    State!string name = State!string("hi");
    State!bool agree = State!bool(false);
    DuiApp app;
    app.bind(name);
    app.bind(agree);

    app.init((ref UiBuilder ui) {
        return VStack(
            formRow("Name", boundTextField(name, "Your name")),
            boundCheckBox(agree, "I agree")
        ).spacing(12).padding(16).width(320).height(200);
    }, new SoftwareBackend(320, 200));

    app.dew.resize(320, 200);
    app.frame();

    NodeId fieldId;
    foreach (i, ref n; app.dew.ui.store.nodes)
        if (n.kind == NodeKind.TextField)
        {
            fieldId = NodeId(cast(uint) i);
            break;
        }
    assert(fieldId.valid);
    app.dew.focus(fieldId);
    assert(app.textInput(textInput("!")));
    assert(name.value == "hi!");

    // Toggle checkbox via tap
    float cx, cy, cw, ch;
    bool found;
    foreach (ref n; app.dew.ui.store.nodes)
        if (n.kind == NodeKind.CheckBox)
        {
            cx = n.x;
            cy = n.y;
            cw = n.w;
            ch = n.h;
            found = true;
            break;
        }
    assert(found);
    assert(app.tap(cx + cw * 0.5f, cy + ch * 0.5f));
    assert(agree.value == true);
}
