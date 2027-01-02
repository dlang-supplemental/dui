/// On-demand window that demonstrates visit-history back and forward.
module dui_demo.history_window;

version (Windows)
{
    import core.sys.windows.windows;
    import dew;
    import dui;
    import dui.window.frame_chrome : HelperWindowPopupStyle, hitTestHelperWindow, syncHelperWindowFrame;
    import dui.window.parent_theme : registerParentThemeFollower, unregisterParentThemeFollower;
    import dui.window.win32_host_backend : DuiWin32DibBackend, initDuiWin32Measure, setDuiWin32MeasureScale;
    import dui.window.win32_live : applyDuiWin32ClientResize, WM_EXITSIZEMOVE_LIVE;
    import dui.window.win32_startup : prepareDuiWin32Host;
    import std.algorithm : max;

    pragma(lib, "user32");
    pragma(lib, "gdi32");

    private extern (Windows) nothrow @nogc UINT GetDpiForWindow(HWND);

    private enum HistoryRoute : ubyte { home, library, article }

    private struct HistoryPage
    {
        HistoryRoute route;
        string title;
        string body;
    }

    private final class HistoryDemoState
    {
        HWND hwnd;
        HWND owner;
        DuiApp app;
        DuiWin32DibBackend backend;
        HistoryNavigator!HistoryRoute nav;
        float scale = 1f;
        bool buttonHeld;
        string lastNote = "Visit a page, then use Back and Forward.";

        Widget buildRoot(ref UiBuilder ui) @trusted
        {
            auto self = this;
            Widget[] trailing = [
                ThemeToggleButton(app.theme.mode == ThemeMode.dark, () @trusted {
                    const dark = self.app.theme.mode != ThemeMode.dark;
                    self.app.theme.setMode(dark ? ThemeMode.dark : ThemeMode.light);
                    if (self.hwnd !is null)
                    {
                        syncHelperWindowFrame(cast(void*) self.hwnd, self.app.theme);
                        InvalidateRect(self.hwnd, null, FALSE);
                    }
                }),
            ];
            auto crumbs = BreadcrumbBar(nav, () @safe {
                self.app.requestRebuild();
            });
            Widget[] links;
            void addLink(string label, HistoryRoute route, string crumb)
            {
                links ~= StyledButton(label, nav.currentRoute() == route ? ButtonVariant.accent : ButtonVariant.bordered,
                    () @safe {
                        self.nav.navigate(route, ["History", crumb]);
                    });
            }
            addLink("Home", HistoryRoute.home, "Home");
            addLink("Library", HistoryRoute.library, "Library");
            addLink("Article", HistoryRoute.article, "Article");

            string heading = "Home";
            string copy = "This window keeps a visit tape. Back and Forward replay pages you already opened.";
            final switch (nav.currentRoute())
            {
            case HistoryRoute.home:
                heading = "Home";
                copy = "Open Library or Article. Back returns to the previous visit, not to a parent section.";
                break;
            case HistoryRoute.library:
                heading = "Library";
                copy = "This is a later visit. Forward is available after you go Back.";
                break;
            case HistoryRoute.article:
                heading = "Article";
                copy = "History navigation belongs in apps that browse a trail of visits.";
                break;
            }

            auto body = VStack(
                crumbs,
                VStack(
                    PageHeader(heading, copy),
                    HStack(links).spacing(8).flexWrap(FlexWrap.Wrap),
                    Label(lastNote, LabelStyle.secondary)
                ).spacing(12).padding(20).width(Length.percent(100)).alignItems(AlignItems.Stretch)
            ).spacing(0).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch);

            return HelperWindowChrome("History navigation", body, () @trusted {
                if (self.hwnd !is null)
                    PostMessageW(self.hwnd, WM_CLOSE, 0, 0);
            }, trailing);
        }
    }

    private __gshared HistoryDemoState gHistory;
    private __gshared bool gHistoryClassRegistered;

    private extern (Windows) LRESULT historyWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) nothrow
    {
        try
        {
            if (gHistory !is null && gHistory.hwnd is hwnd)
            {
                auto st = gHistory;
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
                        const s = st.scale > 0f ? st.scale : 1f;
                        const role = hitTestWindowRole(st.app.dew.ui.store, st.app.dew.root,
                            client.x / s, client.y / s);
                        return hitTestHelperWindow(hwnd, pt.x, pt.y, s, role == HitTestRole.caption);
                    }
                case WM_PAINT:
                    {
                        PAINTSTRUCT ps;
                        auto dc = BeginPaint(hwnd, &ps);
                        syncHelperWindowFrame(cast(void*) hwnd, st.app.theme);
                        st.backend.clearColor = st.app.theme.current.colors.windowBackground;
                        st.backend.target = dc;
                        setDuiWin32MeasureScale(st.scale);
                        st.app.frame(0f);
                        st.backend.target = null;
                        EndPaint(hwnd, &ps);
                        return 0;
                    }
                case WM_ERASEBKGND:
                    return 1;
                case WM_SIZE:
                    if (wp != SIZE_MINIMIZED)
                    {
                        RECT rc;
                        GetClientRect(hwnd, &rc);
                        applyDuiWin32ClientResize(st.app, max(1, rc.right - rc.left), max(1, rc.bottom - rc.top), st.scale);
                        InvalidateRect(hwnd, null, FALSE);
                    }
                    return 0;
                case WM_EXITSIZEMOVE_LIVE:
                    if (st.backend !is null)
                        st.backend.trim();
                    InvalidateRect(hwnd, null, FALSE);
                    break;
                case WM_MOUSEMOVE:
                    st.app.pointer(mouseMove(cast(short) LOWORD(lp) / st.scale, cast(short) HIWORD(lp) / st.scale, st.buttonHeld));
                    InvalidateRect(hwnd, null, FALSE);
                    return 0;
                case WM_LBUTTONDOWN:
                    SetCapture(hwnd);
                    st.buttonHeld = true;
                    st.app.pointer(mouseDown(cast(short) LOWORD(lp) / st.scale, cast(short) HIWORD(lp) / st.scale));
                    InvalidateRect(hwnd, null, FALSE);
                    return 0;
                case WM_LBUTTONUP:
                    ReleaseCapture();
                    st.buttonHeld = false;
                    st.app.pointer(mouseUp(cast(short) LOWORD(lp) / st.scale, cast(short) HIWORD(lp) / st.scale));
                    InvalidateRect(hwnd, null, FALSE);
                    return 0;
                case WM_KEYDOWN:
                    if (wp == VK_ESCAPE)
                    {
                        PostMessageW(hwnd, WM_CLOSE, 0, 0);
                        return 0;
                    }
                    if (wp == VK_LEFT && (GetKeyState(VK_MENU) & 0x8000))
                    {
                        st.nav.back();
                        InvalidateRect(hwnd, null, FALSE);
                        return 0;
                    }
                    if (wp == VK_RIGHT && (GetKeyState(VK_MENU) & 0x8000))
                    {
                        st.nav.forward();
                        InvalidateRect(hwnd, null, FALSE);
                        return 0;
                    }
                    break;
                case WM_CLOSE:
                    DestroyWindow(hwnd);
                    return 0;
                case WM_DESTROY:
                    unregisterParentThemeFollower(cast(void*) hwnd);
                    st.backend.shutdown();
                    st.hwnd = null;
                    if (gHistory is st)
                        gHistory = null;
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

    /// Open the history-navigation demo. The parent message loop dispatches it.
    void* openHistoryNavigationDemoWindow(void* ownerHwnd = null) @trusted
    {
        if (gHistory !is null && gHistory.hwnd !is null)
        {
            ShowWindow(gHistory.hwnd, SW_SHOWNORMAL);
            SetForegroundWindow(gHistory.hwnd);
            return cast(void*) gHistory.hwnd;
        }

        initDuiWin32Measure();
        auto hInst = GetModuleHandleW(null);
        const clsName = "DlangSupplementalDuiHistoryDemo"w;
        if (!gHistoryClassRegistered)
        {
            WNDCLASSW wc;
            wc.lpfnWndProc = &historyWndProc;
            wc.hInstance = hInst;
            wc.lpszClassName = clsName.ptr;
            wc.hCursor = LoadCursorW(null, IDC_ARROW);
            RegisterClassW(&wc);
            gHistoryClassRegistered = true;
        }

        auto st = new HistoryDemoState();
        st.owner = cast(HWND) ownerHwnd;
        st.backend = new DuiWin32DibBackend();
        st.nav.initRoot(HistoryRoute.home, "Home");
        st.hwnd = CreateWindowExW(0, clsName.ptr, "History navigation"w.ptr,
            HelperWindowPopupStyle, CW_USEDEFAULT, CW_USEDEFAULT, 760, 480,
            st.owner, null, hInst, null);
        if (st.hwnd is null)
            return null;

        const dpi = GetDpiForWindow(st.hwnd);
        st.scale = dpi > 0 ? cast(float) dpi / 96.0f : 1f;
        setDuiWin32MeasureScale(st.scale);
        const px = cast(int)(760 * st.scale + 0.5f);
        const py = cast(int)(480 * st.scale + 0.5f);
        int x = 120, y = 100;
        if (st.owner !is null)
        {
            RECT pr;
            GetWindowRect(st.owner, &pr);
            x = pr.left + 48;
            y = pr.top + 48;
        }
        SetWindowPos(st.hwnd, HWND_TOP, x, y, px, py, SWP_SHOWWINDOW);

        prepareDuiWin32Host(st.app);
        st.app.followParentTheme();
        ThemeTokens tok;
        ThemeMode mode;
        if (tryGetActiveTheme(tok, mode))
            st.app.theme.setTokens(tok, mode, 0f);
        else
            st.app.theme.reset(ThemeMode.dark);
        auto stPtr = st;
        st.nav.attach(st.app, (HistoryRoute) @trusted {
            stPtr.app.requestRebuild();
            if (stPtr.hwnd !is null)
                InvalidateRect(stPtr.hwnd, null, FALSE);
        });
        st.nav.onCrumbSelect = (size_t idx) @trusted {
            if (idx < stPtr.nav.history.length)
            {
                stPtr.nav.index = idx;
                stPtr.app.requestRebuild();
                if (stPtr.hwnd !is null)
                    InvalidateRect(stPtr.hwnd, null, FALSE);
            }
        };
        st.app.init((ref UiBuilder ui) @safe => stPtr.buildRoot(ui), st.backend);
        registerParentThemeFollower(cast(void*) st.hwnd);
        RECT rc;
        GetClientRect(st.hwnd, &rc);
        st.app.dew.syncFromFramebuffer(max(1, rc.right - rc.left), max(1, rc.bottom - rc.top),
            ScaleFactor.uniform(st.scale));
        syncHelperWindowFrame(cast(void*) st.hwnd, st.app.theme);
        gHistory = st;
        ShowWindow(st.hwnd, SW_SHOWNORMAL);
        UpdateWindow(st.hwnd);
        return cast(void*) st.hwnd;
    }
}
else
{
    void* openHistoryNavigationDemoWindow(void* = null) @safe
    {
        return null;
    }
}
