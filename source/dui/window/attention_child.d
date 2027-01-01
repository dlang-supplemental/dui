/// Parent dim overlay and focus-aware shadow overlay for attention child windows.
///
/// Opening a child that should grab attention, such as What's new, dims the
/// parent with a darkening overlay so the child stands out. Clicking the parent
/// restores it even if the child is still open, as long as no attention child
/// is focused. The restored parent paints an in-app shadow overlay instead of
/// relying on expensive window-shadow compositing.
module dui.window.attention_child;

private bool gDimOverlay;
private bool gShadowOverlay;

/// True when the parent should paint a darkening overlay under the attention child.
bool attentionParentDimOverlay() @safe @nogc nothrow
{
    return gDimOverlay;
}

/// True when the parent should paint its in-app shadow overlay.
bool attentionParentShadowOverlay() @safe @nogc nothrow
{
    return gShadowOverlay;
}

version (unittest)
{
    void setAttentionParentOverlaysForTest(bool dim, bool shadow) @safe @nogc nothrow
    {
        gDimOverlay = dim;
        gShadowOverlay = shadow;
    }
}

version (Windows)
{
    import core.sys.windows.windows;

    pragma(lib, "user32");

    private enum int GWLP_WNDPROC_ = -4;
    private enum UINT WM_NCLBUTTONDOWN_ = 0x00A1;

    private alias WndProcFn = extern (Windows) LRESULT function(HWND, UINT, WPARAM, LPARAM) nothrow;

    private extern (Windows) nothrow @nogc
    {
        HWND GetForegroundWindow();
        BOOL IsWindow(HWND);
        LONG_PTR GetWindowLongPtrW(HWND, int);
        LONG_PTR SetWindowLongPtrW(HWND, int, LONG_PTR);
        LRESULT CallWindowProcW(WndProcFn, HWND, UINT, WPARAM, LPARAM);
    }

    private HWND gParent;
    private HWND gChild;
    private WndProcFn gPrevParentProc;

    /// Dim the parent while `child` is the attention window.
    void beginAttentionChild(void* parentHwnd, void* childHwnd) @trusted nothrow
    {
        endAttentionChild();
        auto parent = cast(HWND) parentHwnd;
        auto child = cast(HWND) childHwnd;
        if (parent is null || child is null || !IsWindow(parent) || !IsWindow(child))
            return;
        gParent = parent;
        gChild = child;
        subclassParent(parent);
        applyChildFocused();
    }

    /// Restore the parent after the attention child closes.
    void endAttentionChild() @trusted nothrow
    {
        gDimOverlay = false;
        gShadowOverlay = false;
        invalidateParent();
        unsubclassParent();
        gParent = null;
        gChild = null;
    }

    /// Child gained or lost focus.
    void noteAttentionChildActivate(void* childHwnd, bool active) @trusted nothrow
    {
        if (gChild is null || cast(HWND) childHwnd !is gChild)
            return;
        if (active)
            applyChildFocused();
        else
            applyParentFocused();
    }

    private void applyChildFocused() @trusted nothrow
    {
        gDimOverlay = true;
        gShadowOverlay = false;
        invalidateParent();
    }

    private void applyParentFocused() @trusted nothrow
    {
        if (gParent is null)
            return;
        gDimOverlay = false;
        gShadowOverlay = gChild !is null && IsWindow(gChild);
        invalidateParent();
    }

    private void invalidateParent() @trusted nothrow
    {
        if (gParent !is null && IsWindow(gParent))
        {
            InvalidateRect(gParent, null, FALSE);
            UpdateWindow(gParent);
        }
    }

    private void subclassParent(HWND parent) @trusted nothrow
    {
        if (gPrevParentProc !is null)
            return;
        gPrevParentProc = cast(WndProcFn) GetWindowLongPtrW(parent, GWLP_WNDPROC_);
        if (gPrevParentProc !is null)
            SetWindowLongPtrW(parent, GWLP_WNDPROC_, cast(LONG_PTR) &attentionParentProc);
    }

    private void unsubclassParent() @trusted nothrow
    {
        if (gParent !is null && gPrevParentProc !is null && IsWindow(gParent))
            SetWindowLongPtrW(gParent, GWLP_WNDPROC_, cast(LONG_PTR) gPrevParentProc);
        gPrevParentProc = null;
    }

    private extern (Windows) LRESULT attentionParentProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        try
        {
            if (hwnd is gParent)
            {
                if (msg == WM_ACTIVATE && wp != WA_INACTIVE)
                    applyParentFocused();
                else if (msg == WM_LBUTTONDOWN || msg == WM_NCLBUTTONDOWN_)
                    applyParentFocused();
            }
        }
        catch (Exception)
        {
        }
        if (gPrevParentProc !is null)
            return CallWindowProcW(gPrevParentProc, hwnd, msg, wp, lp);
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
}
else
{
    void beginAttentionChild(void* parentHwnd, void* childHwnd) @safe nothrow
    {
    }

    void endAttentionChild() @safe nothrow
    {
        gDimOverlay = false;
        gShadowOverlay = false;
    }

    void noteAttentionChildActivate(void* childHwnd, bool active) @safe nothrow
    {
    }
}
