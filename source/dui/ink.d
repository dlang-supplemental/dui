/// Leaf-core interaction feedback engine: animated state layers, `InkRipple`, procedural `InkSparkle`,
/// and `dew 0.1.27` compatibility wrappers for rounded clips, radial gradients, and blurred shadows.
module dui.ink;

import core.time : MonoTime;
import dew;
import std.algorithm : clamp, max, min;
import std.math : cos, sin, sqrt, PI;

/// Visual ink feedback style emitted on pointer down / focus / hover.
enum InkEffectKind : ubyte
{
    none,
    ripple,
    sparkle,
}

/// Theme-configurable interaction mechanics (state layers, ripples/sparkles, shadows, pill shapes, springs).
struct InteractionStyle
{
    InkEffectKind inkEffect = InkEffectKind.none;
    float hoverLayerOpacity = 0.06f;
    float focusLayerOpacity = 0.08f;
    float pressedLayerOpacity = 0.08f;
    float hoverFadeMs = 100f;
    float pressFadeMs = 150f;
    float rippleExpandMs = 225f;
    float rippleFadeMs = 375f;
    float sparkleNoiseOpacity = 0.16f;
    bool enableElevationShadows = false;
    bool pillButtons = false;
    bool springControls = false;
    float elevationShadowScale = 1.0f;
    /// Optional state-layer tint override (`a == 0` derives from the control's foreground color).
    ColorRgba stateLayerColor;
}

/// Active expanding radial ink wave (or sparkle burst) attached to a node spatial key.
struct InkRippleInstance
{
    ulong key;
    float localX = 0f;
    float localY = 0f;
    float targetRadius = 0f;
    float expandProgress = 0f;
    float fadeProgress = 0f;
    float expandMs = 225f;
    float fadeMs = 375f;
    bool releasing = false;
    bool sparkle = false;
    uint seed = 1;
}

/// Per-node smoothed hover / press state-layer alphas.
struct NodeFadeEntry
{
    float hoverAlpha = 0f;
    float hoverTarget = 0f;
    float hoverMs = 100f;
    float pressAlpha = 0f;
    float pressTarget = 0f;
    float pressMs = 150f;

    bool active() const @safe @nogc pure nothrow
    {
        return hoverAlpha != hoverTarget || pressAlpha != pressTarget;
    }
}

/// Stable spatial key for persisting hover/press fades and ripples across tree rebuilds.
ulong inkKeyForNode(float x, float y, float w, float h) @safe @nogc pure nothrow
{
    const long qx = cast(long)(x * 2.0f + 0.5f);
    const long qy = cast(long)(y * 2.0f + 0.5f);
    const long qw = cast(long)(w * 2.0f + 0.5f);
    const long qh = cast(long)(h * 2.0f + 0.5f);
    ulong hash = 14695981039346656037UL;
    void mix(long v) @safe @nogc pure nothrow
    {
        hash ^= cast(ulong) v;
        hash *= 1099511628211UL;
    }
    mix(qx);
    mix(qy);
    mix(qw);
    mix(qh);
    return hash == 0 ? 1UL : hash;
}

// ---------------------------------------------------------------------------
// dew 0.1.27 compatibility wrappers (use native GPU/SDF ops on dew 0.1.28+)
// ---------------------------------------------------------------------------

void emitRoundedClipPush(ref DisplayList list, float x, float y, float w, float h, float radius) @safe nothrow
{
    static if (__traits(compiles, list.clipPushRounded(x, y, w, h, radius)))
        list.clipPushRounded(x, y, w, h, radius);
    else
        list.clipPush(x, y, w, h);
}

void emitRadialRect(ref DisplayList list, float x, float y, float w, float h,
    float cx, float cy, float gradRadius, ColorRgba inner, ColorRgba outer, float scaleY = 1.0f) @safe nothrow
{
    static if (__traits(compiles, list.fillRadialRect(x, y, w, h, cx, cy, gradRadius, inner, outer, scaleY)))
        list.fillRadialRect(x, y, w, h, cx, cy, gradRadius, inner, outer, scaleY);
    else
        list.fillRect(x, y, w, h, inner);
}

void emitRadialCircle(ref DisplayList list, float cx, float cy, float radius,
    ColorRgba inner, ColorRgba outer) @safe nothrow
{
    static if (__traits(compiles, list.fillRadialCircle(cx, cy, radius, inner, outer)))
        list.fillRadialCircle(cx, cy, radius, inner, outer);
    else
        list.fillCircle(cx, cy, radius, inner);
}

void emitBlurredRoundedRect(ref DisplayList list, float x, float y, float w, float h,
    float radius, float stdDev, ColorRgba c) @safe nothrow
{
    static if (__traits(compiles, list.fillBlurredRoundedRect(x, y, w, h, radius, stdDev, c)))
        list.fillBlurredRoundedRect(x, y, w, h, radius, stdDev, c);
    else
        list.fillRoundedRect(x, y, w, h, radius, c);
}

private float inkEaseOut(float t) @safe @nogc pure nothrow
{
    if (t <= 0f) return 0f;
    if (t >= 1f) return 1f;
    const float u = 1.0f - t;
    return 1.0f - u * u * u;
}

private float approachAlpha(float cur, float target, float dtMs, float durationMs) @safe @nogc pure nothrow
{
    if (cur == target)
        return cur;
    if (durationMs <= 1.0f)
        return target;
    const float step = dtMs / durationMs;
    if (cur < target)
        return min(target, cur + step);
    return max(target, cur - step);
}

private float pseudoRand01(uint state) @safe @nogc pure nothrow
{
    uint x = state ^ (state << 13);
    x ^= x >> 17;
    x ^= x << 5;
    return cast(float)(x & 0xFFFFFFu) / cast(float) 0x1000000u;
}

/// Manages smooth hover/press state-layer transitions and expanding radial ripples / sparkles.
struct InkController
{
    bool reducedMotion;
    private NodeFadeEntry[ulong] _fades;
    private InkRippleInstance[] _ripples;
    private ulong _lastHoveredKey;
    private ulong _lastPressedKey;
    private MonoTime _lastTick;
    private bool _tickInit;
    private uint _nextSeed = 1;

    /// Update the currently hovered node key so the old node fades out and the new fades in.
    void updatePointerHover(ulong key, float fadeMs = 100f) @safe nothrow
    {
        if (key == _lastHoveredKey)
            return;
        if (_lastHoveredKey != 0)
        {
            if (auto p = _lastHoveredKey in _fades)
            {
                p.hoverTarget = 0f;
                p.hoverMs = reducedMotion ? 0f : fadeMs;
                if (reducedMotion)
                    p.hoverAlpha = 0f;
            }
        }
        _lastHoveredKey = key;
        if (key != 0)
        {
            NodeFadeEntry entry;
            if (auto p = key in _fades)
                entry = *p;
            entry.hoverTarget = 1f;
            entry.hoverMs = reducedMotion ? 0f : fadeMs;
            if (reducedMotion)
                entry.hoverAlpha = 1f;
            _fades[key] = entry;
        }
    }

    /// Spawn a new ripple/sparkle at node-local `(localX, localY)` and start press-layer fade-in.
    void spawnRipple(ulong key, float localX, float localY, float w, float h,
        const ref InteractionStyle style) @safe nothrow
    {
        if (key == 0 || w <= 0f || h <= 0f)
            return;

        if (_lastPressedKey != 0 && _lastPressedKey != key)
        {
            if (auto p = _lastPressedKey in _fades)
            {
                p.pressTarget = 0f;
                p.pressMs = reducedMotion ? 0f : style.pressFadeMs;
                if (reducedMotion)
                    p.pressAlpha = 0f;
            }
        }
        _lastPressedKey = key;

        NodeFadeEntry entry;
        if (auto p = key in _fades)
            entry = *p;
        entry.pressTarget = 1f;
        entry.pressMs = reducedMotion ? 0f : style.pressFadeMs;
        if (reducedMotion)
            entry.pressAlpha = 1f;
        _fades[key] = entry;

        if (style.inkEffect == InkEffectKind.none || reducedMotion)
            return;

        // Target radius reaches the farthest corner with slight M3 over-expansion margin.
        const float dx = max(localX, w - localX);
        const float dy = max(localY, h - localY);
        const float radius = max(12.0f, sqrt(dx * dx + dy * dy) * 1.12f);

        InkRippleInstance inst;
        inst.key = key;
        inst.localX = clamp(localX, 0f, w);
        inst.localY = clamp(localY, 0f, h);
        inst.targetRadius = radius;
        inst.expandMs = max(60f, style.rippleExpandMs);
        inst.fadeMs = max(80f, style.rippleFadeMs);
        inst.sparkle = (style.inkEffect == InkEffectKind.sparkle);
        inst.seed = _nextSeed++ * 2654435761u;
        _ripples ~= inst;
    }

    /// Confirm pointer release: active ripples begin their fade-out tail and press layer releases.
    void confirmAllActive() @safe nothrow
    {
        foreach (ref r; _ripples)
            r.releasing = true;
        if (_lastPressedKey != 0)
        {
            if (auto p = _lastPressedKey in _fades)
                p.pressTarget = 0f;
            _lastPressedKey = 0;
        }
    }

    /// Cancel active ripples immediately (e.g. pointer cancel or window focus loss).
    void cancelAllActive() @safe nothrow
    {
        _ripples.length = 0;
        if (_lastPressedKey != 0)
        {
            if (auto p = _lastPressedKey in _fades)
            {
                p.pressTarget = 0f;
                p.pressAlpha = 0f;
            }
            _lastPressedKey = 0;
        }
    }

    /// True while any fade transition or expanding ripple is still in flight.
    bool hasActive() const @safe @nogc pure nothrow
    {
        if (_ripples.length > 0)
            return true;
        foreach (ref e; _fades)
            if (e.active())
                return true;
        return false;
    }

    /// Advance fades and ripples. Pass `dtMs < 0` to use wall-clock time; `dtMs >= 0` for deterministic tests.
    bool tick(float dtMs = -1f) @safe nothrow
    {
        if (!hasActive())
        {
            _tickInit = false;
            return false;
        }

        float stepMs = dtMs;
        if (stepMs < 0f)
        {
            const now = MonoTime.currTime;
            if (_tickInit)
                stepMs = cast(float)(now - _lastTick).total!"usecs" / 1000.0f;
            else
                stepMs = 16.0f;
            _lastTick = now;
            _tickInit = true;
        }
        if (stepMs > 50f)
            stepMs = 50f;
        if (stepMs < 0f)
            stepMs = 0f;

        bool changed = false;

        ulong[] removeKeys;
        foreach (k, ref e; _fades)
        {
            if (e.active())
            {
                const float prevH = e.hoverAlpha;
                const float prevP = e.pressAlpha;
                e.hoverAlpha = approachAlpha(e.hoverAlpha, e.hoverTarget, stepMs, e.hoverMs);
                e.pressAlpha = approachAlpha(e.pressAlpha, e.pressTarget, stepMs, e.pressMs);
                if (e.hoverAlpha != prevH || e.pressAlpha != prevP)
                    changed = true;
            }
            if (!e.active() && e.hoverAlpha <= 0f && e.pressAlpha <= 0f && k != _lastHoveredKey && k != _lastPressedKey)
                removeKeys ~= k;
        }
        foreach (k; removeKeys)
            _fades.remove(k);

        size_t keep = 0;
        foreach (i; 0 .. _ripples.length)
        {
            auto r = _ripples[i];
            if (r.expandProgress < 1.0f)
            {
                r.expandProgress = min(1.0f, r.expandProgress + stepMs / r.expandMs);
                changed = true;
            }
            if (r.releasing || r.expandProgress >= 1.0f)
            {
                if (r.releasing)
                {
                    r.fadeProgress = min(1.0f, r.fadeProgress + stepMs / r.fadeMs);
                    changed = true;
                }
            }
            if (r.fadeProgress < 1.0f)
                _ripples[keep++] = r;
        }
        _ripples.length = keep;
        return changed;
    }

    /// Snap all active fades to target and drop active ripples (used by offscreen static captures).
    void snapAll() @safe nothrow
    {
        _ripples.length = 0;
        foreach (ref e; _fades)
        {
            e.hoverAlpha = e.hoverTarget;
            e.pressAlpha = e.pressTarget;
        }
        _tickInit = false;
    }

    float hoverAlphaFor(ulong key) const @safe @nogc pure nothrow
    {
        if (auto p = key in _fades)
            return p.hoverAlpha;
        return 0f;
    }

    float pressAlphaFor(ulong key) const @safe @nogc pure nothrow
    {
        if (auto p = key in _fades)
            return p.pressAlpha;
        return 0f;
    }

    size_t activeRippleCount() const @safe @nogc pure nothrow
    {
        return _ripples.length;
    }

    /// Emit clipped state-layer wash and any active `InkRipple` / `InkSparkle` effects for a node.
    void paintNodeInk(ref DisplayList list, ulong key, float x, float y, float w, float h, float radius,
        ColorRgba baseTint, bool focused, bool hovered, bool pressed,
        const ref InteractionStyle style) const @safe nothrow
    {
        if (w <= 0f || h <= 0f)
            return;

        const float hA = max(hoverAlphaFor(key), hovered && !hasActive() ? 1.0f : 0.0f);
        const float pA = max(pressAlphaFor(key), pressed && style.inkEffect == InkEffectKind.none ? 1.0f : 0.0f);
        float layerAlpha = max(hA * style.hoverLayerOpacity, focused ? style.focusLayerOpacity : 0f);
        layerAlpha = clamp(layerAlpha + pA * style.pressedLayerOpacity, 0f, 0.35f);

        bool hasRipple = false;
        foreach (ref r; _ripples)
            if (r.key == key)
            {
                hasRipple = true;
                break;
            }

        if (layerAlpha <= 0.004f && !hasRipple)
            return;

        emitRoundedClipPush(list, x, y, w, h, radius);
        scope (exit)
            list.clipPop();

        if (layerAlpha > 0.004f)
        {
            const ubyte washA = cast(ubyte)(layerAlpha * 255.0f + 0.5f);
            list.fillRoundedRect(x, y, w, h, radius, ColorRgba(baseTint.r, baseTint.g, baseTint.b, washA));
        }

        foreach (ref r; _ripples)
        {
            if (r.key != key)
                continue;
            const float ex = inkEaseOut(r.expandProgress);
            const float fadeMul = 1.0f - inkEaseOut(r.fadeProgress);
            if (fadeMul <= 0.01f)
                continue;
            const float curR = max(4.0f, r.targetRadius * ex);
            const float cx = x + r.localX;
            const float cy = y + r.localY;
            const ubyte innerA = cast(ubyte) clamp((style.pressedLayerOpacity + 0.08f) * fadeMul * 255.0f, 0f, 110f);
            const ubyte edgeA = cast(ubyte) clamp((style.pressedLayerOpacity + 0.14f) * fadeMul * 255.0f, 0f, 130f);

            // Soft radial wash expanding from the exact pointer contact point.
            emitRadialRect(list, x, y, w, h, cx, cy, curR,
                ColorRgba(baseTint.r, baseTint.g, baseTint.b, innerA),
                ColorRgba(baseTint.r, baseTint.g, baseTint.b, 0),
                1.0f);

            if (r.sparkle)
            {
                // Crisp advancing wave ring + procedural golden-angle twinkle flecks (Flutter InkSparkle feel).
                const ubyte ringA = cast(ubyte) clamp(edgeA * 0.55f, 0f, 90f);
                if (ringA > 4)
                    list.strokeCircle(cx, cy, curR * 0.96f, 2.0f, ColorRgba(baseTint.r, baseTint.g, baseTint.b, ringA));

                const float fleckFade = style.sparkleNoiseOpacity * fadeMul * (1.0f - 0.35f * r.expandProgress);
                enum int fleckCount = 24;
                enum float goldenAngle = 2.39996323f;
                foreach (int fi; 0 .. fleckCount)
                {
                    const uint st = r.seed + cast(uint)(fi + 1) * 747796405u;
                    const float radialJitter = 0.25f + 0.72f * pseudoRand01(st);
                    const float phaseJitter = pseudoRand01(st ^ 0x9E3779B9u);
                    const float ang = fi * goldenAngle + phaseJitter * 0.9f;
                    const float dist = curR * radialJitter;
                    const float fx = cx + cos(ang) * dist;
                    const float fy = cy + sin(ang) * dist;
                    const float twinkle = 0.45f + 0.55f * sin((r.expandProgress * 5.0f + phaseJitter) * PI * 2.0f);
                    const ubyte fa = cast(ubyte) clamp(fleckFade * twinkle * 255.0f, 0f, 120f);
                    if (fa > 4)
                    {
                        const float fr = 1.1f + 1.5f * pseudoRand01(st ^ 0x85EBCA6Bu);
                        list.fillCircle(fx, fy, fr, ColorRgba(baseTint.r, baseTint.g, baseTint.b, fa));
                    }
                }
            }
        }
    }
}

unittest
{
    InkController ctrl;
    InteractionStyle m3;
    m3.inkEffect = InkEffectKind.sparkle;
    m3.hoverLayerOpacity = 0.08f;
    m3.pressedLayerOpacity = 0.12f;
    m3.hoverFadeMs = 100f;
    m3.pressFadeMs = 100f;
    m3.rippleExpandMs = 200f;
    m3.rippleFadeMs = 200f;

    const ulong k = inkKeyForNode(10, 20, 120, 40);
    ctrl.updatePointerHover(k, 100f);
    assert(ctrl.hasActive());
    ctrl.tick(50f);
    assert(ctrl.hoverAlphaFor(k) > 0.4f && ctrl.hoverAlphaFor(k) < 0.6f);
    ctrl.tick(60f);
    assert(ctrl.hoverAlphaFor(k) == 1.0f);

    ctrl.spawnRipple(k, 30, 20, 120, 40, m3);
    assert(ctrl.activeRippleCount() == 1);
    ctrl.tick(50f);

    DisplayList dl;
    ctrl.paintNodeInk(dl, k, 10, 20, 120, 40, 20f, ColorRgba.rgb(255, 255, 255), false, true, true, m3);
    bool sawClipPush = false;
    bool sawClipPop = false;
    size_t sparkleDots = 0;
    foreach (ref cmd; dl.cmds)
    {
        if (cmd.op == DrawOp.ClipPush) sawClipPush = true;
        if (cmd.op == DrawOp.ClipPop) sawClipPop = true;
        if (cmd.op == DrawOp.FillCircle) sparkleDots++;
    }
    assert(sawClipPush && sawClipPop);
    assert(sparkleDots > 0);

    ctrl.confirmAllActive();
    foreach (_; 0 .. 20)
        ctrl.tick(25f);
    assert(ctrl.activeRippleCount() == 0);

    // Reduced motion snaps fades and suppresses ripples.
    InkController reduced;
    reduced.reducedMotion = true;
    reduced.updatePointerHover(k, 100f);
    assert(reduced.hoverAlphaFor(k) == 1.0f);
    reduced.spawnRipple(k, 30, 20, 120, 40, m3);
    assert(reduced.activeRippleCount() == 0);
}
