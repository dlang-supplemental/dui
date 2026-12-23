/**
 * Detachable Panel & Hot-Loaded Warm Window Cache pattern.
 *
 * Reused across Settings windows and embedded Virtual Terminals:
 * - Supports instant hot-loading by pre-warming a hidden companion window
 *   (`WarmWindowState.warmHidden`) so opening it takes <5ms instead of
 *   cold-initializing a GPU/window host on click.
 * - Supports toggling between `docked` (inside the parent window) and
 *   `detached` (context-linked standalone window independent of the parent's
 *   re-renders).
 */
module dui.window.detachable;

import dew;
import dui.controls.button : VectorIconButton;
import dui.icons_lucide : lucideExternalLink;
import dui.theme : ButtonVariant;
import dui.theme_paint : SurfaceRole;

/// Current attachment state of a detachable Settings or Terminal panel.
enum PanelAttachment : ubyte
{
    docked,
    detached,
}

/// Warm-cache lifecycle for hot-loading secondary windows (e.g. Settings).
enum WarmWindowState : ubyte
{
    cold,
    warming,
    warmHidden,
    visible,
}

/// Reusable policy defaults for hot-loaded companion windows.
struct WarmWindowPolicy
{
    bool keepAliveOnClose = true;       /// Hide instead of DestroyWindow so re-open is instant
    bool prewarmAfterParentShow = true; /// Pre-create hidden host once parent is visible
    bool preferFastCpuBackend = true;   /// Avoid cold GPU device spin-up on utility windows
}

/// Coordinates Dock ↔ Detach transitions and warm hidden window lifecycle.
final class DetachablePanelController
{
    PanelAttachment attachment = PanelAttachment.docked;
    WarmWindowState warmState = WarmWindowState.cold;
    WarmWindowPolicy policy;

    void delegate() @trusted onWarmInit;
    void delegate() @trusted onShowFast;
    void delegate() @trusted onHideKeepWarm;
    void delegate() @trusted onDetach;
    void delegate() @trusted onReattach;

    this(WarmWindowPolicy policy = WarmWindowPolicy.init) @safe nothrow
    {
        this.policy = policy;
    }

    /// Pre-warm the hidden secondary window so the first user click is instantaneous.
    void prewarm() @trusted
    {
        if (warmState != WarmWindowState.cold)
            return;
        warmState = WarmWindowState.warming;
        if (onWarmInit !is null)
            onWarmInit();
        warmState = WarmWindowState.warmHidden;
    }

    /// Show the window immediately, pre-warming first only if still cold.
    void show() @trusted
    {
        if (warmState == WarmWindowState.cold)
            prewarm();
        warmState = WarmWindowState.visible;
        if (onShowFast !is null)
            onShowFast();
    }

    /// Close handler: keep the window warm/hidden when `keepAliveOnClose` is enabled.
    void close() @trusted
    {
        if (policy.keepAliveOnClose)
        {
            warmState = WarmWindowState.warmHidden;
            if (onHideKeepWarm !is null)
                onHideKeepWarm();
        }
        else
        {
            warmState = WarmWindowState.cold;
        }
    }

    /// Toggle between docked (in-window) and detached (standalone window).
    void toggleAttachment() @trusted
    {
        if (attachment == PanelAttachment.docked)
        {
            attachment = PanelAttachment.detached;
            if (onDetach !is null)
                onDetach();
            show();
        }
        else
        {
            attachment = PanelAttachment.docked;
            close();
            if (onReattach !is null)
                onReattach();
        }
    }
}

/// Compact header button to detach or reattach a panel.
Widget DetachToggleButton(PanelAttachment mode, ClickHandler onToggle) @trusted
{
    const label = mode == PanelAttachment.docked ? "Detach to window" : "Dock back into window";
    return VectorIconButton(lucideExternalLink(), onToggle, ButtonVariant.plain, false, 28, 15,
        SurfaceRole.listRow, label);
}

unittest
{
    int warmCount, showCount, hideCount, detachCount, reattachCount;
    auto ctrl = new DetachablePanelController();
    ctrl.onWarmInit = () @trusted { warmCount++; };
    ctrl.onShowFast = () @trusted { showCount++; };
    ctrl.onHideKeepWarm = () @trusted { hideCount++; };
    ctrl.onDetach = () @trusted { detachCount++; };
    ctrl.onReattach = () @trusted { reattachCount++; };

    // Prewarm once -> hot show -> hide keeps warm -> second show skips cold init.
    ctrl.prewarm();
    assert(ctrl.warmState == WarmWindowState.warmHidden);
    assert(warmCount == 1);

    ctrl.show();
    assert(ctrl.warmState == WarmWindowState.visible);
    assert(showCount == 1);

    ctrl.close();
    assert(ctrl.warmState == WarmWindowState.warmHidden);
    assert(hideCount == 1);

    ctrl.show();
    assert(warmCount == 1);
    assert(showCount == 2);

    // Detach / reattach toggle
    ctrl.toggleAttachment();
    assert(ctrl.attachment == PanelAttachment.detached && detachCount == 1);
    ctrl.toggleAttachment();
    assert(ctrl.attachment == PanelAttachment.docked && reattachCount == 1);
}
