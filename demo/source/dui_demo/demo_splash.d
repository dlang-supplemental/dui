/// DUI Demo's custom launch splash overlay built on top of `dui.window.launch_splash`.
/// Demonstrates how little boilerplate an app needs to customize the reusable puzzle-piece
/// metallic splash with its own brand emblem, edition tag, and version badge.
module dui_demo.demo_splash;

import dew.display_list : ColorRgba;
import dew.raster : fillCircleRaster, fillRectRaster, fillRoundedRectRaster, PixelSurface,
    RasterPath, strokeLineRaster, strokeRoundedRectRaster;
import dui : duiVersion;
import dui.window.launch_splash : LaunchSplashConfig, SplashFinish, SplashShape;
import std.functional : toDelegate;
import std.math : cos, sin, PI;

/// Draw DUI Demo's modular-D brand emblem (matching `demo/assets/icons/dui-demo-glyph.svg`)
/// inside the launch splash artwork slot.
void drawDuiDemoSplashArtwork(ref PixelSurface surf, float cx, float cy, float size, float timeSec) @trusted nothrow
{
    const float s = size / 64.0f;
    const float ox = cx - 32.0f * s - 1.15f * s;
    const float oy = cy - 32.0f * s - 1.65f * s;
    const float pulse = 0.5f + 0.5f * sin(timeSec * 2.3f);

    // Subtle soft glow behind the active crimson builder block
    fillCircleRaster(surf, ox + 42.0f * s, oy + 44.0f * s, 21.0f * s, 198, 66, 56, cast(ubyte)(34 + 22 * pulse));

    // 1. Left structural UI spine (Slate)
    fillRoundedRectRaster(surf, ox + 8.5f * s, oy + 9.5f * s, 15.5f * s, 45.0f * s, 4.2f * s, 48, 58, 76, 255);
    fillRoundedRectRaster(surf, ox + 8.5f * s, oy + 9.5f * s, 15.5f * s, 18.0f * s, 4.2f * s, 120, 140, 175, 42);
    strokeRoundedRectRaster(surf, ox + 8.9f * s, oy + 9.9f * s, 14.7f * s, 44.2f * s, 3.8f * s, max1(0.9f * s), 130, 148, 178, 130);

    // Helper to approximate the quarter-arc panel path matching dui-demo-glyph.svg
    enum int arcSteps = 12;

    // 2. Top-right arched UI component panel (Ivory)
    RasterPath topPanel;
    topPanel.begin();
    topPanel.moveTo(ox + 29.5f * s, oy + 27.35f * s);
    topPanel.lineTo(ox + 29.5f * s, oy + 11.9f * s);
    topPanel.quadTo(ox + 29.5f * s, oy + 9.5f * s, ox + 32.0f * s, oy + 9.5f * s);
    foreach (i; 1 .. arcSteps + 1)
    {
        const float a = -cast(float) PI * 0.5f + (cast(float) PI * 0.44f) * (cast(float) i / arcSteps);
        const float px = 32.0f + 22.5f * cos(a);
        const float py = 32.0f + 22.5f * sin(a);
        topPanel.lineTo(ox + px * s, oy + py * s);
    }
    topPanel.quadTo(ox + 54.0f * s, oy + 29.75f * s, ox + 51.6f * s, oy + 29.75f * s);
    topPanel.lineTo(ox + 31.9f * s, oy + 29.75f * s);
    topPanel.quadTo(ox + 29.5f * s, oy + 29.75f * s, ox + 29.5f * s, oy + 27.35f * s);
    topPanel.close();
    topPanel.fill(surf, 240, 244, 249, 255);
    topPanel.stroke(surf, max1(0.85f * s), 42, 50, 66, 110);

    // 3. Active selection bounding frame around bottom-right builder block
    strokeRoundedRectRaster(surf, ox + 27.7f * s, oy + 32.45f * s, 28.6f * s, 23.85f * s, 1.2f * s,
        max1(1.05f * s), 210, 75, 66, cast(ubyte)(190 + 55 * pulse));

    // 4. Bottom-right active snap-in builder block (D-lang Crimson)
    RasterPath botPanel;
    botPanel.begin();
    botPanel.moveTo(ox + 29.5f * s, oy + 36.65f * s);
    botPanel.quadTo(ox + 29.5f * s, oy + 34.25f * s, ox + 31.9f * s, oy + 34.25f * s);
    botPanel.lineTo(ox + 51.6f * s, oy + 34.25f * s);
    botPanel.quadTo(ox + 54.0f * s, oy + 34.25f * s, ox + 54.01f * s, oy + 36.65f * s);
    foreach (i; 1 .. arcSteps + 1)
    {
        const float a = (cast(float) PI * 0.06f) + (cast(float) PI * 0.44f) * (cast(float) i / arcSteps);
        const float px = 32.0f + 22.5f * cos(a);
        const float py = 32.0f + 22.5f * sin(a);
        botPanel.lineTo(ox + px * s, oy + py * s);
    }
    botPanel.quadTo(ox + 29.5f * s, oy + 54.5f * s, ox + 29.5f * s, oy + 52.1f * s);
    botPanel.close();
    botPanel.fill(surf, 188, 58, 50, 255);
    botPanel.stroke(surf, max1(0.95f * s), 255, 224, 220, cast(ubyte)(130 + 60 * pulse));

    // 5. Crisp corner selection handles centered on the bounding frame
    static immutable float[2][4] handles = [
        [26.2f, 30.95f],
        [54.8f, 30.95f],
        [26.2f, 54.80f],
        [54.8f, 54.80f],
    ];
    foreach (h; handles)
    {
        fillRoundedRectRaster(surf, ox + h[0] * s, oy + h[1] * s, 3.0f * s, 3.0f * s, 0.65f * s, 248, 249, 251, 255);
        strokeRoundedRectRaster(surf, ox + h[0] * s, oy + h[1] * s, 3.0f * s, 3.0f * s, 0.65f * s, max1(0.9f * s), 140, 40, 34, 255);
    }
}

private float max1(float v) @safe @nogc pure nothrow
{
    return v < 1.0f ? 1.0f : v;
}

/// Build DUI Demo's customized launch splash configuration on top of DUI's generic overlay engine.
LaunchSplashConfig makeDuiDemoSplashConfig(bool dark = true) @safe nothrow
{
    LaunchSplashConfig cfg;
    cfg.appName = "DUI Demo";
    cfg.versionText = "v" ~ duiVersion;
    cfg.editionTag = "Pure Stock Component Showcase";
    cfg.statusText = "Initializing workspace…";
    cfg.shape = SplashShape.puzzleTile;
    cfg.finish = dark ? SplashFinish.moltenCrimson : SplashFinish.liquidTitanium;
    cfg.accent = ColorRgba.rgb(0xD2, 0x4B, 0x42);
    cfg.width = 360;
    cfg.height = 360;
    cfg.progress = -1.0f;
    cfg.animated = true;
    cfg.customArtwork = toDelegate(&drawDuiDemoSplashArtwork);
    cfg.maxLifetimeMs = 10000;
    cfg.fadeOutMs = 240;
    return cfg;
}
