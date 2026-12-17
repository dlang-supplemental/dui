/// Full-featured text editing state: UTF-8 caret, selection, click-to-position, drag, clipboard.
module dui.text_edit;

import core.time : MonoTime;
import dew;
import dui.clipboard : copyText, pasteText;
import std.algorithm : max, min;

/// Persistent editing state for a single-line or multiline `TextField`.
final class TextEditState
{
    size_t caret;
    size_t anchor;
    float scrollX = 0;
    float scrollY = 0;
    bool dragging;
    MonoTime lastInteraction;
    // Cached node layout for pointer hit-testing
    float lastX = 0, lastY = 0, lastW = 0, lastH = 0, lastPadX = 0, lastPadY = 0;
    float lastFontSize = 14;
    bool lastBold;
    const(char)[] lastFontFamily;
    bool lastMultiline;

    this() @safe nothrow
    {
        lastInteraction = MonoTime.currTime;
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

    bool caretVisible() const @safe nothrow
    {
        const ms = (MonoTime.currTime - lastInteraction).total!"msecs";
        if (ms < 500)
            return true;
        return ((ms / 530) % 2) == 0;
    }

    void setCaret(size_t pos, bool keepAnchor, string text) @safe nothrow
    {
        caret = snapUtf8Boundary(text, min(pos, text.length));
        if (!keepAnchor)
            anchor = caret;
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
        touchBlink();
        return next;
    }

    /// Handle structural keys (`KeyEvent`); returns true if text was modified, and sets `handled`.
    bool handleKey(KeyEvent ev, ref string text, bool multiline, out bool textChanged,
        void delegate() @safe onEnter = null) @safe
    {
        textChanged = false;
        if (ev.phase != KeyPhase.Down && ev.phase != KeyPhase.Repeat)
            return false;
        clampTo(text);

        if (ev.ctrl && !ev.alt)
        {
            if (ev.key == "A" || ev.key == "a")
            {
                anchor = 0;
                caret = text.length;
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
                    text = insertText(text, "");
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
                    text = insertText(text, clip);
                    textChanged = true;
                    return true;
                }
                return false;
            }
        }

        if (ev.key == "Backspace")
        {
            auto next = backspace(text, ev.ctrl);
            if (next != text)
            {
                text = next;
                textChanged = true;
            }
            return true;
        }
        if (ev.key == "Delete")
        {
            auto next = deleteForward(text, ev.ctrl);
            if (next != text)
            {
                text = next;
                textChanged = true;
            }
            return true;
        }
        if (ev.key == "Enter")
        {
            if (multiline)
            {
                text = insertText(text, "\n");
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
            setCaret(moveVertical(text, caret, -1), ev.shift, text);
            return true;
        }
        if (ev.key == "ArrowDown" && multiline)
        {
            setCaret(moveVertical(text, caret, +1), ev.shift, text);
            return true;
        }
        return false;
    }

    /// Map a pointer coordinate `(px, py)` inside the field into a UTF-8 byte offset.
    size_t byteOffsetAtPoint(string text, float px, float py) const @safe nothrow
    {
        if (!text.length)
            return 0;
        const innerX = lastX + lastPadX + 6;
        const relX = (px - innerX) + scrollX;
        if (!lastMultiline)
            return closestByteInSlice(text, relX, lastFontSize, lastBold, lastFontFamily);

        const lineH = lastFontSize * 1.35f;
        const relY = (py - (lastY + lastPadY)) + scrollY;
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
                    return start + closestByteInSlice(seg, relX, lastFontSize, lastBold, lastFontFamily);
                }
                lineIdx++;
                start = i + 1;
            }
        }
        return start + closestByteInSlice(text[start .. $], relX, lastFontSize, lastBold, lastFontFamily);
    }

    /// Ensure the caret stays visible inside `(boxW, boxH)` by adjusting `scrollX` / `scrollY`.
    void ensureCaretVisible(const(char)[] text, float boxW, float boxH, float padX, float padY,
        float fontSize, bool bold, const(char)[] fontFamily, bool multiline) @safe nothrow
    {
        clampTo(text);
        const availW = max(16.0f, boxW - padX * 2 - 12);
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

size_t closestByteInSlice(const(char)[] seg, float targetX, float fontSize, bool bold,
    const(char)[] fontFamily) @safe @nogc nothrow
{
    if (targetX <= 0 || !seg.length)
        return 0;
    size_t prevPos = 0;
    float prevW = 0;
    size_t pos = 0;
    while (pos < seg.length)
    {
        const next = nextCodepoint(seg, pos);
        const w = measureText(seg[0 .. next], fontSize, bold, fontFamily);
        if (w >= targetX)
        {
            return (targetX - prevW) <= (w - targetX) ? prevPos : next;
        }
        prevPos = next;
        prevW = w;
        pos = next;
    }
    return seg.length;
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
}
