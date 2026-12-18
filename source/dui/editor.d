/// Multiline text editing helpers bound to `State` with caret, selection, and `TextInputEvent`.
module dui.editor;

import dew;
import dui.context_menu : showContextMenu, standardTextContextMenuItems;
import dui.state;
import dui.text_edit;
import dui.theme_paint : hintTextEdit;
import std.conv : to;

/**
 * Multiline text area bound to `State!string`.
 * Supports click-to-position, selection, arrows/Home/End/Delete/Backspace, clipboard, and `TextInputEvent`.
 */
Widget boundTextArea(ref State!string text, const(char)[] placeholder = "…",
    float minHeight = 160, TextEditState explicitState = null, string fieldKey = null) @trusted
{
    auto ptr = &text;
    const key = fieldKey.length ? fieldKey : ("ta:" ~ to!string(cast(size_t) ptr));
    auto es = explicitState !is null ? explicitState : textEditStateFor(key, text.value.length);
    es.clampTo(text.value);

    auto w = TextField(text.value)
        .placeholder(placeholder)
        .multiline(true)
        .width(Length.percent(100))
        .height(minHeight)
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
            if (es.handleKey(ev, cur, true, changed))
            {
                if (changed)
                    *ptr = cur;
            }
        })
        .onContextMenu((float x, float y) @trusted {
            showContextMenu(x, y, standardTextContextMenuItems(es, ptr, true));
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

unittest
{
    import dui.app;

    State!string body_ = State!string("a");
    DuiApp app;
    app.bind(body_);
    app.init((ref UiBuilder ui) {
        return boundTextArea(body_, "note", 80).width(200);
    }, new SoftwareBackend(220, 120));
    app.dew.resize(220, 120);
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
    assert(app.key(keyDown("Enter")));
    assert(body_.value == "a\n");
    assert(app.textInput(textInput("b")));
    assert(body_.value == "a\nb");
}
