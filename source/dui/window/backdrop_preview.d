/// Lightweight standalone preview window showcasing a single `BackdropMaterial` live on Windows.
module dui.window.backdrop_preview;

import dui.theme : ThemeMode;
import dui.window.backdrop : BackdropMaterial, GlassLookParams;

version (Windows)
{
    import core.sys.windows.windows;
    import dew;
    import dui.app : DuiApp;
    import dui.controls.button : StyledButton;
    import dui.display.badge : Badge, BadgeVariant;
    import dui.display.text : Label, PageHeader;
    import dui.layout.chrome : HelperWindowChrome;
    import dui.layout.stack : Card, Col, Row;
    import dui.theme : ButtonVariant, LabelStyle, Theme;
    import dui.theme_paint : SurfaceRole, hintSurface;
    import dui.window.backdrop : backdropMaterialDescription, backdropMaterialLabel,
        detectHostBackdropCapabilities, isTranslucentBackdrop, resolveBackdropTokens, resolveEffectiveBackdrop;
    import dui.window.frame_chrome : HelperWindowPopupStyle, applyWindowBackdrop,
        hitTestHelperWindow, syncHelperWindowFrame;
    import dui.window.win32_host_backend : DuiWin32DibBackend, setDuiWin32MeasureScale;
    import dui.window.win32_live : applyDuiWin32ClientResize, WM_EXITSIZEMOVE_LIVE;
    import dui.window.parent_theme : registerParentThemeFollower, unregisterParentThemeFollower;
    import dui.window.win32_startup : prepareDuiWin32Host;
    import std.algorithm : max;
    import std.utf : toUTF16z;

    pragma(lib, "user32");
    pragma(lib, "gdi32");
    pragma(lib, "dwmapi");

    private extern (Windows) nothrow @nogc UINT GetDpiForWindow(HWND);
    private enum UINT WM_DPICHANGED_PREVIEW = 0x02E0;

    private struct PreviewState
    {
        HWND hwnd;
        DuiApp app;
        DuiWin32DibBackend backend;
        BackdropMaterial requested;
        BackdropMaterial effective;
        ThemeMode mode;
        GlassLookParams glass;
        bool followParent;
        float dpiScale = 1.0f;
    }

    private __gshared PreviewState*[HWND] gPreviews;
    private __gshared bool gPreviewClassRegistered;

    private extern (Windows) LRESULT previewWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        try
        {
            if (auto stPtr = hwnd in gPreviews)
            {
                auto st = *stPtr;
                switch (msg)
                {
                case WM_NCCALCSIZE:
                    if (wp != 0)
                        return 0;
                    break;
                case WM_NCHITTEST:
                    {
                        POINT pt = POINT(cast(short)(lp & 0xFFFF), cast(short)((lp >> 16) & 0xFFFF));
                        POINT client = pt;
                        ScreenToClient(hwnd, &client);
                        const s = st.dpiScale > 0f ? st.dpiScale : 1f;
                        const role = hitTestWindowRole(st.app.dew.ui.store, st.app.dew.root,
                            client.x / s, client.y / s);
                        return hitTestHelperWindow(hwnd, pt.x, pt.y, s, role == HitTestRole.caption);
                    }
                case WM_SIZE:
                    if (wp != SIZE_MINIMIZED)
                    {
                        RECT rc;
                        GetClientRect(hwnd, &rc);
                        const uint w = max(1, rc.right - rc.left);
                        const uint h = max(1, rc.bottom - rc.top);
                        setDuiWin32MeasureScale(st.dpiScale);
                        applyDuiWin32ClientResize(st.app, w, h, st.dpiScale);
                        InvalidateRect(hwnd, null, FALSE);
                    }
                    return 0;
                case WM_DPICHANGED_PREVIEW:
                    st.dpiScale = max(1.0f, HIWORD(wp) / 96.0f);
                    setDuiWin32MeasureScale(st.dpiScale);
                    InvalidateRect(hwnd, null, FALSE);
                    return 0;
                case WM_ACTIVATE:
                    if (wp != 0)
                    {
                        applyWindowBackdrop(hwnd, cast(int) st.effective, st.mode, st.app.theme.targetTokens().colors);
                        syncHelperWindowFrame(cast(void*) hwnd, st.app.theme);
                    }
                    break;
                case WM_PAINT:
                    {
                        PAINTSTRUCT ps;
                        HDC hdc = BeginPaint(hwnd, &ps);
                        syncHelperWindowFrame(cast(void*) hwnd, st.app.theme);
                        st.backend.clearColor = st.app.theme.current.colors.windowBackground;
                        st.backend.target = hdc;
                        setDuiWin32MeasureScale(st.dpiScale);
                        st.app.frame(0f);
                        st.backend.target = null;
                        EndPaint(hwnd, &ps);
                        return 0;
                    }
                case WM_MOUSEMOVE:
                    {
                        const float x = cast(float) cast(short)(lp & 0xFFFF) / st.dpiScale;
                        const float y = cast(float) cast(short)((lp >> 16) & 0xFFFF) / st.dpiScale;
                        st.app.pointer(mouseMove(x, y));
                        InvalidateRect(hwnd, null, FALSE);
                        return 0;
                    }
                case WM_ERASEBKGND:
                    return 1;
                case WM_LBUTTONDOWN:
                    {
                        SetCapture(hwnd);
                        const float x = cast(float) cast(short)(lp & 0xFFFF) / st.dpiScale;
                        const float y = cast(float) cast(short)((lp >> 16) & 0xFFFF) / st.dpiScale;
                        st.app.pointer(PointerEvent(x, y, PointerButton.Left, true, PointerKind.Mouse, PointerPhase.Down));
                        InvalidateRect(hwnd, null, FALSE);
                        return 0;
                    }
                case WM_LBUTTONUP:
                    {
                        ReleaseCapture();
                        const float x = cast(float) cast(short)(lp & 0xFFFF) / st.dpiScale;
                        const float y = cast(float) cast(short)((lp >> 16) & 0xFFFF) / st.dpiScale;
                        st.app.pointer(PointerEvent(x, y, PointerButton.Left, false, PointerKind.Mouse, PointerPhase.Up));
                        InvalidateRect(hwnd, null, FALSE);
                        return 0;
                    }
                case WM_EXITSIZEMOVE_LIVE:
                    if (st.backend !is null)
                        st.backend.trim();
                    InvalidateRect(hwnd, null, FALSE);
                    break;
                case WM_DESTROY:
                    unregisterParentThemeFollower(cast(void*) hwnd);
                    gPreviews.remove(hwnd);
                    st.backend.shutdown();
                    return 0;
                default:
                    break;
                }
            }
        }
        catch (Throwable)
        {
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    /// Open a live preview window demonstrating `material` in `mode` (caller's message loop dispatches it).
    void* openBackdropExampleWindow(BackdropMaterial material, ThemeMode mode,
        GlassLookParams glass = GlassLookParams.init, void* ownerHwnd = null) @trusted
    {
        HINSTANCE hInst = GetModuleHandleW(null);
        const auto clsName = "DuiBackdropPreviewWnd"w;
        if (!gPreviewClassRegistered)
        {
            WNDCLASSEXW wc;
            wc.cbSize = WNDCLASSEXW.sizeof;
            wc.lpfnWndProc = &previewWndProc;
            wc.hInstance = hInst;
            wc.lpszClassName = clsName.ptr;
            wc.hCursor = LoadCursorW(null, IDC_ARROW);
            RegisterClassExW(&wc);
            gPreviewClassRegistered = true;
        }

        const caps = detectHostBackdropCapabilities();
        const eff = resolveEffectiveBackdrop(material, caps);
        const title = "DUI Backdrop Preview — " ~ backdropMaterialLabel(material);
        HWND hwnd = CreateWindowExW(
            0,
            clsName.ptr,
            toUTF16z(title),
            HelperWindowPopupStyle,
            CW_USEDEFAULT, CW_USEDEFAULT, 540, 380,
            cast(HWND) ownerHwnd, null, hInst, null);
        if (hwnd is null)
            return null;

        auto st = new PreviewState();
        st.hwnd = hwnd;
        st.requested = material;
        st.effective = eff;
        st.mode = mode;
        st.glass = glass;
        st.followParent = ownerHwnd !is null;
        const dpi = GetDpiForWindow(hwnd);
        st.dpiScale = dpi > 0 ? cast(float) dpi / 96.0f : 1.0f;
        setDuiWin32MeasureScale(st.dpiScale);
        st.backend = new DuiWin32DibBackend();
        st.backend.translucentBackdrop = isTranslucentBackdrop(eff);

        prepareDuiWin32Host(st.app);
        const lightBase = Theme.light().tokens;
        const darkBase = Theme.dark().tokens;
        st.app.theme.setThemePair(
            resolveBackdropTokens(lightBase, ThemeMode.light, eff, glass),
            resolveBackdropTokens(darkBase, ThemeMode.dark, eff, glass),
            false);
        st.app.theme.reset(mode);
        if (st.followParent)
        {
            st.app.followParentTheme();
            st.app.onParentThemeApplied = () @trusted {
                const parentMode = st.app.theme.mode;
                const resolved = resolveBackdropTokens(st.app.theme.current, parentMode, st.effective, st.glass);
                st.app.theme.setTokens(resolved, parentMode, 0f);
                st.mode = parentMode;
            };
        }

        st.app.init((ref UiBuilder ui) @safe {
            auto c = VStack(
                PageHeader(
                    backdropMaterialLabel(st.requested) ~ " Backdrop",
                    backdropMaterialDescription(st.requested)
                ),
                Row(
                    Badge(st.effective == st.requested ? "Active" : ("Fallback: " ~ backdropMaterialLabel(st.effective)),
                        st.effective == st.requested ? BadgeVariant.secondary : BadgeVariant.outline),
                    Badge(st.mode == ThemeMode.dark ? "Dark" : "Light", BadgeVariant.outline)
                ),
                Card(
                    Label("Surface Contrast Sample", LabelStyle.headline),
                    Label("Cards lift cleanly over translucent chrome while preserving text legibility and hairline borders.",
                        LabelStyle.secondary).wrap(true).width(Length.percent(100)),
                    Row(
                        StyledButton("Close Preview", ButtonVariant.bordered, () @trusted {
                            PostMessageW(st.hwnd, WM_CLOSE, 0, 0);
                        })
                    )
                )
            ).spacing(12).padding(20).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch);
            return HelperWindowChrome("Backdrop preview", hintSurface(c, SurfaceRole.window), () @trusted {
                PostMessageW(st.hwnd, WM_CLOSE, 0, 0);
            });
        }, st.backend);

        RECT rc;
        GetClientRect(hwnd, &rc);
        st.app.dew.contentScale = ScaleFactor.uniform(st.dpiScale);
        st.app.resize(max(1f, (rc.right - rc.left) / st.dpiScale), max(1f, (rc.bottom - rc.top) / st.dpiScale));

        gPreviews[hwnd] = st;
        if (st.followParent)
            registerParentThemeFollower(cast(void*) hwnd);
        applyWindowBackdrop(hwnd, cast(int) eff, mode, mode == ThemeMode.dark ? darkBase.colors : lightBase.colors);
        syncHelperWindowFrame(cast(void*) hwnd, st.app.theme);
        ShowWindow(hwnd, SW_SHOWNORMAL);
        UpdateWindow(hwnd);
        return cast(void*) hwnd;
    }
}
else
{
    void* openBackdropExampleWindow(BackdropMaterial, ThemeMode,
        GlassLookParams = GlassLookParams.init, void* = null) @safe
    {
        return null;
    }
}
