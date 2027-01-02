/// Attention-focusing spotlight tour: dim the window, outline a control,
/// and show a pointing callout with Prev and Next.
module dui.overlays.spotlight;

import dew;
import dew.layout : measureText;
import dew.probe : findNodeByAnchor;
import dui.theme;
import std.algorithm : max, min;
import std.math : sqrt;

/// Where the dimming layer is painted.
enum SpotlightScope : ubyte
{
    /// Dim only the app window.
    inWindow,
    /// Dim the desktop around the app as well. The host paints that layer.
    desktop,
}

/// One tour or Help highlight step. `anchorId` matches a widget `anchorId` or `focusKey`.
struct SpotlightStep
{
    string anchorId;
    string title;
    string message;
}

/// Owns the active tour, target rectangle, and callout hit boxes.
struct SpotlightTourController
{
    bool active;
    SpotlightScope scope_ = SpotlightScope.inWindow;
    SpotlightStep[] steps;
    size_t index;
    bool targetValid;
    float targetX, targetY, targetW, targetH;
    float cardX, cardY, cardW, cardH;
    float prevX, prevY, prevW, prevH;
    float nextX, nextY, nextW, nextH;
    float closeX, closeY, closeW, closeH;
    bool prevEnabled;
    bool nextIsDone;
    void delegate() @safe onDismiss;
    void delegate(size_t stepIndex) @safe onStepChanged;
    void delegate(string anchorId) @safe onRevealAnchor;
    string revealedAnchor;

    bool isActive() const @safe @nogc pure nothrow
    {
        return active && steps.length > 0;
    }

    SpotlightStep current() const @safe
    {
        if (!isActive() || index >= steps.length)
            return SpotlightStep.init;
        return steps[index];
    }

    void start(const(SpotlightStep)[] nextSteps, SpotlightScope tourScope = SpotlightScope.inWindow) @safe
    {
        if (!nextSteps.length)
            return;
        steps = nextSteps.dup;
        index = 0;
        scope_ = tourScope;
        active = true;
        targetValid = false;
        notifyStep();
    }

    void startOne(string anchorId, string title, string message,
        SpotlightScope tourScope = SpotlightScope.inWindow) @safe
    {
        SpotlightStep step;
        step.anchorId = anchorId;
        step.title = title;
        step.message = message;
        SpotlightStep[] one = [step];
        start(one, tourScope);
    }

    void dismiss() @safe
    {
        if (!active)
            return;
        active = false;
        steps = null;
        index = 0;
        targetValid = false;
        revealedAnchor = null;
        if (onDismiss !is null)
            onDismiss();
    }

    void goNext() @safe
    {
        if (!isActive())
            return;
        if (index + 1 >= steps.length)
        {
            dismiss();
            return;
        }
        index++;
        notifyStep();
    }

    void goPrev() @safe
    {
        if (!isActive() || index == 0)
            return;
        index--;
        notifyStep();
    }

    /// Resolve the current anchor after layout. Call `scrollToAnchor` before this
    /// when the host can bring the target into view.
    void syncAfterLayout(ref NodeStore store, NodeId root) @safe
    {
        targetValid = false;
        if (!isActive())
            return;
        const step = current();
        if (!step.anchorId.length)
            return;
        auto id = findNodeByAnchor(store, root, step.anchorId);
        if (!id.valid || id.index >= store.length)
            return;
        const ref n = store[id];
        if (n.w < 1f || n.h < 1f)
            return;
        targetX = n.x;
        targetY = n.y;
        targetW = n.w;
        targetH = n.h;
        targetValid = true;
    }

    void layoutCallout(float viewportW, float viewportH) @safe
    {
        enum float pad = 14f;
        enum float btnH = 28f;
        enum float btnW = 72f;
        enum float gap = 8f;
        enum float margin = 10f;
        cardW = min(320f, max(220f, viewportW - margin * 2f));
        cardH = 132f;
        prevW = btnW;
        prevH = btnH;
        nextW = btnW;
        nextH = btnH;
        closeW = 22f;
        closeH = 22f;
        prevEnabled = index > 0;
        nextIsDone = index + 1 >= steps.length;

        float preferX = margin;
        float preferY = margin;
        if (targetValid)
        {
            preferX = targetX + targetW * 0.5f - cardW * 0.5f;
            const below = targetY + targetH + 12f;
            const above = targetY - cardH - 12f;
            const right = targetX + targetW + 16f;
            const left = targetX - cardW - 16f;
            if (targetY < 88f && right + cardW <= viewportW - margin)
            {
                preferX = right;
                preferY = min(max(margin, targetY), max(margin, viewportH - cardH - margin));
            }
            else if (below + cardH <= viewportH - margin)
                preferY = below;
            else if (above >= margin)
                preferY = above;
            else if (right + cardW <= viewportW - margin)
            {
                preferX = right;
                preferY = min(max(margin, targetY), max(margin, viewportH - cardH - margin));
            }
            else if (left >= margin)
            {
                preferX = left;
                preferY = min(max(margin, targetY), max(margin, viewportH - cardH - margin));
            }
            else
                preferY = min(max(margin, targetY), max(margin, viewportH - cardH - margin));
        }
        else
        {
            preferX = (viewportW - cardW) * 0.5f;
            preferY = (viewportH - cardH) * 0.5f;
        }
        cardX = min(max(margin, preferX), max(margin, viewportW - cardW - margin));
        cardY = min(max(margin, preferY), max(margin, viewportH - cardH - margin));
        closeX = cardX + cardW - closeW - 8f;
        closeY = cardY + 8f;
        prevX = cardX + pad;
        prevY = cardY + cardH - pad - btnH;
        nextX = cardX + cardW - pad - btnW;
        nextY = prevY;
        cast(void) gap;
    }

    /// Paint dim, oval highlight, outline, and callout into the app display list.
    /// Pass `paintDim = false` when a desktop overlay already dims the window.
    void paint(ref DisplayList list, const ref ThemeTokens tokens, float viewportW, float viewportH,
        bool paintDim = true) @safe
    {
        if (!isActive())
            return;
        const auto colors = tokens.colors;
        const float holePad = 18f;
        float cx = viewportW * 0.5f;
        float cy = viewportH * 0.5f;
        float rx = 48f;
        float ry = 36f;
        if (targetValid)
        {
            cx = targetX + targetW * 0.5f;
            cy = targetY + targetH * 0.5f;
            rx = max(28f, targetW * 0.5f + holePad);
            ry = max(22f, targetH * 0.5f + holePad);
        }
        if (paintDim)
        {
            ColorRgba hole = colors.backdrop;
            hole.a = 0;
            const float scaleY = rx > 1e-3f ? (ry / rx) : 1f;
            list.fillRadialRect(0f, 0f, viewportW, viewportH, cx, cy, rx, hole, colors.backdrop, scaleY);
        }
        if (targetValid)
        {
            const float ox = cx - rx;
            const float oy = cy - ry;
            list.strokeRect(ox, oy, rx * 2f, ry * 2f, colors.warning, 2.2f, min(rx, ry));
            list.strokeRect(ox - 3f, oy - 3f, rx * 2f + 6f, ry * 2f + 6f, colors.accent, 1.2f,
                min(rx, ry) + 3f);
        }
        paintCallout(list, tokens);
    }

    bool handlePointer(PointerEvent ev) @safe
    {
        if (!isActive())
            return false;
        if (ev.phase == PointerPhase.Up)
        {
            if (hit(ev.x, ev.y, closeX, closeY, closeW, closeH))
            {
                dismiss();
                return true;
            }
            if (prevEnabled && hit(ev.x, ev.y, prevX, prevY, prevW, prevH))
            {
                goPrev();
                return true;
            }
            if (hit(ev.x, ev.y, nextX, nextY, nextW, nextH))
            {
                goNext();
                return true;
            }
        }
        return true;
    }

    bool handleKey(KeyEvent ev) @safe
    {
        if (!isActive() || ev.phase != KeyPhase.Down)
            return isActive();
        if (ev.key == "Escape")
        {
            dismiss();
            return true;
        }
        if (ev.key == "ArrowRight" || ev.key == "Right" || ev.key == "Enter" || ev.key == "Return")
        {
            goNext();
            return true;
        }
        if (ev.key == "ArrowLeft" || ev.key == "Left")
        {
            goPrev();
            return true;
        }
        return true;
    }

    private void notifyStep() @safe
    {
        const step = current();
        if (onRevealAnchor !is null && step.anchorId.length)
            onRevealAnchor(step.anchorId);
        if (onStepChanged !is null)
            onStepChanged(index);
    }

    private static bool hit(float x, float y, float rx, float ry, float rw, float rh) @safe @nogc pure nothrow
    {
        return x >= rx && y >= ry && x <= rx + rw && y <= ry + rh;
    }

    private void paintCallout(ref DisplayList list, const ref ThemeTokens tokens) @safe
    {
        const auto colors = tokens.colors;
        const float r = tokens.metrics.radiusGroup;
        list.fillRoundedRect(cardX + 1f, cardY + 2f, cardW, cardH, r, ColorRgba(0, 0, 0, 70));
        list.fillRoundedRect(cardX, cardY, cardW, cardH, r, colors.popoverBackground);
        list.strokeRect(cardX, cardY, cardW, cardH, colors.cardBorder, 1f, r);

        if (targetValid)
        {
            const float tipX = targetX + targetW * 0.5f;
            const float tipY = cardY >= targetY + targetH ? cardY : cardY + cardH;
            const float fromY = cardY >= targetY + targetH ? targetY + targetH : targetY;
            list.fillRect(tipX - 1f, min(fromY, tipY), 2f, absf(tipY - fromY), colors.accent);
        }

        const step = current();
        const title = step.title.length ? step.title : "Look here";
        list.textRun(cardX + 14f, cardY + 26f, 14f, true, title, colors.label);
        const float closeCx = closeX + closeW * 0.5f;
        const float closeCy = closeY + closeH * 0.5f;
        const float closeR = (closeW < closeH ? closeW : closeH) * 0.5f;
        list.fillCircle(closeCx, closeCy, closeR, colors.mutedBackground);
        list.strokeCircle(closeCx, closeCy, closeR, 1f, colors.controlBorder);
        const float closeInset = 6.5f;
        list.line(closeX + closeInset, closeY + closeInset,
            closeX + closeW - closeInset, closeY + closeH - closeInset, 1.5f, colors.secondaryLabel);
        list.line(closeX + closeW - closeInset, closeY + closeInset,
            closeX + closeInset, closeY + closeH - closeInset, 1.5f, colors.secondaryLabel);

        const msg = step.message.length ? step.message : "This control is the one to use.";
        paintWrapped(list, msg, cardX + 14f, cardY + 46f, cardW - 28f, colors.secondaryLabel);

        import std.conv : to;
        const counter = to!string(index + 1) ~ " of " ~ to!string(steps.length);
        list.textRun(cardX + cardW * 0.5f - measureText(counter, 11f, false) * 0.5f,
            prevY + 18f, 11f, false, counter, colors.tertiaryLabel);

        paintButton(list, tokens, prevX, prevY, prevW, prevH, "Prev", prevEnabled, false);
        paintButton(list, tokens, nextX, nextY, nextW, nextH, nextIsDone ? "Done" : "Next", true, true);
    }

    private static void paintButton(ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float w, float h, string label, bool enabled, bool accent) @safe
    {
        const auto colors = tokens.colors;
        ColorRgba fill = accent ? colors.accent : colors.secondaryControlBackground;
        ColorRgba fg = accent ? colors.onAccent : colors.label;
        if (!enabled)
        {
            fill = colors.disabledBackground;
            fg = colors.disabledLabel;
        }
        const float r = tokens.metrics.radiusControl;
        list.fillRoundedRect(x, y, w, h, r, fill);
        if (!accent)
            list.strokeRect(x, y, w, h, colors.controlBorder, 1f, r);
        const tw = measureText(label, 12f, accent);
        list.textRun(x + (w - tw) * 0.5f, y + h * 0.5f + 4f, 12f, accent, label, fg);
    }

    private static void paintWrapped(ref DisplayList list, string text, float x, float y,
        float maxW, ColorRgba color) @safe
    {
        if (!text.length)
            return;
        string line;
        float ly = y;
        foreach (word; splitWords(text))
        {
            const candidate = line.length ? line ~ " " ~ word : word;
            if (measureText(candidate, 12f, false) > maxW && line.length)
            {
                list.textRun(x, ly, 12f, false, line, color);
                ly += 16f;
                line = word;
            }
            else
                line = candidate;
        }
        if (line.length)
            list.textRun(x, ly, 12f, false, line, color);
    }

    private static string[] splitWords(string text) @safe
    {
        string[] words;
        string cur;
        foreach (c; text)
        {
            if (c == ' ' || c == '\n')
            {
                if (cur.length)
                {
                    words ~= cur;
                    cur = null;
                }
            }
            else
                cur ~= c;
        }
        if (cur.length)
            words ~= cur;
        return words;
    }

    private static float absf(float v) @safe @nogc pure nothrow
    {
        return v < 0f ? -v : v;
    }
}

/// Pixel coverage for a desktop dim layer. `inner` is the hole, `outer` is the dim.
ubyte spotlightDimAlpha(float px, float py, float cx, float cy, float rx, float ry,
    ubyte outerAlpha) @safe @nogc pure nothrow
{
    if (rx < 1f || ry < 1f)
        return outerAlpha;
    const float dx = (px - cx) / rx;
    const float dy = (py - cy) / ry;
    const float d = sqrt(dx * dx + dy * dy);
    if (d <= 0.72f)
        return 0;
    if (d >= 1.15f)
        return outerAlpha;
    const float t = (d - 0.72f) / (1.15f - 0.72f);
    return cast(ubyte)(outerAlpha * t + 0.5f);
}

unittest
{
    import dui.app : DuiApp;
    import dui.controls.button : StyledButton;
    import dui.theme : ThemeMode;
    import dew.backend.software : SoftwareBackend;

    DuiApp app;
    app.theme.reset(ThemeMode.dark);
    app.init((ref UiBuilder ui) {
        return StyledButton("Target", ButtonVariant.accent, null).anchorId("spot.target");
    }, new SoftwareBackend(320, 200));
    app.dew.resize(320, 200);
    app.spotlight.startOne("spot.target", "Target", "This is the button.");
    app.frame();
    assert(app.spotlight.isActive());
    assert(app.spotlight.targetValid);
    bool sawDim = false;
    bool sawOutline = false;
    foreach (ref cmd; app.dew.list.cmds)
    {
        if (cmd.isRadial)
            sawDim = true;
        if (cmd.op == DrawOp.StrokeRect && cmd.color == app.theme.current.colors.warning)
            sawOutline = true;
    }
    assert(sawDim);
    assert(sawOutline);

    const nx = app.spotlight.nextX + app.spotlight.nextW * 0.5f;
    const ny = app.spotlight.nextY + app.spotlight.nextH * 0.5f;
    app.pointer(mouseDown(nx, ny));
    app.pointer(mouseUp(nx, ny));
    assert(!app.spotlight.isActive());
}
