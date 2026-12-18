/// Reusable popup/context menu, dropdown trigger button, and standard text-edit context menu.
module dui.context_menu;

import dew;
import dew.layout : measureText;
import dui.clipboard : copyText, pasteText;
import dui.components : Label, Separator, StyledButton;
import dui.icons_lucide : lucideCheck, lucideChevronDown;
import dui.state : State;
import dui.text_edit : TextEditKind, TextEditState;
import dui.theme : ButtonVariant, LabelStyle, ThemeTokens;
import dui.theme_paint : hintPostPaint, hintSurface, SurfaceRole;
import std.algorithm : max, min;
import std.math : ceil;

/// One row (or divider) inside a context menu or dropdown menu.
struct ContextMenuItem
{
    string label;
    const(IconGlyph)* icon;
    string shortcut;
    ClickHandler onClick;
    bool disabled;
    bool destructive;
    bool checked_;
    bool separator;

    static ContextMenuItem divider() @safe @nogc pure nothrow
    {
        ContextMenuItem item;
        item.separator = true;
        return item;
    }
}

alias ContextMenuPresenter = void delegate(float x, float y, ContextMenuItem[] items) @safe;

private __gshared ContextMenuPresenter gContextMenuPresenter;

/// Register a host-provided presenter (e.g. backed by `OverlayManager.openAtPoint`).
void setContextMenuPresenter(ContextMenuPresenter presenter) @trusted nothrow
{
    gContextMenuPresenter = presenter;
}

/// Show a context menu at `(x, y)` via the registered host presenter. Returns true if presented.
bool showContextMenu(float x, float y, ContextMenuItem[] items) @trusted
{
    if (gContextMenuPresenter is null || !items.length)
        return false;
    gContextMenuPresenter(x, y, items);
    return true;
}

/// Compute tight, zero-dead-space dimensions for `items` inside an `OverlayManager` shell (6px padding each side).
void measureContextMenuSize(const ContextMenuItem[] items, out float w, out float h) @safe nothrow
{
    float maxRowW = 148f;
    float totalH = 16f; // 6px OverlayManager shell pad * 2 + 2px inner VStack pad * 2
    size_t visibleCount;
    foreach (item; items)
    {
        if (item.separator)
        {
            totalH += 9f;
            visibleCount++;
            continue;
        }
        float rowW = 16f; // horizontal row padding (8 * 2)
        rowW += 18f;      // leading icon / checkmark slot
        rowW += measureText(item.label, 12f, false) + 6f;
        if (item.shortcut.length)
            rowW += 16f + measureText(item.shortcut, 11f, false);
        maxRowW = max(maxRowW, ceil(rowW));
        totalH += 28f;
        visibleCount++;
    }
    if (visibleCount > 1)
        totalH += (visibleCount - 1) * 2f;
    w = min(320f, max(168f, maxRowW + 16f));
    h = min(480f, max(44f, ceil(totalH)));
}

/// Build a themed popup menu body from `ContextMenuItem[]`.
Widget buildContextMenu(ContextMenuItem[] items, void delegate() @safe onClose = null) @safe
{
    Widget[] rows;
    rows.reserve(items.length);
    foreach (item; items)
    {
        if (item.separator)
        {
            rows ~= Separator(false);
            continue;
        }
        rows ~= contextMenuRow(item, onClose);
    }
    return ScrollView(rows)
        .spacing(2)
        .padding(2)
        .width(Length.percent(100))
        .height(Length.percent(100))
        .alignItems(AlignItems.Stretch);
}

private Widget contextMenuRow(ContextMenuItem item, void delegate() @safe onClose) @safe
{
    const(IconGlyph)* leadIcon = item.checked_ ? lucideCheck() : item.icon;
    Widget lead = leadIcon !is null
        ? Icon(leadIcon, 14).width(14).height(14)
        : Spacer().width(14).height(14);
    if (item.destructive && !item.disabled)
        lead = hintSurface(lead, SurfaceRole.badgeDestructive);

    auto lbl = Label(item.label, item.disabled ? LabelStyle.tertiary : LabelStyle.secondary);
    if (item.destructive && !item.disabled)
        lbl = hintSurface(lbl, SurfaceRole.badgeDestructive);

    Widget[] kids = [lead, lbl, Spacer().flexGrow(1)];
    if (item.shortcut.length)
        kids ~= Label(item.shortcut, LabelStyle.tertiary);

    auto row = HStack(kids)
        .spacing(8)
        .paddingXY(8, 5)
        .width(Length.percent(100))
        .height(28)
        .alignItems(AlignItems.Center);

    if (!item.disabled)
    {
        auto act = item.onClick;
        row = row
            .focusable(true)
            .touchFriendly(true)
            .cursor(CursorShape.Pointer)
            .onClick(() @safe {
                if (onClose !is null)
                    onClose();
                if (act !is null)
                    act();
            });
        return hintSurface(row, SurfaceRole.listRow, false, 4f);
    }
    return row;
}

/// Compact dropdown trigger button with icon, label, chevron-down, guaranteed `minWidth`, and rect tracking.
Widget DropdownButton(const(IconGlyph)* icon, const(char)[] label, ClickHandler onOpen,
    ButtonVariant variant = ButtonVariant.accent,
    void delegate(float x, float y, float w, float h) @safe onRect = null,
    float iconSz = 13f) @safe
{
    const isAccent = variant == ButtonVariant.accent;
    auto lbl = Label(label, LabelStyle.secondary);
    auto chev = Icon(lucideChevronDown(), 12).width(12).height(12);
    if (isAccent)
    {
        lbl = hintSurface(lbl, SurfaceRole.badgeAccent);
        chev = hintSurface(chev, SurfaceRole.badgeAccent);
    }

    Widget[] kids;
    float minW = ceil(measureText(label, 12f, false)) + 12f + 5f + 20f + 8f;
    if (icon !is null)
    {
        auto ic = Icon(icon, iconSz).width(iconSz).height(iconSz);
        if (isAccent)
            ic = hintSurface(ic, SurfaceRole.badgeAccent);
        kids = [ic, lbl, chev];
        minW += iconSz + 5f;
    }
    else
    {
        kids = [lbl, chev];
    }

    auto row = HStack(kids)
        .spacing(5)
        .paddingXY(10, 5)
        .height(28)
        .minWidth(minW)
        .alignItems(AlignItems.Center)
        .justifyContent(JustifyContent.Center)
        .focusable(true)
        .touchFriendly(true)
        .cursor(CursorShape.Pointer);
    if (onOpen !is null)
        row = row.onClick(onOpen);

    SurfaceRole role = SurfaceRole.tabActive;
    bool border = true;
    if (isAccent)
    {
        role = SurfaceRole.badgeAccent;
        border = false;
    }
    else if (variant == ButtonVariant.plain)
    {
        role = SurfaceRole.listRow;
        border = false;
    }
    auto surfaced = hintSurface(row, role, border, 6f);
    if (onRect !is null)
    {
        return hintPostPaint(surfaced, (ref DisplayList, const ref ThemeTokens, float x, float y, float w, float h) @safe {
            onRect(x, y, w, h);
        });
    }
    return surfaced;
}

/// Standard Undo / Redo / Cut / Copy / Paste / Delete / Select All menu items for any bound text input.
ContextMenuItem[] standardTextContextMenuItems(TextEditState es, State!string* textState,
    bool multiline, void delegate() @safe onChanged = null,
    ContextMenuItem[] extraItems = null) @trusted
{
    const hasSel = es !is null && es.hasSelection();
    const canUndoNow = es !is null && (es.onExternalUndoRedo !is null || es.canUndo());
    const canRedoNow = es !is null && (es.onExternalUndoRedo !is null || es.canRedo());
    const hasText = textState !is null && textState.value.length > 0;
    const clipNow = pasteText();

    ContextMenuItem[] items;
    items ~= ContextMenuItem("Undo", null, "Ctrl+Z", () @trusted {
        if (es is null || textState is null)
            return;
        if (es.onExternalUndoRedo !is null)
        {
            es.onExternalUndoRedo(false);
            return;
        }
        auto cur = textState.value;
        if (es.undo(cur))
        {
            *textState = cur;
            if (onChanged !is null)
                onChanged();
        }
    }, !canUndoNow);

    items ~= ContextMenuItem("Redo", null, "Ctrl+Y", () @trusted {
        if (es is null || textState is null)
            return;
        if (es.onExternalUndoRedo !is null)
        {
            es.onExternalUndoRedo(true);
            return;
        }
        auto cur = textState.value;
        if (es.redo(cur))
        {
            *textState = cur;
            if (onChanged !is null)
                onChanged();
        }
    }, !canRedoNow);

    items ~= ContextMenuItem.divider();

    items ~= ContextMenuItem("Cut", null, "Ctrl+X", () @trusted {
        if (es is null || textState is null || !es.hasSelection())
            return;
        size_t lo, hi;
        es.selectionRange(lo, hi);
        auto cur = textState.value;
        if (hi <= cur.length && lo < hi)
        {
            copyText(cur[lo .. hi]);
            es.notifyBeforeEdit(cur, es.caret, es.anchor, TextEditKind.atomic);
            auto next = es.insertText(cur, "");
            es.commitAfterEdit(es.caret, TextEditKind.atomic, 0);
            *textState = next;
            if (onChanged !is null)
                onChanged();
        }
    }, !hasSel);

    items ~= ContextMenuItem("Copy", null, "Ctrl+C", () @trusted {
        if (es is null || textState is null || !es.hasSelection())
            return;
        size_t lo, hi;
        es.selectionRange(lo, hi);
        auto cur = textState.value;
        if (hi <= cur.length && lo < hi)
            copyText(cur[lo .. hi]);
    }, !hasSel);

    items ~= ContextMenuItem("Paste", null, "Ctrl+V", () @trusted {
        if (es is null || textState is null)
            return;
        auto clip = pasteText();
        if (!clip.length)
            return;
        if (!multiline)
        {
            char[] stripped;
            foreach (c; clip)
            {
                if (c == '\r') continue;
                stripped ~= (c == '\n') ? ' ' : c;
            }
            clip = stripped.idup;
        }
        auto cur = textState.value;
        es.notifyBeforeEdit(cur, es.caret, es.anchor, TextEditKind.atomic, clip);
        auto next = es.insertText(cur, clip);
        es.commitAfterEdit(es.caret, TextEditKind.atomic, clip.length);
        *textState = next;
        if (onChanged !is null)
            onChanged();
    }, clipNow.length == 0);

    items ~= ContextMenuItem("Delete", null, "Del", () @trusted {
        if (es is null || textState is null)
            return;
        auto cur = textState.value;
        if (!es.hasSelection() && es.caret >= cur.length)
            return;
        const kind = es.hasSelection() ? TextEditKind.atomic : TextEditKind.deleteForward;
        es.notifyBeforeEdit(cur, es.caret, es.anchor, kind);
        auto next = es.deleteForward(cur, false);
        if (next != cur)
        {
            es.commitAfterEdit(es.caret, kind, 1);
            *textState = next;
            if (onChanged !is null)
                onChanged();
        }
    }, !hasSel && (es is null || textState is null || es.caret >= textState.value.length));

    items ~= ContextMenuItem.divider();

    items ~= ContextMenuItem("Select All", null, "Ctrl+A", () @trusted {
        if (es is null || textState is null)
            return;
        es.anchor = 0;
        es.caret = textState.value.length;
        es.touchBlink();
    }, !hasText);

    if (extraItems.length)
    {
        items ~= ContextMenuItem.divider();
        items ~= extraItems;
    }
    return items;
}

unittest
{
    import dew.layout : layoutTree;

    UiBuilder b;
    beginUi(b);
    scope (exit)
        endUi();

    ContextMenuItem[] items = [
        ContextMenuItem("Note", null, "", () {}),
        ContextMenuItem("Checklist", null, "", () {}),
        ContextMenuItem("Sticky Note", null, "", () {}),
    ];
    float mw, mh;
    measureContextMenuSize(items, mw, mh);
    assert(mw >= 168f && mh >= 90f && mh < 140f);

    bool closed;
    int picked;
    items[1].onClick = () { picked++; };
    auto menu = buildContextMenu(items, () { closed = true; }).width(mw).height(mh);
    layoutTree(b.store, menu.id, mw, mh);
    assert(b.store[menu.id].h == mh);

    auto db = DropdownButton(null, "New", () {}).width(60);
    auto row = HStack(db).width(60).height(36);
    layoutTree(b.store, row.id, 60, 36);
    assert(b.store[db.id].minWidth.resolve(60) > 40f);
}
