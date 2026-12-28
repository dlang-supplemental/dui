/// Text entry controls: `boundTextField`, `FieldBox`, `SearchField`, `boundTextArea`, `TextArea`, `InlineRenameTitle`.
module dui.controls.text;

import dew;
import dui.controls.button : StyledButton;
import dui.display.text : Label;
import dui.icons_lucide : lucideSearch;
import dui.overlays.menu : showContextMenu, standardTextContextMenuItems;
import dui.state;
import dui.text_edit;
import dui.theme;
import dui.theme_paint : SurfaceRole, hintLeadingIcon, hintSurface, hintTextEdit, hintTrailingKeyCombo;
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

/// Rounded single-line text field bound to a `State!string`.
Widget FieldBox(ref State!string target, const(char)[] placeholder, float heightPx = 32f,
    void delegate() @safe onEnter = null, TextEditState explicitState = null,
    string fieldKey = null) @trusted
{
    return hintSurface(
        boundTextField(target, placeholder, onEnter, explicitState, fieldKey)
            .width(Length.percent(100))
            .height(heightPx),
        SurfaceRole.none, false, 6f);
}

/// Single-line search input with a leading search icon rendered inside the text box,
/// and an optional right-aligned `KeyCombo` shortcut badge painted inside the box border (e.g. `"Ctrl+F"`).
Widget SearchField(ref State!string text, const(char)[] placeholder = "Search…",
    void delegate() @safe onEnter = null, float iconSize = 14f,
    const(char)[] shortcutHint = null, string fieldKey = null) @trusted
{
    auto w = boundTextField(text, placeholder, onEnter, null, fieldKey);
    w = hintLeadingIcon(w, lucideSearch(), iconSize);
    if (shortcutHint.length)
        w = hintTrailingKeyCombo(w, shortcutHint);
    return w;
}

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

/// Themed multiline text area (replaces `EditBox`).
Widget TextArea(ref State!string text, const(char)[] placeholder = "Type here...", float boxHeight = 120) @safe
{
    return boundTextArea(text, placeholder).height(boxHeight);
}


/**
 * Title label that switches into an inline `TextField` on click so recordings
 * and documents can be renamed smoothly in place.
 */
Widget InlineRenameTitle(
    ref State!string text,
    ref State!bool editing,
    void delegate(string) @safe onCommit,
    void delegate() @safe onCancel = null
) @trusted
{
    auto editPtr = &editing;
    auto txtPtr = &text;
    if (editing.value)
    {
        auto field = boundTextField(text, "Name...", () @trusted {
            const val = (*txtPtr).value;
            *editPtr = false;
            if (onCommit !is null)
                onCommit(val);
        }).flexGrow(1).height(32f);

        auto saveBtn = StyledButton("Save", ButtonVariant.accent, () @trusted {
            const val = (*txtPtr).value;
            *editPtr = false;
            if (onCommit !is null)
                onCommit(val);
        });
        auto cancelBtn = StyledButton("Cancel", ButtonVariant.plain, () @trusted {
            *editPtr = false;
            if (onCancel !is null)
                onCancel();
        });
        return HStack(field, saveBtn, cancelBtn)
            .spacing(6)
            .alignItems(AlignItems.Center)
            .flexGrow(1);
    }

    auto lbl = Label(text.value.length ? text.value : "Untitled", LabelStyle.title1);
    auto clickBox = HStack(lbl)
        .paddingXY(4, 2)
        .alignItems(AlignItems.Center)
        .focusable(true)
        .cursor(CursorShape.IBeam)
        .onClick(() @trusted { *editPtr = true; });
    return hintSurface(clickBox, SurfaceRole.listRow, false, 6f);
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

unittest
{
    import dui.app;

    State!string q = State!string("abc");
    DuiApp app;
    app.bind(q);
    app.init((ref UiBuilder ui) {
        return SearchField(q, "Find settings…").width(240).height(32);
    }, new SoftwareBackend(260, 60));

    app.dew.resize(260, 60);
    app.frame();

    NodeId tfId;
    foreach (i, ref n; app.dew.ui.store.nodes)
        if (n.kind == NodeKind.TextField)
            tfId = NodeId(cast(uint) i);
    assert(tfId.valid);
    const h = app.paintHints.lookup(tfId);
    assert(h.leadingIcon !is null);
    assert(h.editStatePtr != 0);
    auto es = cast(TextEditState) cast(void*) h.editStatePtr;
    assert(es.lastLeadingInset > 10.0f);
    assert(es.byteOffsetAtPoint("abc", es.lastX + 4, es.lastY + 12) == 0);
    bool drewIconStroke;
    foreach (ref cmd; app.dew.list.cmds)
        if (cmd.op == DrawOp.PathStroke || cmd.op == DrawOp.StrokeCircle)
            drewIconStroke = true;
    assert(drewIconStroke);
}
