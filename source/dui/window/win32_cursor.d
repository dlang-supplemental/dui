/// Map DUI hover cursor shapes onto the Win32 client-area cursor.
/// Hosts that skip `WM_SETCURSOR` leave the window class arrow in place even
/// when a `NavRow`, button, or other clickable control requested a pointer.
module dui.window.win32_cursor;

import dew : CursorShape;
import dui.app : DuiApp;

version (Windows)
{
    import core.sys.windows.windows;

    pragma(lib, "user32");

    private enum LPCWSTR IDC_SIZEALL_ = cast(LPCWSTR) 32646;

    /// Win32 cursor resource for a DUI `CursorShape`.
    LPCWSTR win32CursorResource(CursorShape shape) @trusted nothrow @nogc
    {
        final switch (shape)
        {
        case CursorShape.Default:
            return IDC_ARROW;
        case CursorShape.IBeam:
            return IDC_IBEAM;
        case CursorShape.Pointer:
        case CursorShape.Grab:
        case CursorShape.Grabbing:
            return IDC_HAND;
        case CursorShape.ResizeEW:
            return IDC_SIZEWE;
        case CursorShape.ResizeNS:
        case CursorShape.ScrollNS:
        case CursorShape.ScrollN:
        case CursorShape.ScrollS:
            return IDC_SIZENS;
        case CursorShape.ScrollAll:
            return IDC_SIZEALL_;
        }
    }

    /// Apply the hovered DUI cursor for the current pointer position.
    /// `scale` is the host's logical-to-physical scale (DPI × zoom).
    bool applyDuiWin32HoverCursor(HWND hwnd, DuiApp* app, float scale) @trusted
    {
        if (hwnd is null || app is null)
            return false;
        if (scale <= 0f)
            scale = 1f;
        POINT pt;
        GetCursorPos(&pt);
        ScreenToClient(hwnd, &pt);
        const shape = app.hoveredCursor(pt.x / scale, pt.y / scale);
        SetCursor(LoadCursorW(null, win32CursorResource(shape)));
        return true;
    }
}

version (Windows) unittest
{
    assert(win32CursorResource(CursorShape.Pointer) == IDC_HAND);
    assert(win32CursorResource(CursorShape.Default) == IDC_ARROW);
    assert(win32CursorResource(CursorShape.IBeam) == IDC_IBEAM);
}
