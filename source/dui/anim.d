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
    /// WinUI 3 / Fluent fast-start decelerate (`cubic-bezier(0.1, 0.9, 0.2, 1.0)` approximation).
    winuiDecelerate,
}

/// Fast-start, crisp-settle deceleration curve inspired by WinUI 3 / Fluent motion.
float easeWinuiDecelerate(float t) @safe @nogc pure nothrow
{
    import std.math : pow;
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    // Smooth approximation of cubic-bezier(0.1, 0.9, 0.2, 1.0) matching rapid lift & gentle landing.
    return 1.0f - pow(1.0f - t, 4.0f);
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
    case EasingCurve.winuiDecelerate:
        return easeWinuiDecelerate(t);
    }
}

/// Exact closed-form damped harmonic oscillator (ported from Rustyfiles `rf-glass/src/spring.rs`).
struct Spring1D
{
    float value = 0f;
    float velocity = 0f;
    float target = 0f;
    float omega = 20.0f;   // angular frequency rad/s (OMEGA_LEAD=22, OMEGA_TRAIL=15)
    float zeta = 0.82f;    // damping ratio (underdamped crisp settle without wobble)
    bool initialized;

    void snap(float v) @safe @nogc pure nothrow
    {
        value = v;
        target = v;
        velocity = 0f;
        initialized = true;
    }

    void setTarget(float t, float newOmega = -1f, float newZeta = -1f) @safe @nogc pure nothrow
    {
        if (newOmega > 0f) omega = newOmega;
        if (newZeta > 0f) zeta = newZeta;
        if (!initialized)
        {
            snap(t);
            return;
        }
        target = t;
    }

    bool settled(float epsPos = 0.05f, float epsVel = 0.25f) const @safe @nogc pure nothrow
    {
        import std.math : fabs;
        return fabs(target - value) <= epsPos && fabs(velocity) <= epsVel;
    }

    bool step(float dtSec) @safe @nogc pure nothrow
    {
        import std.math : cos, exp, sin, sqrt;
        if (!initialized)
            return false;
        if (dtSec <= 0f)
            return !settled();
        const float dt = dtSec > 0.05f ? 0.05f : dtSec; // MAX_STEP = 0.05s
        const float x0 = value - target;
        const float v0 = velocity;
        const float w = omega;
        const float z = zeta;
        if (z < 0.9999f)
        {
            const float wd = w * sqrt(1.0f - z * z);
            const float e = exp(-z * w * dt);
            const float c = cos(wd * dt);
            const float s = sin(wd * dt);
            const float B = (v0 + z * w * x0) / wd;
            value = target + e * (x0 * c + B * s);
            velocity = e * ((B * wd - z * w * x0) * c - (x0 * wd + z * w * B) * s);
        }
        else if (z <= 1.0001f)
        {
            const float e = exp(-w * dt);
            const float B = v0 + w * x0;
            value = target + e * (x0 + B * dt);
            velocity = e * (v0 - w * B * dt);
        }
        else
        {
            const float q = w * sqrt(z * z - 1.0f);
            const float r1 = -z * w + q;
            const float r2 = -z * w - q;
            const float c1 = (v0 - r2 * x0) / (r1 - r2);
            const float c2 = x0 - c1;
            const float e1 = exp(r1 * dt);
            const float e2 = exp(r2 * dt);
            value = target + c1 * e1 + c2 * e2;
            velocity = c1 * r1 * e1 + c2 * r2 * e2;
        }
        if (settled())
        {
            value = target;
            velocity = 0f;
            return false;
        }
        return true;
    }
}

/// Paired leading/trailing edge spring producing liquid stretch while gliding between rects.
struct RectSpring
{
    Spring1D lead;
    Spring1D trail;
    float crossPos = 0f;
    float crossSize = 0f;
    bool initialized;

    enum float omegaLead = 22.0f;
    enum float omegaTrail = 15.0f;
    enum float defaultZeta = 0.82f;

    void snap(float pos, float size) @safe @nogc pure nothrow
    {
        lead.snap(pos);
        trail.snap(pos + size);
        initialized = true;
    }

    void setTarget(float pos, float size) @safe @nogc pure nothrow
    {
        if (!initialized)
        {
            snap(pos, size);
            return;
        }
        const bool movingForward = pos >= lead.value;
        lead.setTarget(pos, movingForward ? omegaTrail : omegaLead, defaultZeta);
        trail.setTarget(pos + size, movingForward ? omegaLead : omegaTrail, defaultZeta);
    }

    float start() const @safe @nogc pure nothrow
    {
        return lead.value < trail.value ? lead.value : trail.value;
    }

    float span() const @safe @nogc pure nothrow
    {
        import std.math : fabs;
        return fabs(trail.value - lead.value);
    }

    bool active() const @safe @nogc pure nothrow
    {
        return initialized && (!lead.settled() || !trail.settled());
    }

    bool step(float dtSec) @safe @nogc pure nothrow
    {
        if (!initialized)
            return false;
        const a = lead.step(dtSec);
        const b = trail.step(dtSec);
        return a || b;
    }
}

/// Query OS reduced-motion preference (`SPI_GETCLIENTAREAANIMATION` on Windows; false elsewhere).
bool systemPrefersReducedMotion() @trusted nothrow
{
    version (Windows)
    {
        import core.sys.windows.windows : BOOL, SystemParametersInfoW, TRUE;
        enum uint SPI_GETCLIENTAREAANIMATION = 0x1042;
        BOOL enabled = TRUE;
        if (SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0))
            return enabled == 0;
        return false;
    }
    else
    {
        return false;
    }
}

// ---- Procedural reusable icon motion presets ----------------------------

enum IconMotionKind : ubyte
{
    none,
    bounceScale,
    wiggleLeftRight,
    wiggleRightLeft,
    nudgeUp,
    nudgeDown,
    nudgeLeft,
    nudgeRight,
    spinOnce,
    spinContinuous,
    pulse,
}

struct IconMotionFrame
{
    float scaleX = 1.0f;
    float scaleY = 1.0f;
    float translateX = 0.0f;
    float translateY = 0.0f;
    float rotateRad = 0.0f;
    float opacity = 1.0f;
}

/// Evaluate a procedural icon motion curve at normalized progress `t` in `[0, 1]`.
IconMotionFrame evaluateIconMotion(IconMotionKind kind, float t) @safe @nogc pure nothrow
{
    import std.math : PI, sin;
    IconMotionFrame f;
    if (kind == IconMotionKind.none)
        return f;
    const float u = t < 0f ? 0f : (t > 1f ? 1f : t);
    final switch (kind)
    {
    case IconMotionKind.none:
        return f;
    case IconMotionKind.bounceScale:
        {
            // Quick dip out, spring overshoot in, settle cleanly to 1.0.
            const float wave = -sin(u * PI * 2.0f) * (1.0f - u) * 0.24f;
            const float s = 1.0f + wave;
            f.scaleX = s;
            f.scaleY = s;
            return f;
        }
    case IconMotionKind.wiggleLeftRight:
        f.rotateRad = -sin(u * PI * 3.0f) * (1.0f - u) * 0.28f;
        return f;
    case IconMotionKind.wiggleRightLeft:
        f.rotateRad = sin(u * PI * 3.0f) * (1.0f - u) * 0.28f;
        return f;
    case IconMotionKind.nudgeUp:
        f.translateY = -sin(u * PI) * 3.2f;
        return f;
    case IconMotionKind.nudgeDown:
        f.translateY = sin(u * PI) * 3.2f;
        return f;
    case IconMotionKind.nudgeLeft:
        f.translateX = -sin(u * PI) * 3.2f;
        return f;
    case IconMotionKind.nudgeRight:
        f.translateX = sin(u * PI) * 3.2f;
        return f;
    case IconMotionKind.spinOnce:
        f.rotateRad = easeOutCubic(u) * (PI * 2.0f);
        return f;
    case IconMotionKind.spinContinuous:
        f.rotateRad = u * (PI * 2.0f);
        return f;
    case IconMotionKind.pulse:
        {
            const float s = 1.0f + sin(u * PI) * 0.16f;
            f.scaleX = s;
            f.scaleY = s;
            f.opacity = 1.0f;
            return f;
        }
    }
}

// ---- Page / tab transition helpers --------------------------------------

enum TransitionDirection : byte
{
    none = 0,
    forward = 1,
    backward = -1,
}

struct PageTransitionFrame
{
    float offsetX = 0f;
    float offsetY = 0f;
    float opacity = 1f;
}

/// Evaluate a WinUI-style decelerate slide + cross-fade transition frame at progress `t` in `[0, 1]`.
PageTransitionFrame evaluatePageTransition(float t, TransitionDirection dir,
    float slidePx = 24f, bool vertical = false, bool reducedMotion = false) @safe @nogc pure nothrow
{
    PageTransitionFrame f;
    if (reducedMotion || dir == TransitionDirection.none || t >= 1.0f)
        return f;
    const float e = easeWinuiDecelerate(t < 0f ? 0f : t);
    const float dist = (1.0f - e) * slidePx * cast(float) dir;
    if (vertical)
        f.offsetY = dist;
    else
        f.offsetX = dist;
    f.opacity = e;
    return f;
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
    private RectSpring[string] _springs;
    private MonoTime _lastSpringTick;
    private bool _springTickInit;
    bool reducedMotion;

    void setImmediate(string key, float val) @safe
    {
        _anims[key] = FloatAnim(val, val, val, 0, EasingCurve.easeOutCubic, MonoTime.currTime, false);
    }

    /// Trigger a one-shot procedural icon motion under `key` (restarts cleanly from 0).
    void triggerIconMotion(string key, IconMotionKind kind, float durationMs = 420f) @safe
    {
        if (kind == IconMotionKind.none || reducedMotion)
        {
            setImmediate(key, 1.0f);
            return;
        }
        auto now = MonoTime.currTime;
        _anims[key] = FloatAnim(0f, 0f, 1f, durationMs > 0f ? durationMs : 420f, EasingCurve.linear, now, true);
    }

    /// Sample the active `IconMotionFrame` for `key` (handles continuous spin via wall-clock phase).
    IconMotionFrame sampleIconMotion(string key, IconMotionKind kind, float periodMs = 950f) const @safe nothrow
    {
        if (kind == IconMotionKind.none || reducedMotion)
            return IconMotionFrame.init;
        if (kind == IconMotionKind.spinContinuous)
            return evaluateIconMotion(kind, shimmerPhase(periodMs));
        if (auto p = key in _anims)
            return p.active ? evaluateIconMotion(kind, p.current) : IconMotionFrame.init;
        return IconMotionFrame.init;
    }

    /// Update or snap a keyed `RectSpring` (e.g., sliding tab underline or sidebar selection pill).
    void setIndicatorTarget(string key, float pos, float size, bool snapNow = false) @safe
    {
        if (auto sp = key in _springs)
        {
            if (reducedMotion || snapNow)
                sp.snap(pos, size);
            else
                sp.setTarget(pos, size);
            return;
        }
        RectSpring rs;
        rs.snap(pos, size);
        _springs[key] = rs;
    }

    bool getIndicator(string key, out float pos, out float size) const @safe @nogc pure nothrow
    {
        if (auto sp = key in _springs)
        {
            pos = sp.start();
            size = sp.span();
            return true;
        }
        return false;
    }

    /// Immediately reset `key` to `startVal` and animate to `targetVal` (always restarts even if settled at `targetVal`).
    void restartTo(string key, float startVal, float targetVal, float durationMs = 220f,
        EasingCurve easing = EasingCurve.winuiDecelerate) @safe
    {
        if (reducedMotion)
        {
            setImmediate(key, targetVal);
            return;
        }
        _anims[key] = FloatAnim(startVal, startVal, targetVal,
            durationMs > 0 ? durationMs : 1f, easing, MonoTime.currTime, true);
    }

    /// Snap all active float animations and springs immediately to their targets (used by offscreen captures).
    void snapAll() @safe @nogc nothrow
    {
        foreach (ref a; _anims)
        {
            a.current = a.target;
            a.active = false;
        }
        foreach (ref s; _springs)
        {
            if (s.initialized)
            {
                s.lead.snap(s.lead.target);
                s.trail.snap(s.trail.target);
            }
        }
        _springTickInit = false;
    }

    /// Animate `key` toward `target` over `durationMs` (no-op if already targeting `target`).
    void animateTo(string key, float target, float durationMs = 100f, float initialIfMissing = 0f,
        EasingCurve easing = EasingCurve.easeOutCubic) @safe
    {
        if (reducedMotion)
        {
            setImmediate(key, target);
            return;
        }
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
        foreach (ref s; _springs)
            if (s.active())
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
        if (_springs.length)
        {
            bool anySpringActive = false;
            foreach (ref s; _springs)
                if (s.active()) { anySpringActive = true; break; }
            if (!anySpringActive)
            {
                _springTickInit = false;
            }
            else
            {
                float dt = 1.0f / 60.0f;
                if (_springTickInit)
                {
                    const usecs = (now - _lastSpringTick).total!"usecs";
                    dt = usecs > 0 ? cast(float) usecs / 1_000_000.0f : 0.0f;
                }
                _lastSpringTick = now;
                _springTickInit = true;
                foreach (ref s; _springs)
                {
                    if (s.active())
                    {
                        s.step(dt);
                        anyChanged = true;
                    }
                }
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

    // Closed-form spring & RectSpring settle cleanly toward target.
    Spring1D sp;
    sp.snap(0f);
    sp.setTarget(100f);
    foreach (_; 0 .. 120)
        sp.step(1.0f / 60.0f);
    assert(fabs(sp.value - 100f) < 0.2f);
    assert(sp.settled());

    RectSpring rs;
    rs.snap(10f, 40f);
    rs.setTarget(120f, 60f);
    assert(rs.active());
    foreach (_; 0 .. 150)
        rs.step(1.0f / 60.0f);
    assert(fabs(rs.start() - 120f) < 0.5f);
    assert(fabs(rs.span() - 60f) < 0.5f);

    // Icon motion presets return identity at rest and animate cleanly mid-curve.
    const rest = evaluateIconMotion(IconMotionKind.bounceScale, 0f);
    assert(fabs(rest.scaleX - 1f) < 1e-4f);
    const midNudge = evaluateIconMotion(IconMotionKind.nudgeUp, 0.5f);
    assert(midNudge.translateY < -2.0f);
    const spinEnd = evaluateIconMotion(IconMotionKind.spinOnce, 1f);
    assert(spinEnd.rotateRad > 6.2f);
    const pageMid = evaluatePageTransition(0.5f, TransitionDirection.forward, 24f);
    assert(pageMid.offsetX > 0f && pageMid.opacity > 0.8f);
    const pageReduced = evaluatePageTransition(0.2f, TransitionDirection.forward, 24f, false, true);
    assert(pageReduced.offsetX == 0f && pageReduced.opacity == 1f);
}
