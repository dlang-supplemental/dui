/// Full-featured text editing state: UTF-8 caret, selection, click-to-position, drag, clipboard.
module dui.text_edit;

import core.time : MonoTime;
import dew;
import dui.clipboard : copyText, pasteText;
import std.algorithm : max, min;
import std.math : isNaN;

/// Logical kind of text mutation for undo coalescing boundaries.
enum TextEditKind : ubyte
{
    none,
    insert,
    deleteBack,
    deleteForward,
    atomic,
}

/// Snapshot of text + selection for undo/redo.
struct TextEditSnapshot
{
    string text;
    size_t caret;
    size_t anchor;
}

/// Persistent editing state for a single-line or multiline `TextField`.
final class TextEditState
{
    size_t caret;
    size_t anchor;
    float scrollX = 0;
    float scrollY = 0;
    float preferredX = float.nan;
    bool dragging;
    MonoTime lastInteraction;
    // Cached node layout for pointer hit-testing
    float lastX = 0, lastY = 0, lastW = 0, lastH = 0, lastPadX = 0, lastPadY = 0;
    float lastLeadingInset = 0;
    float lastFontSize = 14;
    bool lastBold;
    const(char)[] lastFontFamily;
    bool lastMultiline;

    /// Optional host hooks (e.g. document-level undo stack in Notorious).
    void delegate(string beforeText, size_t beforeCaret, size_t beforeAnchor,
        TextEditKind kind, bool startsNewBoundary) @safe onBeforeEdit;
    bool delegate(bool isRedo) @safe onExternalUndoRedo;

    private TextEditSnapshot[] _undoStack;
    private TextEditSnapshot[] _redoStack;
    private size_t _maxHistory = 256;
    private TextEditKind _lastEditKind = TextEditKind.none;
    private MonoTime _lastEditTime;
    private size_t _lastCaretAfterEdit = size_t.max;
    private size_t _burstChars = 0;
    private bool _lastInsertWasSpace = false;

    this() @safe nothrow
    {
        lastInteraction = MonoTime.currTime;
        _lastEditTime = MonoTime.currTime;
    }

    bool canUndo() const @safe @nogc pure nothrow
    {
        return _undoStack.length > 0;
    }

    bool canRedo() const @safe @nogc pure nothrow
    {
        return _redoStack.length > 0;
    }

    void flushUndoBoundary() @safe @nogc nothrow
    {
        _lastEditKind = TextEditKind.none;
        _burstChars = 0;
        _lastCaretAfterEdit = size_t.max;
        _lastInsertWasSpace = false;
    }

    void clearHistory() @safe nothrow
    {
        _undoStack = null;
        _redoStack = null;
        flushUndoBoundary();
    }

    void resetForExternalValue(const(char)[] text) @safe nothrow
    {
        clearHistory();
        preferredX = float.nan;
        clampTo(text);
    }

    bool willStartNewBoundary(TextEditKind kind, size_t beforeCaret,
        const(char)[] inserted = null) const @safe nothrow
    {
        if (_lastEditKind == TextEditKind.none || kind == TextEditKind.atomic
            || _lastEditKind == TextEditKind.atomic)
            return true;
        if (kind != _lastEditKind)
            return true;
        if (beforeCaret != _lastCaretAfterEdit)
            return true;
        if ((MonoTime.currTime - _lastEditTime).total!"msecs" >= 700)
            return true;
        if (_burstChars >= 24)
            return true;
        if (kind == TextEditKind.insert && inserted.length)
        {
            foreach (c; inserted)
                if (c == '\n' || c == '\r')
                    return true;
            const curSpace = inserted.length == 1 && (inserted[0] == ' ' || inserted[0] == '\t');
            if (_lastInsertWasSpace && !curSpace)
                return true;
        }
        return false;
    }

    void notifyBeforeEdit(string beforeText, size_t beforeCaret, size_t beforeAnchor,
        TextEditKind kind, const(char)[] inserted = null) @safe
    {
        const startsNew = willStartNewBoundary(kind, beforeCaret, inserted);
        if (onBeforeEdit !is null)
            onBeforeEdit(beforeText, beforeCaret, beforeAnchor, kind, startsNew);
        if (startsNew || _undoStack.length == 0)
        {
            _undoStack ~= TextEditSnapshot(beforeText, beforeCaret, beforeAnchor);
            if (_undoStack.length > _maxHistory)
                _undoStack = _undoStack[_undoStack.length - _maxHistory .. $];
            _burstChars = 0;
        }
        _redoStack = null;
    }

    void commitAfterEdit(size_t afterCaret, TextEditKind kind, size_t charsDelta,
        bool isSpace = false) @safe nothrow
    {
        _lastEditKind = kind;
        _lastEditTime = MonoTime.currTime;
        _lastCaretAfterEdit = afterCaret;
        _burstChars += charsDelta;
        _lastInsertWasSpace = isSpace;
    }

    bool undo(ref string text) @safe nothrow
    {
        if (!_undoStack.length)
            return false;
        _redoStack ~= TextEditSnapshot(text, caret, anchor);
        if (_redoStack.length > _maxHistory)
            _redoStack = _redoStack[_redoStack.length - _maxHistory .. $];
        auto snap = _undoStack[$ - 1];
        _undoStack.length--;
        text = snap.text;
        caret = snap.caret;
        anchor = snap.anchor;
        preferredX = float.nan;
        clampTo(text);
        flushUndoBoundary();
        touchBlink();
        return true;
    }

    bool redo(ref string text) @safe nothrow
    {
        if (!_redoStack.length)
            return false;
        _undoStack ~= TextEditSnapshot(text, caret, anchor);
        if (_undoStack.length > _maxHistory)
            _undoStack = _undoStack[_undoStack.length - _maxHistory .. $];
        auto snap = _redoStack[$ - 1];
        _redoStack.length--;
        text = snap.text;
        caret = snap.caret;
        anchor = snap.anchor;
        preferredX = float.nan;
        clampTo(text);
        flushUndoBoundary();
        touchBlink();
        return true;
    }

    bool hasSelection() const @safe @nogc pure nothrow
    {
        return caret != anchor;
    }

    void selectionRange(out size_t lo, out size_t hi) const @safe @nogc pure nothrow
    {
        lo = min(caret, anchor);
        hi = max(caret, anchor);
    }

    void clampTo(const(char)[] text) @safe @nogc pure nothrow
    {
        if (caret > text.length)
            caret = text.length;
        if (anchor > text.length)
            anchor = text.length;
        caret = snapUtf8Boundary(text, caret);
        anchor = snapUtf8Boundary(text, anchor);
    }

    void touchBlink() @safe nothrow
    {
        lastInteraction = MonoTime.currTime;
    }

    bool caretVisible(bool blinkEnabled = true, uint holdMs = 500, uint periodMs = 530) const @safe nothrow
    {
        if (!blinkEnabled)
            return true;
        const ms = (MonoTime.currTime - lastInteraction).total!"msecs";
        if (ms < holdMs)
            return true;
        const p = periodMs > 0 ? periodMs : 530;
        return ((ms / p) % 2) == 0;
    }

    void setCaret(size_t pos, bool keepAnchor, string text, bool preservePreferredX = false) @safe nothrow
    {
        caret = snapUtf8Boundary(text, min(pos, text.length));
        if (!keepAnchor)
            anchor = caret;
        if (!preservePreferredX)
            preferredX = float.nan;
        touchBlink();
    }

    /// Replace selection (or insert at caret) with `inserted`, returning updated string.
    string insertText(string current, string inserted) @safe nothrow
    {
        clampTo(current);
        size_t lo, hi;
        selectionRange(lo, hi);
        auto next = current[0 .. lo] ~ inserted ~ current[hi .. $];
        caret = lo + inserted.length;
        anchor = caret;
        preferredX = float.nan;
        touchBlink();
        return next;
    }

    string backspace(string current, bool byWord = false) @safe nothrow
    {
        clampTo(current);
        if (hasSelection())
            return insertText(current, "");
        if (caret == 0)
            return current;
        const delFrom = byWord ? prevWordBoundary(current, caret) : prevCodepoint(current, caret);
        auto next = current[0 .. delFrom] ~ current[caret .. $];
        caret = delFrom;
        anchor = caret;
        preferredX = float.nan;
        touchBlink();
        return next;
    }

    string deleteForward(string current, bool byWord = false) @safe nothrow
    {
        clampTo(current);
        if (hasSelection())
            return insertText(current, "");
        if (caret >= current.length)
            return current;
        const delTo = byWord ? nextWordBoundary(current, caret) : nextCodepoint(current, caret);
        auto next = current[0 .. caret] ~ current[delTo .. $];
        anchor = caret;
        preferredX = float.nan;
        touchBlink();
        return next;
    }

    /// Handle structural keys (`KeyEvent`); returns true if handled, and sets `textChanged` if modified.
    bool handleKey(KeyEvent ev, ref string text, bool multiline, out bool textChanged,
        void delegate() @safe onEnter = null) @safe
    {
        textChanged = false;
        if (ev.phase != KeyPhase.Down && ev.phase != KeyPhase.Repeat)
            return false;
        clampTo(text);

        if (ev.ctrl && !ev.alt)
        {
            if (!ev.shift && (ev.key == "Z" || ev.key == "z"))
            {
                if (onExternalUndoRedo !is null)
                {
                    if (onExternalUndoRedo(false))
                        return true;
                }
                else if (undo(text))
                {
                    textChanged = true;
                    return true;
                }
                return true;
            }
            if ((ev.shift && (ev.key == "Z" || ev.key == "z"))
                || (!ev.shift && (ev.key == "Y" || ev.key == "y")))
            {
                if (onExternalUndoRedo !is null)
                {
                    if (onExternalUndoRedo(true))
                        return true;
                }
                else if (redo(text))
                {
                    textChanged = true;
                    return true;
                }
                return true;
            }
            if (ev.key == "A" || ev.key == "a")
            {
                anchor = 0;
                caret = text.length;
                preferredX = float.nan;
                touchBlink();
                return true;
            }
            if (ev.key == "C" || ev.key == "c")
            {
                if (hasSelection())
                {
                    size_t lo, hi;
                    selectionRange(lo, hi);
                    copyText(text[lo .. hi]);
                    return true;
                }
                return false;
            }
            if (ev.key == "X" || ev.key == "x")
            {
                if (hasSelection())
                {
                    size_t lo, hi;
                    selectionRange(lo, hi);
                    copyText(text[lo .. hi]);
                    notifyBeforeEdit(text, caret, anchor, TextEditKind.atomic);
                    text = insertText(text, "");
                    commitAfterEdit(caret, TextEditKind.atomic, 0);
                    textChanged = true;
                    return true;
                }
                return false;
            }
            if (ev.key == "V" || ev.key == "v")
            {
                auto clip = pasteText();
                if (clip.length)
                {
                    if (!multiline)
                        clip = stripNewlines(clip);
                    notifyBeforeEdit(text, caret, anchor, TextEditKind.atomic, clip);
                    text = insertText(text, clip);
                    commitAfterEdit(caret, TextEditKind.atomic, clip.length);
                    textChanged = true;
                    return true;
                }
                return false;
            }
        }

        if (ev.key == "Backspace")
        {
            if (hasSelection() || caret > 0)
            {
                const kind = hasSelection() ? TextEditKind.atomic : TextEditKind.deleteBack;
                const beforeText = text;
                const beforeCaret = caret;
                const beforeAnchor = anchor;
                auto next = backspace(text, ev.ctrl);
                if (next != beforeText)
                {
                    notifyBeforeEdit(beforeText, beforeCaret, beforeAnchor, kind);
                    text = next;
                    commitAfterEdit(caret, kind, 1);
                    textChanged = true;
                }
            }
            return true;
        }
        if (ev.key == "Delete")
        {
            if (hasSelection() || caret < text.length)
            {
                const kind = hasSelection() ? TextEditKind.atomic : TextEditKind.deleteForward;
                const beforeText = text;
                const beforeCaret = caret;
                const beforeAnchor = anchor;
                auto next = deleteForward(text, ev.ctrl);
                if (next != beforeText)
                {
                    notifyBeforeEdit(beforeText, beforeCaret, beforeAnchor, kind);
                    text = next;
                    commitAfterEdit(caret, kind, 1);
                    textChanged = true;
                }
            }
            return true;
        }
        if (ev.key == "Enter")
        {
            if (multiline)
            {
                notifyBeforeEdit(text, caret, anchor, TextEditKind.atomic, "\n");
                text = insertText(text, "\n");
                commitAfterEdit(caret, TextEditKind.atomic, 1);
                textChanged = true;
                return true;
            }
            else if (onEnter !is null)
            {
                onEnter();
                return true;
            }
            return false;
        }
        if (ev.key == "ArrowLeft")
        {
            if (!ev.shift && hasSelection())
            {
                size_t lo, hi;
                selectionRange(lo, hi);
                setCaret(lo, false, text);
            }
            else
            {
                const nextPos = ev.ctrl ? prevWordBoundary(text, caret) : prevCodepoint(text, caret);
                setCaret(nextPos, ev.shift, text);
            }
            return true;
        }
        if (ev.key == "ArrowRight")
        {
            if (!ev.shift && hasSelection())
            {
                size_t lo, hi;
                selectionRange(lo, hi);
                setCaret(hi, false, text);
            }
            else
            {
                const nextPos = ev.ctrl ? nextWordBoundary(text, caret) : nextCodepoint(text, caret);
                setCaret(nextPos, ev.shift, text);
            }
            return true;
        }
        if (ev.key == "Home")
        {
            const lineStart = multiline ? findLineStart(text, caret) : 0;
            setCaret(lineStart, ev.shift, text);
            return true;
        }
        if (ev.key == "End")
        {
            const lineEnd = multiline ? findLineEnd(text, caret) : text.length;
            setCaret(lineEnd, ev.shift, text);
            return true;
        }
        if (ev.key == "ArrowUp" && multiline)
        {
            const nextPos = moveVerticalVisual(text, caret, -1, lastFontSize, lastBold, lastFontFamily, preferredX);
            setCaret(nextPos, ev.shift, text, true);
            return true;
        }
        if (ev.key == "ArrowDown" && multiline)
        {
            const nextPos = moveVerticalVisual(text, caret, +1, lastFontSize, lastBold, lastFontFamily, preferredX);
            setCaret(nextPos, ev.shift, text, true);
            return true;
        }
        return false;
    }

    /// Map a pointer coordinate `(px, py)` inside the field into a UTF-8 byte offset.
    size_t byteOffsetAtPoint(string text, float px, float py) const @safe nothrow
    {
        if (!text.length)
            return 0;
        const innerX = lastX + lastPadX + 6 + lastLeadingInset;
        const relX = (px - innerX) + scrollX;
        if (!lastMultiline)
            return closestByteInSlice(text, relX, lastFontSize, lastBold, lastFontFamily);

        const lineH = lastFontSize * 1.35f;
        const innerY = lastY + lastPadY + 2 + lastFontSize * 0.05f;
        const relY = (py - innerY) + scrollY;
        const int targetLine = max(0, cast(int)(relY / (lineH > 1 ? lineH : 18)));
        size_t lineIdx = 0;
        size_t start = 0;
        foreach (i, ch; text)
        {
            if (ch == '\n')
            {
                if (cast(int) lineIdx == targetLine)
                {
                    auto seg = text[start .. i];
                    if (seg.length && seg[$ - 1] == '\r')
                        seg = seg[0 .. $ - 1];
                    return start + closestByteInSlice(seg, relX, lastFontSize, lastBold, lastFontFamily);
                }
                lineIdx++;
                start = i + 1;
            }
        }
        auto tailSeg = text[start .. $];
        if (tailSeg.length && tailSeg[$ - 1] == '\r')
            tailSeg = tailSeg[0 .. $ - 1];
        return start + closestByteInSlice(tailSeg, relX, lastFontSize, lastBold, lastFontFamily);
    }

    /// Ensure the caret stays visible inside `(boxW, boxH)` by adjusting `scrollX` / `scrollY`.
    void ensureCaretVisible(const(char)[] text, float boxW, float boxH, float padX, float padY,
        float fontSize, bool bold, const(char)[] fontFamily, bool multiline, float leadingInset = 0) @safe nothrow
    {
        clampTo(text);
        const availW = max(16.0f, boxW - padX * 2 - 12 - leadingInset);
        if (!multiline)
        {
            const cx = measureText(text[0 .. caret], fontSize, bold, fontFamily);
            if (cx - scrollX > availW)
                scrollX = cx - availW + 8;
            if (cx - scrollX < 0)
                scrollX = max(0.0f, cx - 8);
            if (measureText(text, fontSize, bold, fontFamily) <= availW)
                scrollX = 0;
            scrollY = 0;
        }
        else
        {
            const lineH = fontSize * 1.35f;
            size_t lineIdx = 0;
            size_t lineStart = 0;
            foreach (i; 0 .. caret)
                if (text[i] == '\n')
                {
                    lineIdx++;
                    lineStart = i + 1;
                }
            const cy = lineIdx * lineH;
            const availH = max(lineH, boxH - padY * 2);
            if (cy + lineH - scrollY > availH)
                scrollY = cy + lineH - availH;
            if (cy - scrollY < 0)
                scrollY = cy;
            const cx = measureText(text[lineStart .. caret], fontSize, bold, fontFamily);
            if (cx - scrollX > availW)
                scrollX = cx - availW + 8;
            if (cx - scrollX < 0)
                scrollX = max(0.0f, cx - 8);
        }
    }
}

/// Global auto-registry keyed by stable field ID so callers using `boundTextField(State!string)`
/// automatically get persistent caret/selection state across rebuilds.
private __gshared TextEditState[string] gEditStates;

TextEditState textEditStateFor(string key, size_t initialCaret = 0) @trusted
{
    if (auto p = key in gEditStates)
        return *p;
    auto st = new TextEditState();
    st.caret = initialCaret;
    st.anchor = initialCaret;
    gEditStates[key] = st;
    return st;
}

size_t snapUtf8Boundary(const(char)[] s, size_t pos) @safe @nogc pure nothrow
{
    if (pos >= s.length)
        return s.length;
    while (pos > 0 && (cast(ubyte) s[pos] & 0xC0) == 0x80)
        pos--;
    return pos;
}

size_t prevCodepoint(const(char)[] s, size_t pos) @safe @nogc pure nothrow
{
    if (pos == 0)
        return 0;
    size_t p = pos - 1;
    while (p > 0 && (cast(ubyte) s[p] & 0xC0) == 0x80)
        p--;
    return p;
}

size_t nextCodepoint(const(char)[] s, size_t pos) @safe @nogc pure nothrow
{
    if (pos >= s.length)
        return s.length;
    size_t p = pos + 1;
    while (p < s.length && (cast(ubyte) s[p] & 0xC0) == 0x80)
        p++;
    return p;
}

private bool isWordChar(char c) @safe @nogc pure nothrow
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || (cast(ubyte) c >= 0x80);
}

size_t prevWordBoundary(const(char)[] s, size_t pos) @safe @nogc pure nothrow
{
    size_t p = pos;
    while (p > 0 && !isWordChar(s[p - 1]))
        p = prevCodepoint(s, p);
    while (p > 0 && isWordChar(s[p - 1]))
        p = prevCodepoint(s, p);
    return p;
}

size_t nextWordBoundary(const(char)[] s, size_t pos) @safe @nogc pure nothrow
{
    size_t p = pos;
    while (p < s.length && !isWordChar(s[p]))
        p = nextCodepoint(s, p);
    while (p < s.length && isWordChar(s[p]))
        p = nextCodepoint(s, p);
    return p;
}

size_t findLineStart(const(char)[] s, size_t pos) @safe @nogc pure nothrow
{
    size_t p = min(pos, s.length);
    while (p > 0 && s[p - 1] != '\n')
        p--;
    return p;
}

size_t findLineEnd(const(char)[] s, size_t pos) @safe @nogc pure nothrow
{
    size_t p = min(pos, s.length);
    while (p < s.length && s[p] != '\n')
        p++;
    return p;
}

size_t moveVertical(const(char)[] s, size_t pos, int deltaLines) @safe @nogc pure nothrow
{
    const curStart = findLineStart(s, pos);
    const col = pos - curStart;
    if (deltaLines < 0)
    {
        if (curStart == 0)
            return 0;
        const prevEnd = curStart - 1;
        const prevStart = findLineStart(s, prevEnd);
        return snapUtf8Boundary(s, min(prevStart + col, prevEnd));
    }
    const curEnd = findLineEnd(s, pos);
    if (curEnd >= s.length)
        return s.length;
    const nextStart = curEnd + 1;
    const nextEnd = findLineEnd(s, nextStart);
    return snapUtf8Boundary(s, min(nextStart + col, nextEnd));
}

size_t moveVerticalVisual(const(char)[] s, size_t pos, int deltaLines, float fontSize,
    bool bold, const(char)[] fontFamily, ref float preferredX) @safe nothrow
{
    const curStart = findLineStart(s, pos);
    const curLineSliceEnd = (pos > curStart && s[pos - 1] == '\r') ? pos - 1 : pos;
    if (isNaN(preferredX))
        preferredX = measureText(s[curStart .. curLineSliceEnd], fontSize, bold, fontFamily);

    if (deltaLines < 0)
    {
        if (curStart == 0)
            return 0;
        const prevEnd = curStart - 1;
        const prevStart = findLineStart(s, prevEnd);
        const segEnd = (prevEnd > prevStart && s[prevEnd - 1] == '\r') ? prevEnd - 1 : prevEnd;
        return prevStart + closestByteInSlice(s[prevStart .. segEnd], preferredX, fontSize, bold, fontFamily);
    }
    const curEnd = findLineEnd(s, pos);
    if (curEnd >= s.length)
        return s.length;
    const nextStart = curEnd + 1;
    const nextEnd = findLineEnd(s, nextStart);
    const segEnd = (nextEnd > nextStart && s[nextEnd - 1] == '\r') ? nextEnd - 1 : nextEnd;
    return nextStart + closestByteInSlice(s[nextStart .. segEnd], preferredX, fontSize, bold, fontFamily);
}

size_t closestByteInSlice(const(char)[] seg, float targetX, float fontSize, bool bold,
    const(char)[] fontFamily) @safe nothrow
{
    if (targetX <= 0 || !seg.length)
        return 0;
    size_t[512] stackOffs;
    size_t[] heapOffs;
    size_t count = 0;
    void pushOff(size_t off) @safe nothrow
    {
        if (heapOffs.length)
            heapOffs ~= off;
        else if (count < stackOffs.length)
            stackOffs[count++] = off;
        else
        {
            heapOffs = stackOffs[].dup ~ off;
        }
    }
    pushOff(0);
    size_t pos = 0;
    while (pos < seg.length)
    {
        pos = nextCodepoint(seg, pos);
        pushOff(pos);
    }
    const(size_t)[] offs = heapOffs.length ? heapOffs : stackOffs[0 .. count];
    if (offs.length <= 1)
        return 0;
    const fullW = measureText(seg[0 .. offs[$ - 1]], fontSize, bold, fontFamily);
    if (targetX >= fullW)
        return offs[$ - 1];

    size_t lo = 0;
    size_t hi = offs.length - 1;
    while (lo + 1 < hi)
    {
        const mid = (lo + hi) / 2;
        const mw = measureText(seg[0 .. offs[mid]], fontSize, bold, fontFamily);
        if (mw < targetX)
            lo = mid;
        else
            hi = mid;
    }
    const loW = measureText(seg[0 .. offs[lo]], fontSize, bold, fontFamily);
    const hiW = measureText(seg[0 .. offs[hi]], fontSize, bold, fontFamily);
    return (targetX - loW) <= (hiW - targetX) ? offs[lo] : offs[hi];
}

private string stripNewlines(string s) @safe pure nothrow
{
    char[] outBuf;
    foreach (c; s)
    {
        if (c == '\r') continue;
        outBuf ~= (c == '\n') ? ' ' : c;
    }
    return outBuf.idup;
}

unittest
{
    auto st = new TextEditState();
    string txt = "Hello";
    st.setCaret(2, false, txt);
    txt = st.insertText(txt, "XYZ");
    assert(txt == "HeXYZllo");
    assert(st.caret == 5);
    bool changed;
    st.handleKey(keyDown("ArrowLeft"), txt, false, changed);
    assert(st.caret == 4);
    auto kd = keyDown("ArrowLeft", true);
    st.handleKey(kd, txt, false, changed);
    assert(st.hasSelection());
    txt = st.backspace(txt);
    assert(txt == "HeXZllo");

    // Coalescing undo segmentation: typing multiple lines/issues and pressing Ctrl+Z undoes ONLY the last change
    auto u = new TextEditState();
    string doc = "";
    void typeWord(string w, bool spaceAfter = false)
    {
        foreach (i; 0 .. w.length)
        {
            auto ch = w[i .. i + 1];
            u.notifyBeforeEdit(doc, u.caret, u.anchor, TextEditKind.insert, ch);
            doc = u.insertText(doc, ch);
            u.commitAfterEdit(u.caret, TextEditKind.insert, 1, false);
        }
        if (spaceAfter)
        {
            u.notifyBeforeEdit(doc, u.caret, u.anchor, TextEditKind.insert, " ");
            doc = u.insertText(doc, " ");
            u.commitAfterEdit(u.caret, TextEditKind.insert, 1, true);
        }
    }
    typeWord("Issue", true);
    typeWord("1");
    bool c2;
    u.handleKey(keyDown("Enter"), doc, true, c2);
    typeWord("Issue", true);
    typeWord("2");
    u.handleKey(keyDown("Enter"), doc, true, c2);
    typeWord("Issue", true);
    typeWord("3");
    assert(doc == "Issue 1\nIssue 2\nIssue 3");

    KeyEvent ctrlZ; ctrlZ.key = "z"; ctrlZ.ctrl = true; ctrlZ.phase = KeyPhase.Down;
    assert(u.handleKey(ctrlZ, doc, true, c2) && c2);
    assert(doc == "Issue 1\nIssue 2\nIssue ");
    KeyEvent ctrlShiftZ; ctrlShiftZ.key = "z"; ctrlShiftZ.ctrl = true; ctrlShiftZ.shift = true; ctrlShiftZ.phase = KeyPhase.Down;
    assert(u.handleKey(ctrlShiftZ, doc, true, c2) && c2);
    assert(doc == "Issue 1\nIssue 2\nIssue 3");

    // Binary search closestByteInSlice & CRLF handling
    u.lastMultiline = true;
    u.lastFontSize = 14;
    const hit = u.byteOffsetAtPoint("abc\r\ndef", 0, 1);
    assert(hit == 0);
    const midHit = closestByteInSlice("abcdef", measureText("abc", 14, false), 14, false, null);
    assert(midHit == 3);
}
