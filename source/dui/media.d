/// Media & dashboard components: `RecordButton`, `CapacityBar`, `MetricStatCard`, `InlineRenameTitle`.
module dui.media;

import dew;
import dui.components : Label, StyledButton;
import dui.forms : boundTextField;
import dui.state : State;
import dui.theme;
import dui.theme_paint : SurfaceRole, hintCustomPaint, hintSurface;
import std.algorithm : clamp, max;

/**
 * Circular crimson studio record button modeled on modern voice recorders:
 * outer subtle halo + filled red circle when idle; ring + rounded stop square when recording.
 */
Widget RecordButton(bool recording, ClickHandler onClick, float size = 44f) @safe
{
    const sz = size >= 28f ? size : 44f;
    const isRec = recording;

    auto w = Container()
        .width(sz)
        .height(sz)
        .focusable(true)
        .touchFriendly(true)
        .cursor(CursorShape.Pointer);
    if (onClick !is null)
        w = w.onClick(onClick);

    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        const c = tokens.colors;
        const float cx = x + bw * 0.5f;
        const float cy = y + bh * 0.5f;
        const float r = max(8f, (bw < bh ? bw : bh) * 0.5f - 1f);

        // Outer tactile ring
        list.fillRoundedRect(cx - r, cy - r, r * 2f, r * 2f, r, c.controlBackground);
        list.strokeRect(cx - r, cy - r, r * 2f, r * 2f, isRec ? c.recordAccent : c.controlBorder, isRec ? 2f : 1.5f, r);

        if (isRec)
        {
            // Rounded stop square
            const float sq = r * 0.72f;
            list.fillRoundedRect(cx - sq * 0.5f, cy - sq * 0.5f, sq, sq, 4f, c.recordAccent);
        }
        else
        {
            // Filled crimson record circle
            const float ir = r * 0.62f;
            list.fillRoundedRect(cx - ir, cy - ir, ir * 2f, ir * 2f, ir, c.recordAccent);
        }
    });
}

/// One proportional segment inside a `CapacityBar`.
struct CapacitySegment
{
    string label;
    double fraction = 0.0;
    ColorRgba color;
}

/**
 * Stacked multi-segment horizontal bar for drive usage and migration projections.
 */
Widget CapacityBar(const(CapacitySegment)[] segments, float height = 12f) @safe
{
    auto segCopy = segments.length ? segments.dup : null;
    const h = height >= 6f ? height : 12f;

    auto w = Container()
        .width(Length.percent(100))
        .height(h);

    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        const c = tokens.colors;
        const float rad = bh * 0.5f;
        list.fillRoundedRect(x, y, bw, bh, rad, c.meterTrackBackground);
        list.strokeRect(x, y, bw, bh, c.meterTrackBorder, 1f, rad);

        if (segCopy.length && bw > 4f)
        {
            list.clipPush(x + 1f, y + 1f, max(0f, bw - 2f), max(0f, bh - 2f));
            scope (exit)
                list.clipPop();
            float cursor = x;
            foreach (ref s; segCopy)
            {
                const float frac = cast(float) clamp(s.fraction, 0.0, 1.0);
                const float sw = bw * frac;
                if (sw <= 0.5f)
                    continue;
                list.fillRect(cursor, y, sw, bh, s.color);
                cursor += sw;
                if (cursor >= x + bw)
                    break;
            }
        }
    });
}

/// Scannable KPI metric card with label, prominent value, and optional detail line.
Widget MetricStatCard(
    const(char)[] label,
    const(char)[] value,
    const(char)[] detail = null,
    SurfaceRole surfaceRole = SurfaceRole.card
) @safe
{
    Widget[] kids = [
        Label(label, LabelStyle.tertiary),
        Label(value, LabelStyle.title1),
    ];
    if (detail.length)
        kids ~= Label(detail, LabelStyle.caption);
    return hintSurface(
        VStack(kids).spacing(4).padding(12).alignItems(AlignItems.Stretch),
        // No width 100% here: a percent width resolves against the whole row, so in an HStack each
        // card became as wide as the row and later cards were pushed out of view. Without it, a card
        // in a stretched VStack still fills the width, and in an HStack callers add .flexGrow(1).
        surfaceRole,
        true,
        10f
    );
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

    State!string name = State!string("TN Political Survey");
    State!bool editing = State!bool(false);
    DuiApp app;
    app.bind(name);
    app.bind(editing);
    app.init((ref UiBuilder ui) {
        return VStack(
            InlineRenameTitle(name, editing, null),
            RecordButton(false, null),
            RecordButton(true, null),
            CapacityBar([
                CapacitySegment("Used", 0.55, ColorRgba.rgb(59, 130, 246)),
                CapacitySegment("Incoming", 0.22, ColorRgba.rgb(245, 158, 11)),
            ]),
            MetricStatCard("Free Space", "1.64 TB", "After migration")
        ).spacing(10).width(Length.percent(100));
    }, new SoftwareBackend(640, 480));

    app.dew.resize(640, 480);
    app.frame();
    assert(app.dew.list.cmds.length > 5);
}
