/// Lightweight native D Lottie vector animation player (Bodymovin JSON subset).
/// Supports animated shapes (`rc`, `el`, `sh` with Bezier tangents `i`/`o`), fill (`fl`),
/// stroke (`st`), trim paths (`tm`), transforms (`p`, `s`, `r`, `o`), cubic easing
/// keyframes, and optional theme tinting.
module dui.lottie;

import dew;
import dui.anim : AnimationRegistry;
import dui.theme : ThemeTokens;
import dui.theme_paint : hintCustomPaint, hintLiveAnimation;
import std.algorithm : clamp, max, min;
import std.json : JSONType, JSONValue, parseJSON;
import std.math : PI, abs, cos, sin, sqrt;

struct LottieVec2
{
    float x = 0f;
    float y = 0f;
}

struct LottieKeyframe
{
    float t = 0f;
    float[] startVals;
    float[] endVals;
    float ox = 0.33f, oy = 0f;
    float ix = 0.67f, iy = 1f;
}

struct LottieProp
{
    bool animated;
    float[] staticVals;
    LottieKeyframe[] keys;

    float evalScalar(float frame, float fallback = 0f) const @safe @nogc pure nothrow
    {
        float[1] buf;
        const n = evalInto(frame, buf[]);
        return n > 0 ? buf[0] : fallback;
    }

    LottieVec2 evalVec2(float frame, float fx = 0f, float fy = 0f) const @safe @nogc pure nothrow
    {
        float[2] buf = [fx, fy];
        evalInto(frame, buf[]);
        return LottieVec2(buf[0], buf[1]);
    }

    size_t evalInto(float frame, float[] outBuf) const @safe @nogc pure nothrow
    {
        if (!animated)
        {
            const n = min(outBuf.length, staticVals.length);
            foreach (i; 0 .. n)
                outBuf[i] = staticVals[i];
            return n;
        }
        if (!keys.length)
            return 0;
        if (frame <= keys[0].t)
        {
            const n = min(outBuf.length, keys[0].startVals.length);
            foreach (i; 0 .. n)
                outBuf[i] = keys[0].startVals[i];
            return n;
        }
        foreach (idx; 0 .. keys.length)
        {
            const ref k = keys[idx];
            if (idx + 1 == keys.length)
            {
                const src = k.endVals.length ? k.endVals : k.startVals;
                const n = min(outBuf.length, src.length);
                foreach (i; 0 .. n)
                    outBuf[i] = src[i];
                return n;
            }
            const ref next = keys[idx + 1];
            if (frame >= k.t && frame < next.t)
            {
                const span = max(0.0001f, next.t - k.t);
                const raw = clamp((frame - k.t) / span, 0f, 1f);
                const e = evalCubicEase(raw, k.ox, k.oy, k.ix, k.iy);
                const endArr = k.endVals.length ? k.endVals : next.startVals;
                const n = min(outBuf.length, min(k.startVals.length, endArr.length));
                foreach (i; 0 .. n)
                    outBuf[i] = k.startVals[i] + (endArr[i] - k.startVals[i]) * e;
                return n;
            }
        }
        return 0;
    }
}

private float evalCubicEase(float t, float x1, float y1, float x2, float y2) @safe @nogc pure nothrow
{
    if (t <= 0f) return 0f;
    if (t >= 1f) return 1f;
    // Newton-bisection solve for x(u) = t.
    float lo = 0f, hi = 1f, u = t;
    foreach (_; 0 .. 8)
    {
        const inv = 1f - u;
        const bx = 3f * inv * inv * u * x1 + 3f * inv * u * u * x2 + u * u * u;
        if (bx < t) lo = u; else hi = u;
        u = 0.5f * (lo + hi);
    }
    const inv = 1f - u;
    return 3f * inv * inv * u * y1 + 3f * inv * u * u * y2 + u * u * u;
}

enum LottieShapeKind : ubyte
{
    rect,
    ellipse,
    path,
}

struct LottieShapeItem
{
    LottieShapeKind kind = LottieShapeKind.path;
    LottieProp pos;
    LottieProp size;
    LottieProp roundness;
    LottieVec2[] vertices;
    LottieVec2[] inTangents;
    LottieVec2[] outTangents;
    bool closed;
}

struct LottieLayer
{
    string name;
    float inPoint = 0f;
    float outPoint = 60f;
    LottieProp anchor;
    LottieProp position;
    LottieProp scale;
    LottieProp rotation;
    LottieProp opacity;
    LottieShapeItem[] shapes;
    bool hasFill;
    LottieProp fillColor;
    LottieProp fillOpacity;
    bool hasStroke;
    LottieProp strokeColor;
    LottieProp strokeWidth;
    LottieProp strokeOpacity;
    bool hasTrim;
    LottieProp trimStart;
    LottieProp trimEnd;
}

struct LottieAnimation
{
    string name;
    float width = 24f;
    float height = 24f;
    float frameRate = 60f;
    float inPoint = 0f;
    float outPoint = 60f;
    LottieLayer[] layers;

    float durationFrames() const @safe @nogc pure nothrow
    {
        return max(1f, outPoint - inPoint);
    }

    float durationSeconds() const @safe @nogc pure nothrow
    {
        return durationFrames() / max(1f, frameRate);
    }

    bool valid() const @safe @nogc pure nothrow
    {
        return width > 0f && height > 0f && layers.length > 0;
    }
}

private float jsonFloat(const ref JSONValue v, float fallback = 0f) @trusted
{
    if (v.type == JSONType.float_) return cast(float) v.floating;
    if (v.type == JSONType.integer) return cast(float) v.integer;
    if (v.type == JSONType.uinteger) return cast(float) v.uinteger;
    return fallback;
}

private float[] jsonFloatArray(const ref JSONValue v) @trusted
{
    float[] res;
    if (v.type == JSONType.array)
    {
        foreach (ref item; v.array)
            res ~= jsonFloat(item);
    }
    else if (v.type == JSONType.float_ || v.type == JSONType.integer || v.type == JSONType.uinteger)
    {
        res ~= jsonFloat(v);
    }
    return res;
}

private LottieVec2[] jsonVec2Array(const ref JSONValue v) @trusted
{
    LottieVec2[] res;
    if (v.type != JSONType.array)
        return res;
    foreach (ref item; v.array)
    {
        auto pair = jsonFloatArray(item);
        if (pair.length >= 2)
            res ~= LottieVec2(pair[0], pair[1]);
        else
            res ~= LottieVec2(0f, 0f);
    }
    return res;
}

private void padTangents(ref LottieVec2[] tangents, size_t n) @safe pure nothrow
{
    while (tangents.length < n)
        tangents ~= LottieVec2(0f, 0f);
    if (tangents.length > n)
        tangents.length = n;
}

private bool nearlyZero(LottieVec2 v) @safe @nogc pure nothrow
{
    return abs(v.x) < 0.0001f && abs(v.y) < 0.0001f;
}

private float evalCubic(float p0, float p1, float p2, float p3, float t) @safe @nogc pure nothrow
{
    const float u = 1f - t;
    return u * u * u * p0 + 3f * u * u * t * p1 + 3f * u * t * t * p2 + t * t * t * p3;
}

/// Flatten a Lottie path (vertices + optional in/out tangents) into a polyline.
private LottieVec2[] flattenShapePath(const ref LottieShapeItem sh) @safe pure nothrow
{
    LottieVec2[] pts;
    if (sh.vertices.length == 0)
        return pts;
    pts ~= sh.vertices[0];
    const n = sh.vertices.length;
    const size_t segs = sh.closed ? n : (n > 0 ? n - 1 : 0);
    foreach (i; 0 .. segs)
    {
        const j = (i + 1) % n;
        const auto p0 = sh.vertices[i];
        const auto p3 = sh.vertices[j];
        const auto outT = i < sh.outTangents.length ? sh.outTangents[i] : LottieVec2(0f, 0f);
        const auto inT = j < sh.inTangents.length ? sh.inTangents[j] : LottieVec2(0f, 0f);
        if (nearlyZero(outT) && nearlyZero(inT))
        {
            pts ~= p3;
            continue;
        }
        const auto p1 = LottieVec2(p0.x + outT.x, p0.y + outT.y);
        const auto p2 = LottieVec2(p3.x + inT.x, p3.y + inT.y);
        enum int steps = 8;
        foreach (s; 1 .. steps + 1)
        {
            const float t = cast(float) s / steps;
            pts ~= LottieVec2(
                evalCubic(p0.x, p1.x, p2.x, p3.x, t),
                evalCubic(p0.y, p1.y, p2.y, p3.y, t)
            );
        }
    }
    return pts;
}

private LottieProp parseProp(const JSONValue* obj, float[] defaultStatic = null) @trusted
{
    LottieProp p;
    p.staticVals = defaultStatic;
    if (obj is null || obj.type != JSONType.object)
        return p;
    const isAnim = ("a" in *obj) !is null && jsonFloat((*obj)["a"]) > 0.5f;
    if (auto kv = "k" in *obj)
    {
        if (isAnim && kv.type == JSONType.array)
        {
            p.animated = true;
            foreach (ref kf; kv.array)
            {
                if (kf.type != JSONType.object)
                    continue;
                LottieKeyframe key;
                if (auto tv = "t" in kf) key.t = jsonFloat(*tv);
                if (auto sv = "s" in kf) key.startVals = jsonFloatArray(*sv);
                if (auto ev = "e" in kf) key.endVals = jsonFloatArray(*ev);
                if (auto ov = "o" in kf)
                {
                    if (ov.type == JSONType.object)
                    {
                        if (auto x = "x" in *ov) { auto arr = jsonFloatArray(*x); if (arr.length) key.ox = arr[0]; }
                        if (auto y = "y" in *ov) { auto arr = jsonFloatArray(*y); if (arr.length) key.oy = arr[0]; }
                    }
                }
                if (auto iv = "i" in kf)
                {
                    if (iv.type == JSONType.object)
                    {
                        if (auto x = "x" in *iv) { auto arr = jsonFloatArray(*x); if (arr.length) key.ix = arr[0]; }
                        if (auto y = "y" in *iv) { auto arr = jsonFloatArray(*y); if (arr.length) key.iy = arr[0]; }
                    }
                }
                p.keys ~= key;
            }
        }
        else
        {
            p.staticVals = jsonFloatArray(*kv);
        }
    }
    return p;
}

private void parseShapeItems(const ref JSONValue itemsVal, ref LottieLayer layer) @trusted
{
    if (itemsVal.type != JSONType.array)
        return;
    foreach (ref it; itemsVal.array)
    {
        if (it.type != JSONType.object)
            continue;
        auto tyPtr = "ty" in it;
        if (tyPtr is null || tyPtr.type != JSONType.string)
            continue;
        const ty = tyPtr.str;
        if (ty == "gr")
        {
            if (auto sub = "it" in it)
                parseShapeItems(*sub, layer);
        }
        else if (ty == "rc")
        {
            LottieShapeItem sh;
            sh.kind = LottieShapeKind.rect;
            sh.pos = parseProp("p" in it, [0f, 0f]);
            sh.size = parseProp("s" in it, [10f, 10f]);
            sh.roundness = parseProp("r" in it, [0f]);
            layer.shapes ~= sh;
        }
        else if (ty == "el")
        {
            LottieShapeItem sh;
            sh.kind = LottieShapeKind.ellipse;
            sh.pos = parseProp("p" in it, [0f, 0f]);
            sh.size = parseProp("s" in it, [10f, 10f]);
            layer.shapes ~= sh;
        }
        else if (ty == "sh")
        {
            LottieShapeItem sh;
            sh.kind = LottieShapeKind.path;
            if (auto ks = "ks" in it)
            {
                if (ks.type == JSONType.object)
                {
                    if (auto k = "k" in *ks)
                    {
                        if (k.type == JSONType.object)
                        {
                            if (auto c = "c" in *k)
                                sh.closed = c.type == JSONType.true_;
                            if (auto vs = "v" in *k)
                            {
                                if (vs.type == JSONType.array)
                                {
                                    foreach (ref pt; vs.array)
                                    {
                                        auto pair = jsonFloatArray(pt);
                                        if (pair.length >= 2)
                                            sh.vertices ~= LottieVec2(pair[0], pair[1]);
                                    }
                                }
                            }
                            if (auto inn = "i" in *k)
                                sh.inTangents = jsonVec2Array(*inn);
                            if (auto outn = "o" in *k)
                                sh.outTangents = jsonVec2Array(*outn);
                            padTangents(sh.inTangents, sh.vertices.length);
                            padTangents(sh.outTangents, sh.vertices.length);
                        }
                    }
                }
            }
            if (sh.vertices.length >= 2)
                layer.shapes ~= sh;
        }
        else if (ty == "fl")
        {
            layer.hasFill = true;
            layer.fillColor = parseProp("c" in it, [0.2f, 0.5f, 0.9f, 1f]);
            layer.fillOpacity = parseProp("o" in it, [100f]);
        }
        else if (ty == "st")
        {
            layer.hasStroke = true;
            layer.strokeColor = parseProp("c" in it, [0.2f, 0.5f, 0.9f, 1f]);
            layer.strokeWidth = parseProp("w" in it, [2f]);
            layer.strokeOpacity = parseProp("o" in it, [100f]);
        }
        else if (ty == "tm")
        {
            layer.hasTrim = true;
            layer.trimStart = parseProp("s" in it, [0f]);
            layer.trimEnd = parseProp("e" in it, [100f]);
        }
    }
}

/// Parse a Bodymovin/Lottie JSON string into a `LottieAnimation`.
LottieAnimation parseLottieJson(const(char)[] jsonText) @trusted
{
    LottieAnimation anim;
    try
    {
        auto root = parseJSON(jsonText);
        if (root.type != JSONType.object)
            return anim;
        if (auto nm = "nm" in root) if (nm.type == JSONType.string) anim.name = nm.str;
        if (auto w = "w" in root) anim.width = jsonFloat(*w, 24f);
        if (auto h = "h" in root) anim.height = jsonFloat(*h, 24f);
        if (auto fr = "fr" in root) anim.frameRate = jsonFloat(*fr, 60f);
        if (auto ip = "ip" in root) anim.inPoint = jsonFloat(*ip, 0f);
        if (auto op = "op" in root) anim.outPoint = jsonFloat(*op, 60f);
        if (auto layers = "layers" in root)
        {
            if (layers.type == JSONType.array)
            {
                foreach (ref lv; layers.array)
                {
                    if (lv.type != JSONType.object)
                        continue;
                    LottieLayer layer;
                    if (auto nm = "nm" in lv) if (nm.type == JSONType.string) layer.name = nm.str;
                    if (auto ip = "ip" in lv) layer.inPoint = jsonFloat(*ip, anim.inPoint);
                    if (auto op = "op" in lv) layer.outPoint = jsonFloat(*op, anim.outPoint);
                    if (auto ks = "ks" in lv)
                    {
                        if (ks.type == JSONType.object)
                        {
                            layer.anchor = parseProp("a" in *ks, [0f, 0f]);
                            layer.position = parseProp("p" in *ks, [anim.width * 0.5f, anim.height * 0.5f]);
                            layer.scale = parseProp("s" in *ks, [100f, 100f]);
                            layer.rotation = parseProp("r" in *ks, [0f]);
                            layer.opacity = parseProp("o" in *ks, [100f]);
                        }
                    }
                    else
                    {
                        layer.position.staticVals = [anim.width * 0.5f, anim.height * 0.5f];
                        layer.scale.staticVals = [100f, 100f];
                        layer.opacity.staticVals = [100f];
                    }
                    if (auto shapes = "shapes" in lv)
                        parseShapeItems(*shapes, layer);
                    if (layer.shapes.length)
                        anim.layers ~= layer;
                }
            }
        }
    }
    catch (Exception)
    {
        return LottieAnimation.init;
    }
    return anim;
}

private ColorRgba evalColorProp(const ref LottieProp p, float frame, float alphaMul,
    bool themeTint, ColorRgba tintCol) @safe @nogc pure nothrow
{
    const ubyte a = cast(ubyte) clamp(alphaMul * 255f + 0.5f, 0f, 255f);
    if (themeTint)
        return ColorRgba(tintCol.r, tintCol.g, tintCol.b, a);
    float[4] rgb = [0.2f, 0.5f, 0.9f, 1f];
    const n = p.evalInto(frame, rgb[]);
    if (n == 0)
        return ColorRgba(tintCol.r, tintCol.g, tintCol.b, a);
    return ColorRgba(
        cast(ubyte) clamp(rgb[0] * 255f + 0.5f, 0f, 255f),
        cast(ubyte) clamp(rgb[1] * 255f + 0.5f, 0f, 255f),
        cast(ubyte) clamp(rgb[2] * 255f + 0.5f, 0f, 255f),
        a
    );
}

/// Emit draw commands for `anim` at `progress01` (`0..1`) fitted inside `(x, y, w, h)`.
void emitLottieFrame(ref DisplayList list, const ref LottieAnimation anim, float progress01,
    float x, float y, float w, float h, bool themeTint = true, ColorRgba tintColor = ColorRgba(59, 130, 246, 255)) @safe nothrow
{
    if (!anim.valid || w <= 0f || h <= 0f)
        return;
    const float frame = anim.inPoint + clamp(progress01, 0f, 1f) * anim.durationFrames();
    const float s = min(w / anim.width, h / anim.height);
    const float ox = x + (w - anim.width * s) * 0.5f;
    const float oy = y + (h - anim.height * s) * 0.5f;

    foreach (ref layer; anim.layers)
    {
        if (frame < layer.inPoint || frame > layer.outPoint)
            continue;
        const auto pos = layer.position.evalVec2(frame, anim.width * 0.5f, anim.height * 0.5f);
        const auto anc = layer.anchor.evalVec2(frame, 0f, 0f);
        const auto scl = layer.scale.evalVec2(frame, 100f, 100f);
        const float rotRad = layer.rotation.evalScalar(frame, 0f) * (PI / 180.0f);
        const float layerOp = clamp(layer.opacity.evalScalar(frame, 100f) / 100f, 0f, 1f);
        if (layerOp <= 0.005f)
            continue;

        const float sx = (scl.x / 100f) * s;
        const float sy = (scl.y / 100f) * s;
        const float cr = cos(rotRad);
        const float sr = sin(rotRad);

        LottieVec2 xform(float lx, float ly) @safe @nogc pure nothrow
        {
            const float dx = (lx - anc.x) * sx;
            const float dy = (ly - anc.y) * sy;
            return LottieVec2(
                ox + pos.x * s + dx * cr - dy * sr,
                oy + pos.y * s + dx * sr + dy * cr
            );
        }

        const float tStart = layer.hasTrim ? clamp(layer.trimStart.evalScalar(frame, 0f) / 100f, 0f, 1f) : 0f;
        const float tEnd = layer.hasTrim ? clamp(layer.trimEnd.evalScalar(frame, 100f) / 100f, 0f, 1f) : 1f;

        foreach (ref sh; layer.shapes)
        {
            final switch (sh.kind)
            {
            case LottieShapeKind.ellipse:
                {
                    const auto c = sh.pos.evalVec2(frame, 0f, 0f);
                    const auto sz = sh.size.evalVec2(frame, 10f, 10f);
                    const auto center = xform(c.x, c.y);
                    const float rx = sz.x * 0.5f * sx;
                    if (layer.hasFill)
                    {
                        const fOp = layerOp * clamp(layer.fillOpacity.evalScalar(frame, 100f) / 100f, 0f, 1f);
                        list.fillCircle(center.x, center.y, max(0.5f, rx),
                            evalColorProp(layer.fillColor, frame, fOp, themeTint, tintColor));
                    }
                    if (layer.hasStroke)
                    {
                        const sOp = layerOp * clamp(layer.strokeOpacity.evalScalar(frame, 100f) / 100f, 0f, 1f);
                        const sw = max(0.75f, layer.strokeWidth.evalScalar(frame, 2f) * s);
                        list.strokeCircle(center.x, center.y, max(0.5f, rx), sw,
                            evalColorProp(layer.strokeColor, frame, sOp, themeTint, tintColor));
                    }
                }
                break;
            case LottieShapeKind.rect:
                {
                    const auto c = sh.pos.evalVec2(frame, 0f, 0f);
                    const auto sz = sh.size.evalVec2(frame, 10f, 10f);
                    const float hw = sz.x * 0.5f;
                    const float hh = sz.y * 0.5f;
                    auto p0 = xform(c.x - hw, c.y - hh);
                    auto p1 = xform(c.x + hw, c.y - hh);
                    auto p2 = xform(c.x + hw, c.y + hh);
                    auto p3 = xform(c.x - hw, c.y + hh);
                    list.pathBegin();
                    list.pathMoveTo(p0.x, p0.y);
                    list.pathLineTo(p1.x, p1.y);
                    list.pathLineTo(p2.x, p2.y);
                    list.pathLineTo(p3.x, p3.y);
                    list.pathClose();
                    if (layer.hasFill)
                    {
                        const fOp = layerOp * clamp(layer.fillOpacity.evalScalar(frame, 100f) / 100f, 0f, 1f);
                        list.pathFill(evalColorProp(layer.fillColor, frame, fOp, themeTint, tintColor));
                    }
                    if (layer.hasStroke)
                    {
                        const sOp = layerOp * clamp(layer.strokeOpacity.evalScalar(frame, 100f) / 100f, 0f, 1f);
                        const sw = max(0.75f, layer.strokeWidth.evalScalar(frame, 2f) * s);
                        list.pathStroke(sw, evalColorProp(layer.strokeColor, frame, sOp, themeTint, tintColor), true);
                    }
                }
                break;
            case LottieShapeKind.path:
                {
                    if (sh.vertices.length < 2)
                        break;
                    // Flatten Bezier tangents, then transform (closing loop if requested).
                    const auto localPts = flattenShapePath(sh);
                    if (localPts.length < 2)
                        break;
                    LottieVec2[] pts;
                    pts.reserve(localPts.length + (sh.closed ? 1 : 0));
                    foreach (ref v; localPts)
                        pts ~= xform(v.x, v.y);
                    if (sh.closed)
                    {
                        const dx = pts[$ - 1].x - pts[0].x;
                        const dy = pts[$ - 1].y - pts[0].y;
                        if (dx * dx + dy * dy > 0.0001f)
                            pts ~= pts[0];
                    }

                    // Compute cumulative lengths for accurate Trim Paths (`tm`).
                    float totalLen = 0f;
                    float[] cum;
                    cum.length = pts.length;
                    cum[0] = 0f;
                    foreach (i; 1 .. pts.length)
                    {
                        const dx = pts[i].x - pts[i - 1].x;
                        const dy = pts[i].y - pts[i - 1].y;
                        totalLen += sqrt(dx * dx + dy * dy);
                        cum[i] = totalLen;
                    }
                    if (totalLen <= 0.001f || tEnd <= tStart + 0.001f)
                        break;

                    const float loD = tStart * totalLen;
                    const float hiD = tEnd * totalLen;
                    list.pathBegin();
                    bool started = false;
                    foreach (i; 1 .. pts.length)
                    {
                        const float aD = cum[i - 1];
                        const float bD = cum[i];
                        if (bD < loD || aD > hiD || bD <= aD)
                            continue;
                        const float segT0 = clamp((loD - aD) / (bD - aD), 0f, 1f);
                        const float segT1 = clamp((hiD - aD) / (bD - aD), 0f, 1f);
                        const float x0 = pts[i - 1].x + (pts[i].x - pts[i - 1].x) * segT0;
                        const float y0 = pts[i - 1].y + (pts[i].y - pts[i - 1].y) * segT0;
                        const float x1 = pts[i - 1].x + (pts[i].x - pts[i - 1].x) * segT1;
                        const float y1 = pts[i - 1].y + (pts[i].y - pts[i - 1].y) * segT1;
                        if (!started)
                        {
                            list.pathMoveTo(x0, y0);
                            started = true;
                        }
                        list.pathLineTo(x1, y1);
                    }
                    if (!started)
                        break;
                    if (sh.closed && tStart <= 0.001f && tEnd >= 0.999f)
                        list.pathClose();
                    if (layer.hasFill && sh.closed)
                    {
                        const fOp = layerOp * clamp(layer.fillOpacity.evalScalar(frame, 100f) / 100f, 0f, 1f);
                        list.pathFill(evalColorProp(layer.fillColor, frame, fOp, themeTint, tintColor));
                    }
                    if (layer.hasStroke)
                    {
                        const sOp = layerOp * clamp(layer.strokeOpacity.evalScalar(frame, 100f) / 100f, 0f, 1f);
                        const sw = max(0.75f, layer.strokeWidth.evalScalar(frame, 2f) * s);
                        list.pathStroke(sw, evalColorProp(layer.strokeColor, frame, sOp, themeTint, tintColor), true);
                    }
                }
                break;
            }
        }
    }
}

/// Interactive/looping Lottie vector widget sized to `size x size`.
Widget LottieIcon(const(LottieAnimation)* anim, float size = 24f,
    float progress01 = 0f, bool loop = false, bool themeTint = true,
    const AnimationRegistry* anims = null) @trusted
{
    auto w = Container().width(size).height(size);
    if (anim is null || !anim.valid)
        return w;
    const bool effLoop = loop && (anims is null || !anims.reducedMotion);
    if (effLoop)
        w = hintLiveAnimation(w);
    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @safe
    {
        const float p = effLoop ? AnimationRegistry.shimmerPhase(max(300f, anim.durationSeconds() * 1000f)) : progress01;
        emitLottieFrame(list, *anim, p, x, y, bw, bh, themeTint, tokens.colors.focusRing);
    });
}

// ---- Built-in sample Lottie JSON assets --------------------------------

enum string lottieCheckmarkJson = `{
  "nm": "checkmark",
  "w": 24, "h": 24, "fr": 60, "ip": 0, "op": 45,
  "layers": [
    {
      "nm": "ring",
      "ks": { "p": { "a": 0, "k": [12, 12] }, "s": { "a": 1, "k": [ { "t": 0, "s": [72, 72], "e": [100, 100] }, { "t": 24, "s": [100, 100] } ] }, "o": { "a": 0, "k": 100 } },
      "shapes": [
        { "ty": "el", "p": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [19, 19] } },
        { "ty": "st", "c": { "a": 0, "k": [0.13, 0.77, 0.37, 1] }, "w": { "a": 0, "k": 1.8 }, "o": { "a": 0, "k": 100 } }
      ]
    },
    {
      "nm": "check",
      "ks": { "p": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [100, 100] }, "o": { "a": 0, "k": 100 } },
      "shapes": [
        { "ty": "sh", "ks": { "k": { "c": false, "v": [[7.5, 12.2], [10.6, 15.3], [16.8, 9.0]] } } },
        { "ty": "st", "c": { "a": 0, "k": [0.13, 0.77, 0.37, 1] }, "w": { "a": 0, "k": 2.2 }, "o": { "a": 0, "k": 100 } },
        { "ty": "tm", "s": { "a": 0, "k": 0 }, "e": { "a": 1, "k": [ { "t": 4, "s": [0], "e": [100] }, { "t": 34, "s": [100] } ] } }
      ]
    }
  ]
}`;

enum string lottieGearJson = `{
  "nm": "gear",
  "w": 24, "h": 24, "fr": 60, "ip": 0, "op": 120,
  "layers": [
    {
      "nm": "cog",
      "ks": { "p": { "a": 0, "k": [12, 12] }, "r": { "a": 1, "k": [ { "t": 0, "s": [0], "e": [360], "o": {"x":[0],"y":[0]}, "i": {"x":[1],"y":[1]} }, { "t": 120, "s": [360] } ] }, "s": { "a": 0, "k": [100, 100] }, "o": { "a": 0, "k": 100 } },
      "shapes": [
        { "ty": "sh", "ks": { "k": { "c": true, "v": [[-2.329, -7.864], [0.0, -9.983], [2.33, -7.864], [3.491, -6.043], [5.649, -5.949], [8.643, -4.989], [7.979, -1.916], [6.983, -0.001], [7.979, 1.915], [8.643, 4.988], [5.649, 5.948], [3.491, 6.042], [2.33, 7.863], [0.001, 9.982], [-2.329, 7.863], [-3.491, 6.042], [-5.649, 5.948], [-8.643, 4.988], [-7.979, 1.915], [-6.983, -0.001], [-7.979, -1.916], [-8.641, -4.987], [-5.65, -5.949], [-3.492, -6.043]], "i": [[-0.067, 0.76], [-1.207, 0.0], [-0.114, -1.201], [-0.661, -0.381], [-0.692, 0.322], [-0.602, -1.042], [0.979, -0.701], [0.0, -0.763], [-0.624, -0.438], [0.602, -1.042], [1.096, 0.498], [0.661, -0.381], [0.067, -0.76], [1.207, 0.0], [0.114, 1.201], [0.661, 0.381], [0.692, -0.323], [0.602, 1.042], [-0.979, 0.701], [0.0, 0.763], [0.624, 0.438], [-0.602, 1.042], [-1.096, -0.496], [-0.661, 0.381]], "o": [[0.114, -1.201], [1.207, 0.0], [0.067, 0.76], [0.661, 0.381], [1.096, -0.498], [0.602, 1.042], [-0.624, 0.438], [0.0, 0.763], [0.979, 0.701], [-0.602, 1.042], [-0.692, -0.322], [-0.661, 0.381], [-0.114, 1.201], [-1.207, 0.0], [-0.067, -0.76], [-0.661, -0.381], [-1.096, 0.498], [-0.602, -1.042], [0.624, -0.438], [0.0, -0.763], [-0.977, -0.701], [0.602, -1.042], [0.692, 0.322], [0.661, -0.381]] } } },
        { "ty": "el", "p": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [6, 6] } },
        { "ty": "st", "c": { "a": 0, "k": [0.23, 0.51, 0.96, 1] }, "w": { "a": 0, "k": 1.8 }, "o": { "a": 0, "k": 100 } }
      ]
    }
  ]
}`;

enum string lottieBellJson = `{
  "nm": "bell",
  "w": 24, "h": 24, "fr": 60, "ip": 0, "op": 60,
  "layers": [
    {
      "nm": "bellBody",
      "ks": {
        "a": { "a": 0, "k": [12, 5] },
        "p": { "a": 0, "k": [12, 5] },
        "r": { "a": 1, "k": [
          { "t": 0, "s": [0], "e": [-18] },
          { "t": 10, "s": [-18], "e": [16] },
          { "t": 22, "s": [16], "e": [-10] },
          { "t": 34, "s": [-10], "e": [5] },
          { "t": 46, "s": [5], "e": [0] },
          { "t": 60, "s": [0] }
        ] },
        "s": { "a": 0, "k": [100, 100] },
        "o": { "a": 0, "k": 100 }
      },
      "shapes": [
        { "ty": "sh", "ks": { "k": { "c": true, "v": [[12, 5], [16.5, 8], [17.5, 14.5], [19, 16.5], [5, 16.5], [6.5, 14.5], [7.5, 8]] } } },
        { "ty": "st", "c": { "a": 0, "k": [0.95, 0.62, 0.04, 1] }, "w": { "a": 0, "k": 1.8 }, "o": { "a": 0, "k": 100 } }
      ]
    }
  ]
}`;

unittest
{
    auto anim = parseLottieJson(lottieCheckmarkJson);
    assert(anim.valid);
    assert(anim.layers.length == 2);
    DisplayList list;
    emitLottieFrame(list, anim, 0.0f, 0, 0, 24, 24, false);
    const startCount = list.cmds.length;
    list.clear();
    emitLottieFrame(list, anim, 1.0f, 0, 0, 24, 24, true, ColorRgba.rgb(59, 130, 246));
    assert(list.cmds.length >= startCount);

    auto gear = parseLottieJson(lottieGearJson);
    assert(gear.valid && gear.durationFrames() >= 100f);
    assert(gear.layers.length == 1);
    bool gearHasPath = false;
    bool gearHasRect = false;
    foreach (ref sh; gear.layers[0].shapes)
    {
        if (sh.kind == LottieShapeKind.rect)
            gearHasRect = true;
        if (sh.kind == LottieShapeKind.path)
        {
            gearHasPath = true;
            assert(sh.closed);
            assert(sh.vertices.length >= 20);
            assert(sh.inTangents.length == sh.vertices.length);
            assert(sh.outTangents.length == sh.vertices.length);
            const flat = flattenShapePath(sh);
            assert(flat.length > sh.vertices.length);
        }
    }
    assert(gearHasPath);
    assert(!gearHasRect);
    DisplayList gearList;
    emitLottieFrame(gearList, gear, 0.0f, 0, 0, 40, 40, true);
    assert(gearList.cmds.length > 8);
    auto bell = parseLottieJson(lottieBellJson);
    assert(bell.valid);
}
