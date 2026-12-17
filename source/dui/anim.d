/// Wall-clock animation registry for smooth hover, toggle, scrollbar, and shimmer effects.
module dui.anim;

import core.time : MonoTime;

struct FloatAnim
{
    float startVal = 0;
    float current = 0;
    float target = 0;
    float durationMs = 100f;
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

/// Keyed collection of active float animations backed by `MonoTime`.
struct AnimationRegistry
{
    private FloatAnim[string] _anims;

    void setImmediate(string key, float val) @safe
    {
        _anims[key] = FloatAnim(val, val, val, 0, MonoTime.currTime, false);
    }

    /// Animate `key` toward `target` over `durationMs` (no-op if already targeting `target`).
    void animateTo(string key, float target, float durationMs = 100f, float initialIfMissing = 0f) @safe
    {
        auto now = MonoTime.currTime;
        if (auto p = key in _anims)
        {
            if (p.target == target)
                return;
            p.startVal = p.current;
            p.target = target;
            p.durationMs = durationMs > 0 ? durationMs : 1f;
            p.startTime = now;
            p.active = true;
            return;
        }
        if (initialIfMissing == target)
        {
            _anims[key] = FloatAnim(target, target, target, durationMs, now, false);
            return;
        }
        _anims[key] = FloatAnim(initialIfMissing, initialIfMissing, target,
            durationMs > 0 ? durationMs : 1f, now, true);
    }

    float get(string key, float fallback = 0f) const @safe @nogc pure nothrow
    {
        if (auto p = key in _anims)
            return p.current;
        return fallback;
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
                const eased = easeOutCubic(rawT);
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
