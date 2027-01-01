/// Parent-owned theme mapping so helper windows and helper processes stay in
/// sync with an independent app window. Independent apps create the mapping
/// and publish live tokens. Child surfaces attach by mapping name.
module dui.window.parent_theme;

import dui.theme : ThemeMode, ThemeTokens;
import dui.caret : CaretStyle;
import dui.ink : InteractionStyle;
import dui.theme : ChromaAccent, MeterStyle, ThemeColors, ThemeMetrics;

enum uint parentThemeMagic = 0x44505431; /// `"DPT1"`
enum uint parentThemeSchemaVersion = 1;
enum size_t parentThemeFontFamilyBytes = 64;
enum size_t maxParentThemeFollowers = 32;

/// Packed metrics with a fixed font-family buffer (no GC pointers in shared memory).
align(8) struct PackedThemeMetrics
{
    char[parentThemeFontFamilyBytes] fontFamily;
    float insetTight;
    float insetCompact;
    float insetStandard;
    float insetComfortable;
    float insetSection;
    float insetWindow;
    float controlHeight;
    float toolbarHeight;
    float titleBarHeight;
    float rowHeight;
    float sidebarWidth;
    float splitDivider;
    float radiusControl;
    float radiusGroup;
    float radiusSheet;
    float fontLargeTitle;
    float fontTitle1;
    float fontTitle2;
    float fontTitle3;
    float fontHeadline;
    float fontBody;
    float fontCallout;
    float fontSubheadline;
    float fontFootnote;
    float fontCaption;
}

/// Blittable snapshot of the parent app's live theme.
align(8) struct ParentThemeSharedState
{
    uint magic;
    uint version_;
    ulong revision;
    uint ownerPid;
    ubyte mode;
    ubyte[3] reserved;
    ThemeColors colors;
    PackedThemeMetrics metrics;
    CaretStyle caret;
    ChromaAccent chroma;
    MeterStyle meter;
    InteractionStyle interaction;
}

/// Mapping name for the parent process. Helper processes receive this string.
string parentThemeMappingName(uint pid) @safe
{
    import std.conv : to;
    return "Local\\DuiParentTheme.v1." ~ pid.to!string;
}

private void packMetrics(const ref ThemeMetrics src, ref PackedThemeMetrics dst) @trusted nothrow
{
    dst = PackedThemeMetrics.init;
    dst.fontFamily[] = '\0';
    const n = src.fontFamily.length < parentThemeFontFamilyBytes - 1
        ? src.fontFamily.length : parentThemeFontFamilyBytes - 1;
    foreach (i; 0 .. n)
        dst.fontFamily[i] = src.fontFamily[i];
    dst.insetTight = src.insetTight;
    dst.insetCompact = src.insetCompact;
    dst.insetStandard = src.insetStandard;
    dst.insetComfortable = src.insetComfortable;
    dst.insetSection = src.insetSection;
    dst.insetWindow = src.insetWindow;
    dst.controlHeight = src.controlHeight;
    dst.toolbarHeight = src.toolbarHeight;
    dst.titleBarHeight = src.titleBarHeight;
    dst.rowHeight = src.rowHeight;
    dst.sidebarWidth = src.sidebarWidth;
    dst.splitDivider = src.splitDivider;
    dst.radiusControl = src.radiusControl;
    dst.radiusGroup = src.radiusGroup;
    dst.radiusSheet = src.radiusSheet;
    dst.fontLargeTitle = src.fontLargeTitle;
    dst.fontTitle1 = src.fontTitle1;
    dst.fontTitle2 = src.fontTitle2;
    dst.fontTitle3 = src.fontTitle3;
    dst.fontHeadline = src.fontHeadline;
    dst.fontBody = src.fontBody;
    dst.fontCallout = src.fontCallout;
    dst.fontSubheadline = src.fontSubheadline;
    dst.fontFootnote = src.fontFootnote;
    dst.fontCaption = src.fontCaption;
}

private ThemeMetrics unpackMetrics(const ref PackedThemeMetrics src) @trusted
{
    ThemeMetrics dst;
    size_t n = 0;
    while (n < parentThemeFontFamilyBytes && src.fontFamily[n] != 0)
        n++;
    if (n)
        dst.fontFamily = src.fontFamily[0 .. n].idup;
    dst.insetTight = src.insetTight;
    dst.insetCompact = src.insetCompact;
    dst.insetStandard = src.insetStandard;
    dst.insetComfortable = src.insetComfortable;
    dst.insetSection = src.insetSection;
    dst.insetWindow = src.insetWindow;
    dst.controlHeight = src.controlHeight;
    dst.toolbarHeight = src.toolbarHeight;
    dst.titleBarHeight = src.titleBarHeight;
    dst.rowHeight = src.rowHeight;
    dst.sidebarWidth = src.sidebarWidth;
    dst.splitDivider = src.splitDivider;
    dst.radiusControl = src.radiusControl;
    dst.radiusGroup = src.radiusGroup;
    dst.radiusSheet = src.radiusSheet;
    dst.fontLargeTitle = src.fontLargeTitle;
    dst.fontTitle1 = src.fontTitle1;
    dst.fontTitle2 = src.fontTitle2;
    dst.fontTitle3 = src.fontTitle3;
    dst.fontHeadline = src.fontHeadline;
    dst.fontBody = src.fontBody;
    dst.fontCallout = src.fontCallout;
    dst.fontSubheadline = src.fontSubheadline;
    dst.fontFootnote = src.fontFootnote;
    dst.fontCaption = src.fontCaption;
    return dst;
}

void packParentTheme(ref ParentThemeSharedState dst, const ref ThemeTokens tokens,
    ThemeMode mode, ulong revision, uint ownerPid) @trusted nothrow
{
    dst.magic = parentThemeMagic;
    dst.version_ = parentThemeSchemaVersion;
    dst.revision = revision;
    dst.ownerPid = ownerPid;
    dst.mode = mode == ThemeMode.dark ? 1 : 0;
    dst.colors = tokens.colors;
    packMetrics(tokens.metrics, dst.metrics);
    dst.caret = tokens.caret;
    dst.chroma = tokens.chroma;
    dst.meter = tokens.meter;
    dst.interaction = tokens.interaction;
}

bool unpackParentTheme(const ref ParentThemeSharedState src, out ThemeTokens tokens,
    out ThemeMode mode, out ulong revision) @trusted
{
    if (src.magic != parentThemeMagic || src.version_ != parentThemeSchemaVersion)
        return false;
    tokens.colors = src.colors;
    tokens.metrics = unpackMetrics(src.metrics);
    tokens.caret = src.caret;
    tokens.chroma = src.chroma;
    tokens.meter = src.meter;
    tokens.interaction = src.interaction;
    mode = src.mode ? ThemeMode.dark : ThemeMode.light;
    revision = src.revision;
    return true;
}

version (Windows)
{
    import core.sys.windows.windows;
    import std.utf : toUTF16z;

    pragma(lib, "kernel32");
    pragma(lib, "user32");

    private enum DWORD PAGE_READWRITE_ = 0x04;
    private enum DWORD FILE_MAP_ALL_ACCESS_ = 0xF001F;
    private enum uint ERROR_ALREADY_EXISTS_ = 183;

    private __gshared HANDLE gOwnerMap;
    private __gshared ParentThemeSharedState* gOwnerView;
    private __gshared HANDLE gFollowMap;
    private __gshared ParentThemeSharedState* gFollowView;
    private __gshared string gFollowName;
    private __gshared ulong gPublishRevision;
    private __gshared void*[maxParentThemeFollowers] gFollowerHwnds;

    private uint currentPid() @trusted nothrow
    {
        return GetCurrentProcessId();
    }

    /// Create or reopen this process's parent-theme mapping.
    bool ensureParentThemeOwner() @trusted nothrow
    {
        if (gOwnerView !is null)
            return true;
        try
        {
            const name = parentThemeMappingName(currentPid());
            gOwnerMap = CreateFileMappingW(INVALID_HANDLE_VALUE, null, PAGE_READWRITE_,
                0, cast(DWORD) ParentThemeSharedState.sizeof, name.toUTF16z);
            if (gOwnerMap is null)
                return false;
            gOwnerView = cast(ParentThemeSharedState*) MapViewOfFile(
                gOwnerMap, FILE_MAP_ALL_ACCESS_, 0, 0, ParentThemeSharedState.sizeof);
            if (gOwnerView is null)
            {
                CloseHandle(gOwnerMap);
                gOwnerMap = null;
                return false;
            }
            if (gOwnerView.magic != parentThemeMagic)
                *gOwnerView = ParentThemeSharedState.init;
            return true;
        }
        catch (Exception)
        {
            return false;
        }
    }

    /// Publish live tokens into the parent mapping and wake in-process helper HWNDs.
    void publishParentTheme(const ref ThemeTokens tokens, ThemeMode mode) @trusted nothrow
    {
        if (!ensureParentThemeOwner() || gOwnerView is null)
            return;
        gPublishRevision++;
        packParentTheme(*gOwnerView, tokens, mode, gPublishRevision, currentPid());
        wakeParentThemeFollowers();
    }

    /// Attach to a parent mapping. Empty `mappingName` uses this process owner pid.
    bool attachParentTheme(string mappingName = null) @trusted nothrow
    {
        try
        {
            string name = mappingName.length ? mappingName : parentThemeMappingName(currentPid());
            if (gFollowView !is null && gFollowName == name)
                return true;
            detachParentTheme();
            gFollowMap = OpenFileMappingW(FILE_MAP_ALL_ACCESS_, FALSE, name.toUTF16z);
            if (gFollowMap is null)
                return false;
            gFollowView = cast(ParentThemeSharedState*) MapViewOfFile(
                gFollowMap, FILE_MAP_ALL_ACCESS_, 0, 0, ParentThemeSharedState.sizeof);
            if (gFollowView is null)
            {
                CloseHandle(gFollowMap);
                gFollowMap = null;
                return false;
            }
            gFollowName = name;
            return gFollowView.magic == parentThemeMagic;
        }
        catch (Exception)
        {
            return false;
        }
    }

    void detachParentTheme() @trusted nothrow
    {
        if (gFollowView !is null)
        {
            UnmapViewOfFile(gFollowView);
            gFollowView = null;
        }
        if (gFollowMap !is null)
        {
            CloseHandle(gFollowMap);
            gFollowMap = null;
        }
        gFollowName = null;
    }

    bool readParentTheme(out ThemeTokens tokens, out ThemeMode mode, out ulong revision) @trusted
    {
        if (gFollowView is null && !attachParentTheme())
        {
            if (gOwnerView is null)
                return false;
            return unpackParentTheme(*gOwnerView, tokens, mode, revision);
        }
        if (gFollowView is null)
            return false;
        return unpackParentTheme(*gFollowView, tokens, mode, revision);
    }

    string currentParentThemeMappingName() @trusted
    {
        return parentThemeMappingName(currentPid());
    }

    void registerParentThemeFollower(void* hwnd) @trusted nothrow
    {
        if (hwnd is null)
            return;
        foreach (ref slot; gFollowerHwnds)
        {
            if (slot is hwnd)
                return;
        }
        foreach (ref slot; gFollowerHwnds)
        {
            if (slot is null)
            {
                slot = hwnd;
                return;
            }
        }
    }

    void unregisterParentThemeFollower(void* hwnd) @trusted nothrow
    {
        foreach (ref slot; gFollowerHwnds)
        {
            if (slot is hwnd)
                slot = null;
        }
    }

    private void wakeParentThemeFollowers() @trusted nothrow
    {
        foreach (hwnd; gFollowerHwnds)
        {
            if (hwnd !is null && IsWindow(cast(HWND) hwnd))
                InvalidateRect(cast(HWND) hwnd, null, FALSE);
        }
    }
}
else
{
    private __gshared ParentThemeSharedState gOwnerState;
    private __gshared ParentThemeSharedState gFollowState;
    private __gshared bool gOwnerReady;
    private __gshared bool gFollowReady;
    private __gshared ulong gPublishRevision;

    bool ensureParentThemeOwner() @trusted nothrow
    {
        gOwnerReady = true;
        return true;
    }

    void publishParentTheme(const ref ThemeTokens tokens, ThemeMode mode) @trusted nothrow
    {
        gOwnerReady = true;
        gPublishRevision++;
        packParentTheme(gOwnerState, tokens, mode, gPublishRevision, 0);
        gFollowState = gOwnerState;
        gFollowReady = true;
    }

    bool attachParentTheme(string mappingName = null) @trusted nothrow
    {
        if (!gOwnerReady && !gFollowReady)
            return false;
        gFollowState = gOwnerReady ? gOwnerState : gFollowState;
        gFollowReady = true;
        return gFollowState.magic == parentThemeMagic;
    }

    void detachParentTheme() @safe @nogc nothrow
    {
        gFollowReady = false;
    }

    bool readParentTheme(out ThemeTokens tokens, out ThemeMode mode, out ulong revision) @trusted
    {
        if (!gFollowReady && !attachParentTheme())
            return false;
        return unpackParentTheme(gFollowReady ? gFollowState : gOwnerState, tokens, mode, revision);
    }

    string currentParentThemeMappingName() @safe
    {
        return "dui-parent-theme";
    }

    void registerParentThemeFollower(void*) @safe @nogc nothrow {}
    void unregisterParentThemeFollower(void*) @safe @nogc nothrow {}
}

unittest
{
    ParentThemeSharedState packed;
    import dui.theme : Theme;
    auto tokens = Theme.light().tokens;
    tokens.colors.windowBackground.r = 12;
    tokens.colors.windowBackground.g = 34;
    tokens.colors.windowBackground.b = 56;
    tokens.metrics.fontFamily = "Google Sans";
    packParentTheme(packed, tokens, ThemeMode.dark, 7, 42);
    ThemeTokens outTok;
    ThemeMode outMode;
    ulong rev;
    assert(unpackParentTheme(packed, outTok, outMode, rev));
    assert(outMode == ThemeMode.dark);
    assert(rev == 7);
    assert(outTok.colors.windowBackground.r == 12);
    assert(outTok.metrics.fontFamily == "Google Sans");
}
