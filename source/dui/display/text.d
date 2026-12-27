/// Leaf typographic and icon display widgets (`Label`, `VectorIcon`, `PageHeader`, `KeyValueRow`).
module dui.display.text;

import dew;
import dui.anim : AnimationRegistry, IconMotionFrame, IconMotionKind;
import dui.theme;
import dui.theme_paint;

/// Styled text label using `LabelStyle` tokens.
Widget Label(const(char)[] text, LabelStyle style = LabelStyle.body) @safe
{
    float size = 13;
    bool isBold = false;
    float mt = 0f;
    float mb = 0f;
    final switch (style)
    {
    case LabelStyle.largeTitle:
        size = 26;
        isBold = true;
        mt = 6f;
        mb = 4f;
        break;
    case LabelStyle.title1:
        size = 22;
        isBold = true;
        mt = 6f;
        mb = 4f;
        break;
    case LabelStyle.title2:
        size = 18;
        isBold = true;
        mt = 6f;
        mb = 4f;
        break;
    case LabelStyle.title3:
        size = 16;
        isBold = true;
        mt = 4f;
        mb = 2f;
        break;
    case LabelStyle.headline:
        size = 13;
        isBold = true;
        mt = 4f;
        mb = 2f;
        break;
    case LabelStyle.body:
        size = 13;
        mt = 2f;
        mb = 2f;
        break;
    case LabelStyle.secondary:
        size = 12;
        mt = 2f;
        mb = 2f;
        break;
    case LabelStyle.tertiary:
        size = 11;
        break;
    case LabelStyle.caption:
        size = 10;
        break;
    }
    return hintLabel(Text(text).fontSize(size).bold(isBold).marginTop(mt).marginBottom(mb), style);
}

/// Inline vector icon widget (`dew.icon.IconGlyph`).
Widget VectorIcon(const(IconGlyph)* glyph, float size = 16, SurfaceRole role = SurfaceRole.none) @safe
{
    auto ic = Icon(glyph, size).width(size).height(size);
    return role == SurfaceRole.none ? ic : hintSurface(ic, role);
}

/// Vector icon widget driven by a reusable `IconMotionKind` preset from `AnimationRegistry`.
Widget AnimatedVectorIcon(const(IconGlyph)* glyph, IconMotionKind motion,
    const AnimationRegistry* anims, string motionKey, float size = 16,
    SurfaceRole role = SurfaceRole.none) @trusted
{
    auto ic = VectorIcon(glyph, size, role);
    if (motion == IconMotionKind.none || anims is null || !motionKey.length)
        return ic;
    const IconMotionFrame f = anims.sampleIconMotion(motionKey, motion);
    if (f.scaleX != 1f || f.scaleY != 1f || f.translateX != 0f || f.translateY != 0f || f.rotateRad != 0f)
        ic = ic.transform(Transform2D.composeTR(f.translateX, f.translateY, f.rotateRad, f.scaleX, f.scaleY));
    if (f.opacity < 0.999f)
        ic = ic.opacity(f.opacity);
    if (motion == IconMotionKind.spinContinuous && !anims.reducedMotion)
        ic = hintLiveAnimation(ic);
    return ic;
}


/// Page title with optional muted lede subtitle.
Widget PageHeader(const(char)[] title, const(char)[] lede = null) @safe
{
    if (!lede.length)
        return Label(title, LabelStyle.title1);
    return VStack(
        Label(title, LabelStyle.title1),
        Label(lede, LabelStyle.secondary).wrap(true).width(Length.percent(100))
    ).spacing(4).alignItems(AlignItems.Stretch).width(Length.percent(100));
}

/// Horizontal `key: value` metadata row.
Widget KeyValueRow(const(char)[] key, const(char)[] value) @safe
{
    return HStack(
        Label(key, LabelStyle.headline),
        Label(value.length ? value : "—", LabelStyle.body)
    ).spacing(8).alignItems(AlignItems.Center);
}
