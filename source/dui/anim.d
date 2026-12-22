/// Wall-clock animation registry for smooth hover, toggle, scrollbar, and shimmer effects.
module dui.anim;

import core.time : MonoTime;

struct FloatAnim
{
    float startVal = 0;
    float current = 0;
    float target = 0;
    float durationMs = 100f;
    EasingCurve easing = EasingCurve.easeOutCubic;
    MonoTime startTime;
    bool active;
}

float easeOutCubic(float t) @safe @nogc pure nothrow
{
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    const u = 1.0f - t;
    return 1.0f - u * u * u;
}

float easeInOutQuad(float t) @safe @nogc pure nothrow
{
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    return t < 0.5f ? 2.0f * t * t : 1.0f - (-2.0f * t + 2.0f) * (-2.0f * t + 2.0f) * 0.5f;
}


// ---- Easing curves -------------------------------------------------------

/// Named easing curves for animations and smooth scrolling.
enum EasingCurve : ubyte
{
    linear,
    easeOutCubic,
    easeInOutQuad,
    /// Smooth S-curve: normalized logistic sigmoid, slow start, fast middle, slow end.
    easeInOutSigmoid,
}

/// Steepness of the default sigmoid S-curve (higher = flatter ends, sharper middle).
enum float sigmoidSteepness = 8f;

/// Normalized logistic sigmoid ease-in-out S-curve.
/// `sigmoid((1 / (1 + e^(-k (t - 0.5)))) - s0) / (s1 - s0)`, rescaled so f(0) = 0 and f(1) = 1.
float easeInOutSigmoid(float t, float k = sigmoidSteepness) @safe @nogc pure nothrow
{
    import std.math : exp;
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    if (k <= 0) return t;
    const s0 = 1f / (1f + exp(k * 0.5f));
    const s1 = 1f / (1f + exp(-k * 0.5f));
    const s = 1f / (1f + exp(-k * (t - 0.5f)));
    const v = (s - s0) / (s1 - s0);
    return v < 0 ? 0 : (v > 1 ? 1 : v);
}

/// Evaluate a named easing curve at normalized time `t` in [0, 1].
float ease(EasingCurve curve, float t) @safe @nogc pure nothrow
{
    final switch (curve)
    {
    case EasingCurve.linear:
        return t <= 0 ? 0 : (t >= 1 ? 1 : t);
    case EasingCurve.easeOutCubic:
        return easeOutCubic(t);
    case EasingCurve.easeInOutQuad:
        return easeInOutQuad(t);
    case EasingCurve.easeInOutSigmoid:
        return easeInOutSigmoid(t);
    }
}

/// Interpolate `from` -> `to` with a named easing curve.
float easeLerp(float from, float to, float t, EasingCurve curve = EasingCurve.easeInOutSigmoid) @safe @nogc pure nothrow
{
    return from + (to - from) * ease(curve, t);
}

/// Keyed collection of active float animations backed by `MonoTime`.
struct AnimationRegistry
{
    private FloatAnim[string] _anims;

    void setImmediate(string key, float val) @safe
    {
        _anims[key] = FloatAnim(val, val, val, 0, EasingCurve.easeOutCubic, MonoTime.currTime, false);
    }

    /// Animate `key` toward `target` over `durationMs` (no-op if already targeting `target`).
    void animateTo(string key, float target, float durationMs = 100f, float initialIfMissing = 0f,
        EasingCurve easing = EasingCurve.easeOutCubic) @safe
    {
        auto now = MonoTime.currTime;
        if (auto p = key in _anims)
        {
            if (p.target == target)
                return;
            p.startVal = p.current;
            p.target = target;
            p.durationMs = durationMs > 0 ? durationMs : 1f;
            p.easing = easing;
            p.startTime = now;
            p.active = true;
            return;
        }
        if (initialIfMissing == target)
        {
            _anims[key] = FloatAnim(target, target, target, durationMs, easing, now, false);
            return;
        }
        _anims[key] = FloatAnim(initialIfMissing, initialIfMissing, target,
            durationMs > 0 ? durationMs : 1f, easing, now, true);
    }

    float get(string key, float fallback = 0f) const @safe @nogc pure nothrow
    {
        if (auto p = key in _anims)
            return p.current;
        return fallback;
    }

    /// Easing curve assigned to `key` (defaults to easeOutCubic).
    EasingCurve easingOf(string key) const @safe @nogc pure nothrow
    {
        if (auto p = key in _anims)
            return p.easing;
        return EasingCurve.easeOutCubic;
    }

    bool hasActive() const @safe @nogc pure nothrow
    {
        foreach (ref a; _anims)
            if (a.active)
                return true;
        return false;
    }

    bool tick() @safe
    {
        const now = MonoTime.currTime;
        bool anyChanged = false;
        foreach (ref a; _anims)
        {
            if (!a.active)
                continue;
            const elapsedMs = cast(float)(now - a.startTime).total!"usecs" / 1000.0f;
            const rawT = a.durationMs > 0 ? elapsedMs / a.durationMs : 1.0f;
            if (rawT >= 1.0f)
            {
                a.current = a.target;
                a.active = false;
                anyChanged = true;
            }
            else
            {
                const eased = ease(a.easing, rawT);
                a.current = a.startVal + (a.target - a.startVal) * eased;
                anyChanged = true;
            }
        }
        return anyChanged;
    }

    /// Periodic 0..1 sawtooth phase for infinite subtle shimmers (e.g. loading placeholders).
    static float shimmerPhase(float periodMs = 1400f) @safe nothrow
    {
        const ms = cast(double) MonoTime.currTime.ticks * 1000.0 / MonoTime.ticksPerSecond;
        const p = periodMs > 0 ? periodMs : 1400f;
        const frac = (ms % p) / p;
        return cast(float) frac;
    }
}

unittest
{
    AnimationRegistry reg;
    reg.animateTo("close", 1.0f, 100f, 0.0f);
    assert(reg.hasActive());
    assert(reg.get("close") == 0.0f);
}

unittest
{
    import std.math : fabs;
    // Endpoints pinned exactly.
    assert(easeInOutSigmoid(0f) == 0f && easeInOutSigmoid(1f) == 1f);
    assert(easeInOutSigmoid(-1f) == 0f && easeInOutSigmoid(2f) == 1f);
    // Midpoint is exactly 0.5 and the curve is point-symmetric (S shape).
    assert(fabs(easeInOutSigmoid(0.5f) - 0.5f) < 1e-5f);
    foreach (i; 0 .. 11)
    {
        const t = i / 10f;
        assert(fabs(easeInOutSigmoid(t) + easeInOutSigmoid(1f - t) - 1f) < 1e-4f);
    }
    // Monotonic, slow start (below linear early), fast middle.
    float prev = 0;
    foreach (i; 1 .. 100)
    {
        const v = easeInOutSigmoid(i / 100f);
        assert(v >= prev);
        prev = v;
    }
    assert(easeInOutSigmoid(0.1f) < 0.1f);
    assert(easeInOutSigmoid(0.9f) > 0.9f);
    assert(easeInOutSigmoid(0.6f) - easeInOutSigmoid(0.4f) > 0.2f);
    assert(ease(EasingCurve.easeInOutSigmoid, 0.5f) == easeInOutSigmoid(0.5f));
    assert(ease(EasingCurve.linear, 0.3f) == 0.3f);
    assert(fabs(easeLerp(10f, 20f, 0.5f) - 15f) < 1e-4f);

    AnimationRegistry reg2;
    reg2.animateTo("sig", 1f, 100f, 0f, EasingCurve.easeInOutSigmoid);
    assert(reg2.easingOf("sig") == EasingCurve.easeInOutSigmoid);
    reg2.animateTo("plain", 1f, 100f, 0f);
    assert(reg2.easingOf("plain") == EasingCurve.easeOutCubic);
}
