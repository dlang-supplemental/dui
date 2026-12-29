/// Contextualized loading screens for slow data zones and microservice/component slots.
///
/// Keeps static app chrome (headers, tabs, sidebars, toolbars, card kickers) visible and real
/// while rendering a centered, concise CLI-like sequence of loading steps inside the dynamic
/// data zone. When historical telemetry (`dui.load_metrics`) identifies repeated slow loads
/// without a developer-authored contextual loader, renders an automatic static warning banner
/// explaining the delay and linking to the developer's sanitized VCS repository/issue tracker.
module dui.display.loading_screen;

import dew;
import dui.controls.button : Hyperlink, StyledButton;
import dui.display.badge : Badge, BadgeVariant;
import dui.display.meter : IndeterminateBar;
import dui.display.status : StatusIcon, UiStatus;
import dui.display.text : Label, VectorIcon;
import dui.icons_lucide;
import dui.load_catalog;
import dui.load_metrics;
import dui.theme;
import dui.theme_paint;

/// Options controlling appearance and link callback of `ContextualLoadingScreen` / `DataZoneLoader`.
struct ContextualLoadingOptions
{
    LoadingScope scope_ = LoadingScope.dataZone;
    /// Maximum concise step lines rendered simultaneously.
    size_t maxVisibleSteps = 5;
    /// Callback invoked when the user clicks the sanitized VCS repository / issue-report link.
    void delegate(string url) @safe onOpenReportUrl;
    /// Optional explicit width cap (px) for the centered data-zone card (`0` = default 500px).
    float maxCardWidth = 500f;
}

private Widget stepRow(const ref LoadStep st, bool compact) @safe
{
    UiStatus glyphStatus;
    string prefix;
    LabelStyle labelStyle;
    final switch (st.state)
    {
    case LoadStepState.done:
        glyphStatus = UiStatus.success;
        prefix = "✓";
        labelStyle = LabelStyle.secondary;
        break;
    case LoadStepState.active:
        glyphStatus = UiStatus.pending;
        prefix = "›";
        labelStyle = LabelStyle.headline;
        break;
    case LoadStepState.pending:
        glyphStatus = UiStatus.neutral;
        prefix = "·";
        labelStyle = LabelStyle.tertiary;
        break;
    case LoadStepState.failed:
        glyphStatus = UiStatus.error;
        prefix = "✕";
        labelStyle = LabelStyle.body;
        break;
    }

    auto textCol = VStack(
        Label(st.label, labelStyle).wrap(true).width(Length.percent(100)).margin(0)
    ).spacing(1).flexGrow(1).minWidth(0).alignItems(AlignItems.Stretch);

    if (st.detail.length && !compact)
    {
        textCol = VStack(
            Label(st.label, labelStyle).wrap(true).width(Length.percent(100)).margin(0),
            Label(st.detail, LabelStyle.caption).wrap(true).width(Length.percent(100)).margin(0)
        ).spacing(1).flexGrow(1).minWidth(0).alignItems(AlignItems.Stretch);
    }

    Widget[] kids = [
        StatusIcon(glyphStatus, compact ? 12f : 14f),
        textCol,
    ];
    if (st.elapsedMs > 0)
        kids ~= Label(formatLoadElapsed(st.elapsedMs), LabelStyle.caption).margin(0);

    return HStack(kids)
        .spacing(compact ? 6f : 8f)
        .paddingXY(compact ? 6f : 8f, compact ? 2f : 3f)
        .width(Length.percent(100))
        .alignItems(AlignItems.Center);
}

/// Concise, CLI-inspired contextual loading card suitable for both whole data zones
/// and compact per-component/microservice slots.
Widget ContextualLoadingScreen(
    string title,
    const(LoadStep)[] steps,
    uint elapsedMs = 0,
    const LoadGuardDecision decision = LoadGuardDecision.init,
    ContextualLoadingOptions opts = ContextualLoadingOptions.init,
    bool failed = false,
    string errorText = ""
) @trusted
{
    const bool compact = (opts.scope_ == LoadingScope.componentSlot);
    const auto visible = selectVisibleLoadSteps(steps, opts.maxVisibleSteps > 0 ? opts.maxVisibleSteps : 5);

    // Header row: icon + title + elapsed pill
    Widget[] headKids = [
        VectorIcon(failed ? lucideBug() : lucideTerminal(), compact ? 14f : 16f),
        Label(title.length ? title : "Loading data…", compact ? LabelStyle.headline : LabelStyle.title3)
            .wrap(true).flexGrow(1).minWidth(0).margin(0),
    ];
    if (elapsedMs > 0 || decision.predictedSlow)
    {
        const badgeText = elapsedMs > 0
            ? formatLoadElapsed(elapsedMs)
            : ("~" ~ formatLoadElapsed(decision.historicalP95Ms));
        headKids ~= Badge(badgeText, decision.showAutoWarning ? BadgeVariant.destructive : BadgeVariant.outline);
    }

    Widget[] cardKids = [
        HStack(headKids).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center),
    ];

    if (!failed)
        cardKids ~= IndeterminateBar(compact ? 2.5f : 3.5f);

    // Short CLI-like step stream inside a subtle muted well
    Widget[] stepLines;
    if (visible.length)
    {
        foreach (ref st; visible)
            stepLines ~= stepRow(st, compact);
    }
    else
    {
        auto fallback = LoadStep("init", failed ? "Load failed" : "Gathering data…",
            failed ? LoadStepState.failed : LoadStepState.active, elapsedMs, errorText);
        stepLines ~= stepRow(fallback, compact);
    }

    auto stepWell = hintSurface(
        VStack(stepLines)
            .spacing(compact ? 1f : 2f)
            .paddingXY(compact ? 6f : 8f, compact ? 4f : 6f)
            .width(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.muted, false, 6f
    );
    cardKids ~= stepWell;

    if (failed && errorText.length)
    {
        cardKids ~= Label(errorText, LabelStyle.caption).wrap(true).width(Length.percent(100));
    }

    // Automatic static warning banner when DUI detected repeated unaddressed slowness
    if (decision.showAutoWarning)
    {
        const heading = decision.warningHeading.length
            ? decision.warningHeading
            : "Performance notice — automatic loading screen";
        const body = decision.warningBody.length
            ? decision.warningBody
            : "This view has taken longer than expected in recent runs, so DUI inserted this loading screen automatically so the window does not appear frozen.";

        Widget[] warnKids = [
            HStack(
                StatusIcon(UiStatus.warning, 14f),
                Label(heading, LabelStyle.headline).wrap(true).flexGrow(1).minWidth(0).margin(0)
            ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center),
            Label(body, LabelStyle.caption).wrap(true).width(Length.percent(100)).margin(0),
        ];

        if (decision.reportUrl.length)
        {
            const url = decision.reportUrl;
            const cb = opts.onOpenReportUrl;
            warnKids ~= HStack(
                VectorIcon(lucideExternalLink(), 12f),
                Hyperlink("Report slow load to developer", () @safe {
                    if (cb !is null)
                        cb(url);
                }, LabelStyle.caption, true)
            ).spacing(5).alignItems(AlignItems.Center);
            warnKids ~= Label(url, LabelStyle.caption).wrap(true).width(Length.percent(100)).margin(0);
        }
        else
        {
            warnKids ~= Label("Repository link unavailable (VCS metadata disabled or not configured).",
                LabelStyle.caption).wrap(true).width(Length.percent(100)).margin(0);
        }

        cardKids ~= hintSurface(
            VStack(warnKids)
                .spacing(4)
                .padding(compact ? 8f : 10f)
                .width(Length.percent(100))
                .alignItems(AlignItems.Stretch),
            SurfaceRole.alertWarning, true, 8f
        );
    }

    auto innerCard = hintSurface(
        VStack(cardKids)
            .spacing(compact ? 6f : 10f)
            .padding(compact ? 10f : 16f)
            .width(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.card, true, 10f
    );

    if (compact)
        return innerCard;

    const float capW = opts.maxCardWidth > 180f ? opts.maxCardWidth : 500f;
    return HStack(
        Spacer(),
        Container(innerCard).width(capW),
        Spacer()
    )
    .padding(16)
    .width(Length.percent(100))
    .flexGrow(1)
    .alignItems(AlignItems.Center)
    .justifyContent(JustifyContent.Center);
}

/// Convenience overload taking an `ActiveLoadSnapshot` straight from `LoadRegistry.snapshot(...)`.
Widget ContextualLoadingScreen(
    in ActiveLoadSnapshot snap,
    ContextualLoadingOptions opts = ContextualLoadingOptions.init
) @trusted
{
    auto effOpts = opts;
    effOpts.scope_ = snap.scope_;
    return ContextualLoadingScreen(snap.title, snap.steps, snap.elapsedMs, snap.decision,
        effOpts, snap.failed, snap.errorText);
}

/// Keep `staticHeader` real and visible at all times while gating only the dynamic data zone.
///
/// When `snap.decision.showLoader` is false (idle or still inside the delayed-querying window),
/// renders `readyContent`. Once `delayShowMs` passes or historical telemetry predicts slowness,
/// renders `ContextualLoadingScreen` centered in the data zone without blanking static chrome.
Widget DataZoneLoader(
    Widget staticHeader,
    in ActiveLoadSnapshot snap,
    Widget readyContent,
    ContextualLoadingOptions opts = ContextualLoadingOptions.init
) @trusted
{
    Widget content = snap.decision.showLoader
        ? ContextualLoadingScreen(snap, opts)
        : readyContent;

    return VStack(staticHeader, content)
        .spacing(10)
        .width(Length.percent(100))
        .flexGrow(1)
        .alignItems(AlignItems.Stretch);
}

/// Component/microservice-scoped loader that keeps a card's static header real and swaps only
/// that component's data slot with a compact contextual step loader when slow.
Widget MicroserviceSlotLoader(
    string staticTitle,
    in ActiveLoadSnapshot snap,
    Widget readyContent,
    void delegate(string url) @safe onOpenReportUrl = null
) @trusted
{
    ContextualLoadingOptions opts;
    opts.scope_ = LoadingScope.componentSlot;
    opts.maxVisibleSteps = 4;
    opts.onOpenReportUrl = onOpenReportUrl;

    Widget body = snap.decision.showLoader
        ? ContextualLoadingScreen(snap, opts)
        : readyContent;

    return VStack(
        Label(staticTitle, LabelStyle.headline).margin(0),
        body
    ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

/// Callbacks for the decoupled `LoadIncidentReportCard`.
struct LoadIncidentReportActions
{
    void delegate() @safe onExportAndReport;
    void delegate() @safe onCopySummary;
    void delegate() @safe onDismiss;
}

private string anomalyBadgeText(AnomalyKind k) @safe pure nothrow
{
    final switch (k)
    {
    case AnomalyKind.chronicSlow:       return "Chronic slow";
    case AnomalyKind.statisticalSpike:  return "Statistical spike";
    case AnomalyKind.uiHang:            return "UI hang";
    case AnomalyKind.crashWhileLoading: return "Crash while loading";
    case AnomalyKind.none:              return "Slow load";
    }
}

/// Decoupled, non-modal incident reporter card shown *after* a slow load clears (or by a
/// standalone stats daemon popup) summarizing what happened, baseline stats, and a transparent
/// redacted bundle manifest so users can report the issue with one click.
Widget LoadIncidentReportCard(
    in SlowLoadIncident inc,
    string bundlePath,
    LoadIncidentReportActions actions = LoadIncidentReportActions.init
) @trusted
{
    Widget[] header = [
        StatusIcon(inc.uiHung || inc.anomalyKind == AnomalyKind.crashWhileLoading
            ? UiStatus.error : UiStatus.warning, 16f),
        Label(inc.title.length ? inc.title : inc.zoneId, LabelStyle.title3)
            .wrap(true).flexGrow(1).minWidth(0).margin(0),
        Badge(anomalyBadgeText(inc.anomalyKind), BadgeVariant.destructive),
    ];

    string statsLine = "Elapsed: " ~ formatLoadElapsed(inc.totalMs);
    if (inc.baselineMedianMs > 0)
        statsLine ~= " · Baseline median: " ~ formatLoadElapsed(inc.baselineMedianMs);
    if (inc.baselineP95Ms > 0)
        statsLine ~= " · p95: " ~ formatLoadElapsed(inc.baselineP95Ms);

    Widget[] kids = [
        HStack(header).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center),
        Label(statsLine, LabelStyle.secondary).wrap(true).width(Length.percent(100)).margin(0),
    ];

    if (inc.summary.length)
        kids ~= Label(inc.summary, LabelStyle.body).wrap(true).width(Length.percent(100)).margin(0);

    if (inc.steps.length)
    {
        Widget[] stepLines;
        foreach (ref st; selectVisibleLoadSteps(inc.steps, 5))
            stepLines ~= stepRow(st, false);
        kids ~= hintSurface(
            VStack(stepLines).spacing(2).paddingXY(8, 6).width(Length.percent(100)).alignItems(AlignItems.Stretch),
            SurfaceRole.muted, false, 6f
        );
    }

    string manifestNote = "Bundle includes: incident.json, load-metrics.kdl, steps.txt, manifest.txt (home paths, URL credentials, and tokens redacted).";
    if (bundlePath.length)
        manifestNote ~= "\nSaved to: " ~ bundlePath;
    kids ~= hintSurface(
        VStack(
            Label("What will be shared", LabelStyle.headline).margin(0),
            Label(manifestNote, LabelStyle.caption).wrap(true).width(Length.percent(100)).margin(0)
        ).spacing(2).paddingXY(10, 8).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.alertInfo, true, 8f
    );

    Widget[] btnRow;
    btnRow ~= StyledButton("Export & Report to Developer", ButtonVariant.accent,
        actions.onExportAndReport, actions.onExportAndReport is null)
        .anchorId("incident.report");
    if (actions.onCopySummary !is null)
        btnRow ~= StyledButton("Copy Summary", ButtonVariant.bordered, actions.onCopySummary)
            .anchorId("incident.copy");
    if (actions.onDismiss !is null)
        btnRow ~= StyledButton("Dismiss", ButtonVariant.plain, actions.onDismiss)
            .anchorId("incident.dismiss");
    kids ~= HStack(btnRow).spacing(8).flexWrap(FlexWrap.Wrap).width(Length.percent(100)).alignItems(AlignItems.Center);

    return hintSurface(
        VStack(kids).spacing(10).padding(16).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true, 10f
    );
}

/// Callbacks driving the local trace-daemon report catalog interface (`LoadReportCatalogView`).
struct LoadReportCatalogActions
{
    void delegate(string reportId) @safe onApproveScreenshot;
    void delegate(string reportId) @safe onRejectScreenshot;
    void delegate(string reportId, string path) @safe onPreviewScreenshot;
    void delegate(string reportId) @safe onAugmentReport;
    void delegate(string reportId) @safe onAssociateAccount;
    void delegate(string url) @safe onOpenIssueUrl;
    void delegate() @safe onResyncAccounts;
    void delegate() @safe onOpenPerfalyzer;
}

private string attributionBadgeLabel(FaultAttribution a) @safe pure nothrow
{
    final switch (a)
    {
    case FaultAttribution.appSpecific:            return "App regression";
    case FaultAttribution.likelyHardwareOrDriver: return "Hardware/Driver shift";
    case FaultAttribution.systemUnderPressure:    return "System pressure";
    case FaultAttribution.inconclusive:           return "Inconclusive";
    }
}

/// Local trace-daemon UI showing dual machine identity (`installId` + `hardwareProfileHash`),
/// connected forge accounts for cross-reinstall resync, cached reports, privacy-gated
/// post-load screenshot approvals, and Perfalyzer handoff on cross-app hardware regressions.
Widget LoadReportCatalogView(
    in MachineIdentity identity,
    in ReportCatalog catalog,
    LoadReportCatalogActions actions = LoadReportCatalogActions.init
) @trusted
{
    const instShort = identity.installId.length > 12 ? identity.installId[0 .. 12] : identity.installId;
    const hwShort = identity.currentHardware.profileHash.length > 12
        ? identity.currentHardware.profileHash[0 .. 12]
        : identity.currentHardware.profileHash;

    Widget[] idBadges = [
        Badge("install: " ~ (instShort.length ? instShort : "unset"), BadgeVariant.outline),
        Badge("hw: " ~ (hwShort.length ? hwShort : "unset"), BadgeVariant.secondary),
    ];
    if (identity.changedFields.length)
        idBadges ~= Badge("hardware changed", BadgeVariant.destructive);

    Widget[] kids = [
        HStack(
            VStack(
                Label("Local Performance Report Catalog", LabelStyle.title2).margin(0),
                HStack(idBadges).spacing(6).flexWrap(FlexWrap.Wrap).alignItems(AlignItems.Center)
            ).spacing(4).flexGrow(1).minWidth(0),
            StyledButton("Resync From Account", ButtonVariant.bordered, actions.onResyncAccounts,
                actions.onResyncAccounts is null).anchorId("catalog.resync")
        ).spacing(10).width(Length.percent(100)).alignItems(AlignItems.Center),
    ];

    if (catalog.hasHardwareRegressionAlert() || (identity.changedFields.length && actions.onOpenPerfalyzer !is null))
    {
        string changedTxt = "Hardware/driver profile changed";
        if (identity.changedFields.length)
        {
            changedTxt ~= ": ";
            foreach (i, f; identity.changedFields)
            {
                if (i > 0) changedTxt ~= ", ";
                changedTxt ~= f;
            }
        }
        changedTxt ~= ". Run Perfalyzer diagnostics to check WHEA-Logger, display/overlay, and driver regressions.";
        kids ~= hintSurface(
            VStack(
                HStack(
                    StatusIcon(UiStatus.warning, 16f),
                    Label("Possible Hardware or Driver Regression", LabelStyle.headline).margin(0)
                ).spacing(6).alignItems(AlignItems.Center),
                Label(changedTxt, LabelStyle.caption).wrap(true).width(Length.percent(100)).margin(0),
                HStack(
                    StyledButton("Run Perfalyzer Diagnostics", ButtonVariant.secondary,
                        actions.onOpenPerfalyzer, actions.onOpenPerfalyzer is null)
                        .anchorId("catalog.perfalyzer")
                ).width(Length.percent(100))
            ).spacing(6).padding(12).width(Length.percent(100)).alignItems(AlignItems.Stretch),
            SurfaceRole.alertWarning, true, 8f
        );
    }

    // Connected forge accounts strip (GitHub, GitLab, Bitbucket, Codeberg/Forgejo, SourceHut)
    Widget[] accBadges;
    if (catalog.accounts.length)
    {
        foreach (ref a; catalog.accounts)
        {
            const lbl = a.provider ~ (a.handle.length ? (" @" ~ a.handle) : "")
                ~ (a.connected ? " (connected)" : "");
            accBadges ~= Badge(lbl, a.connected ? BadgeVariant.accent : BadgeVariant.outline);
        }
    }
    else
    {
        accBadges ~= Label("No forge account linked yet. Connect gh/glab or paste a provider handle to restore reports across reinstalls (GitHub, GitLab, Bitbucket, Codeberg/Forgejo, SourceHut).",
            LabelStyle.caption).wrap(true).width(Length.percent(100));
    }
    kids ~= hintSurface(
        VStack(
            Label("Connected VCS Accounts & Cross-Reinstall Sync", LabelStyle.headline).margin(0),
            HStack(accBadges).spacing(6).flexWrap(FlexWrap.Wrap).alignItems(AlignItems.Center).width(Length.percent(100))
        ).spacing(6).padding(12).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true, 8f
    );

    if (!catalog.entries.length)
    {
        kids ~= hintSurface(
            Label("No cached performance reports on this machine yet.", LabelStyle.secondary)
                .wrap(true).padding(14).width(Length.percent(100)),
            SurfaceRole.muted, false, 8f
        );
    }
    else
    {
        foreach (ref e; catalog.entries)
        {
            const rid = e.reportId;
            const issueUrl = e.publishedIssueUrl;
            const shotPath = e.screenshotPath;

            Widget[] tags = [
                Label(e.title.length ? e.title : e.zoneId, LabelStyle.headline).margin(0),
                Badge(anomalyBadgeText(e.anomalyKind), BadgeVariant.destructive),
                Badge(attributionBadgeLabel(e.attribution),
                    e.attribution == FaultAttribution.likelyHardwareOrDriver ? BadgeVariant.destructive : BadgeVariant.outline),
                Badge(e.submissionStatus, BadgeVariant.secondary),
            ];
            if (e.forgeProvider.length && e.forgeProvider != "none")
                tags ~= Badge(e.forgeProvider, BadgeVariant.outline);

            Widget[] rKids = [
                HStack(tags).spacing(6).flexWrap(FlexWrap.Wrap).alignItems(AlignItems.Center),
                Label("App: " ~ (e.appName.length ? e.appName : "unknown")
                    ~ " · Elapsed: " ~ formatLoadElapsed(e.totalMs)
                    ~ (e.linkedAccountHandle.length ? (" · Account: @" ~ e.linkedAccountHandle) : ""),
                    LabelStyle.caption).wrap(true).width(Length.percent(100)),
            ];
            if (e.summary.length)
                rKids ~= Label(e.summary, LabelStyle.secondary).wrap(true).width(Length.percent(100));

            if (issueUrl.length)
            {
                const openCb = actions.onOpenIssueUrl;
                rKids ~= HStack(
                    VectorIcon(lucideExternalLink(), 12f),
                    Hyperlink("Open published issue", () @safe {
                        if (openCb !is null) openCb(issueUrl);
                    }, LabelStyle.caption, true)
                ).spacing(5).alignItems(AlignItems.Center);
            }

            if (e.screenshotState == ScreenshotApprovalState.pendingApproval)
            {
                const appCb = actions.onApproveScreenshot;
                const rejCb = actions.onRejectScreenshot;
                const prvCb = actions.onPreviewScreenshot;
                Widget[] shotBtns = [
                    StyledButton("Approve & Attach Screenshot", ButtonVariant.accent, () @safe {
                        if (appCb !is null) appCb(rid);
                    }, appCb is null).anchorId("catalog.approve." ~ rid),
                    StyledButton("Discard Screenshot", ButtonVariant.destructive, () @safe {
                        if (rejCb !is null) rejCb(rid);
                    }, rejCb is null).anchorId("catalog.reject." ~ rid),
                ];
                if (prvCb !is null && shotPath.length)
                {
                    shotBtns ~= StyledButton("Preview", ButtonVariant.bordered, () @safe {
                        prvCb(rid, shotPath);
                    }).anchorId("catalog.preview." ~ rid);
                }
                rKids ~= hintSurface(
                    VStack(
                        Label("Quarantined post-load screenshot", LabelStyle.headline).margin(0),
                        Label("Captured after the loading screen disappeared. Not uploaded until approved.",
                            LabelStyle.caption).wrap(true).width(Length.percent(100)).margin(0),
                        HStack(shotBtns).spacing(6).flexWrap(FlexWrap.Wrap).width(Length.percent(100))
                    ).spacing(6).padding(10).width(Length.percent(100)).alignItems(AlignItems.Stretch),
                    SurfaceRole.alertInfo, true, 8f
                );
            }
            else if (e.screenshotState == ScreenshotApprovalState.approved)
            {
                rKids ~= Badge("Screenshot approved for upload", BadgeVariant.accent);
            }

            if (e.userNotes.length)
            {
                Widget[] notes;
                foreach (n; e.userNotes)
                    notes ~= Label("Note: " ~ n, LabelStyle.caption).wrap(true).width(Length.percent(100));
                rKids ~= hintSurface(
                    VStack(notes).spacing(2).paddingXY(8, 6).width(Length.percent(100)).alignItems(AlignItems.Stretch),
                    SurfaceRole.muted, false, 6f
                );
            }

            Widget[] actRow;
            if (actions.onAugmentReport !is null)
            {
                const augCb = actions.onAugmentReport;
                actRow ~= StyledButton("Add Feedback", ButtonVariant.bordered, () @safe {
                    augCb(rid);
                }).anchorId("catalog.augment." ~ rid);
            }
            if (actions.onAssociateAccount !is null)
            {
                const assocCb = actions.onAssociateAccount;
                actRow ~= StyledButton("Associate With Account", ButtonVariant.plain, () @safe {
                    assocCb(rid);
                }).anchorId("catalog.associate." ~ rid);
            }
            if (actRow.length)
                rKids ~= HStack(actRow).spacing(6).flexWrap(FlexWrap.Wrap).width(Length.percent(100));

            kids ~= hintSurface(
                VStack(rKids).spacing(6).padding(14).width(Length.percent(100)).alignItems(AlignItems.Stretch),
                SurfaceRole.card, true, 10f
            );
        }
    }

    return VStack(kids).spacing(12).padding(14).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

// ---------------------------------------------------------------------------
// Unit tests
// ---------------------------------------------------------------------------

unittest
{
    import dew.inspect : auditLayout, LayoutIssueKind;
    import dui.app : DuiApp;

    LoadRegistry reg;
    reg.policy.delayShowMs = 200;
    reg.policy.slowThresholdMs = 1000;
    reg.policy.minSamples = 3;
    reg.configure("sec-ui", parseGitConfigVcsMetadata("[remote \"origin\"]\nurl = https://github.com/acme/sec-ui.git\n"));
    foreach (_; 0 .. 3)
        reg.recordMeasured("history", 7200, null, false, "Protection History");

    reg.beginTrace("history", "Protection History", LoadingScope.dataZone, false);
    reg.pushStep("history", "Connected to security daemon");
    reg.pushStep("history", "Querying protection events…");
    reg.setTraceElapsedForTest("history", 2100);
    auto snap = reg.snapshot("history");

    string openedUrl;
    ContextualLoadingOptions opts;
    opts.onOpenReportUrl = (string url) @safe { openedUrl = url; };

    DuiApp app;
    app.init((ref UiBuilder ui) => DataZoneLoader(
        Label("Protection History", LabelStyle.title1),
        snap,
        Label("Ready content", LabelStyle.body),
        opts
    ), new SoftwareBackend(640, 480));
    app.dew.resize(640, 480);
    app.frame();

    // Static header stays visible, step lines appear, warning & report link render cleanly!
    bool sawHeader, sawStep, sawWarning, sawLink;
    float lx = 0, ly = 0, lw = 0, lh = 0;
    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.text == "Protection History") sawHeader = true;
        if (n.text == "Querying protection events…") sawStep = true;
        if (n.text == "Performance notice — automatic loading screen") sawWarning = true;
        if (n.kind == NodeKind.Button && n.text == "Report slow load to developer")
        {
            sawLink = true;
            lx = n.x; ly = n.y; lw = n.w; lh = n.h;
        }
    }
    assert(sawHeader && sawStep && sawWarning && sawLink);

    // Clicking the report link invokes callback with sanitized VCS issue URL!
    assert(app.tap(lx + lw * 0.5f, ly + lh * 0.5f));
    assert(openedUrl == "https://github.com/acme/sec-ui/issues");

    // Verify no right-edge text overflow in dark mode too
    app.theme.reset(ThemeMode.dark);
    app.frame();
    auto issues = auditLayout(app.dew.ui.store, app.dew.root, app.dew.list);
    foreach (ref iss; issues)
        assert(iss.kind != LayoutIssueKind.textOverflowRight, iss.detail);

    // Microservice component slot renders compactly without crashing
    reg.beginTrace("feed", "Threat Feed", LoadingScope.componentSlot, true);
    reg.pushStep("feed", "Fetching ruleset…");
    reg.setTraceElapsedForTest("feed", 600);
    auto slotSnap = reg.snapshot("feed");
    DuiApp slotApp;
    slotApp.init((ref UiBuilder ui) => MicroserviceSlotLoader("Threat Feed", slotSnap, Label("Feed OK")),
        new SoftwareBackend(360, 260));
    slotApp.dew.resize(360, 260);
    slotApp.frame();
    bool sawSlotStep;
    foreach (ref n; slotApp.dew.ui.store.nodes)
        if (n.text == "Fetching ruleset…") sawSlotStep = true;
    assert(sawSlotStep);
}

unittest
{
    import dew.inspect : auditLayout, LayoutIssueKind;
    import dui.app : DuiApp;

    SlowLoadIncident inc;
    inc.appName = "sec-ui";
    inc.zoneId = "feed";
    inc.title = "Threat Feed";
    inc.anomalyKind = AnomalyKind.statisticalSpike;
    inc.totalMs = 890;
    inc.baselineMedianMs = 42;
    inc.baselineP95Ms = 55;
    inc.summary = "Threat Feed took 890ms (statistical-spike, baseline median 42ms).";
    inc.steps = [LoadStep("s1", "Fetching ruleset…", LoadStepState.done, 890)];

    bool reported, copied, dismissed;
    LoadIncidentReportActions acts;
    acts.onExportAndReport = () @safe { reported = true; };
    acts.onCopySummary = () @safe { copied = true; };
    acts.onDismiss = () @safe { dismissed = true; };

    DuiApp app;
    app.init((ref UiBuilder ui) => LoadIncidentReportCard(inc, "incident.zip", acts),
        new SoftwareBackend(640, 480));
    app.dew.resize(640, 480);
    app.frame();

    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind == NodeKind.Button && n.text == "Export & Report to Developer")
            app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        else if (n.kind == NodeKind.Button && n.text == "Copy Summary")
            app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        else if (n.kind == NodeKind.Button && n.text == "Dismiss")
            app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
    }
    assert(reported && copied && dismissed);

    app.theme.reset(ThemeMode.dark);
    app.frame();
    auto issues = auditLayout(app.dew.ui.store, app.dew.root, app.dew.list);
    foreach (ref iss; issues)
        assert(iss.kind != LayoutIssueKind.textOverflowRight, iss.detail);
}

unittest
{
    import dew.inspect : auditLayout, LayoutIssueKind;
    import dui.app : DuiApp;

    MachineIdentity id;
    id.installId = "12345678-1234-4123-8123-1234567890ab";
    id.currentHardware.profileHash = "abcdef0123456789";
    id.changedFields = ["gpu_driver"];

    ReportCatalog cat;
    cat.accounts ~= ForgeAccountLink("github", "github.com", "amdphreak", "gh-cli", true);

    CachedReportEntry r;
    r.reportId = "rpt-1";
    r.appName = "sec-ui";
    r.zoneId = "history";
    r.title = "Protection History";
    r.anomalyKind = AnomalyKind.uiHang;
    r.attribution = FaultAttribution.likelyHardwareOrDriver;
    r.submissionStatus = "submitted";
    r.forgeProvider = "github";
    r.publishedIssueUrl = "https://github.com/acme/sec-ui/issues/42";
    r.totalMs = 4500;
    r.screenshotPath = "quarantine/history.png";
    r.screenshotState = ScreenshotApprovalState.pendingApproval;
    r.summary = "Stalled 4.5s after driver update.";
    cat.upsert(r);

    bool approved, rejected, resynced, openedPerf, openedIssue, augmented;
    LoadReportCatalogActions acts;
    acts.onApproveScreenshot = (string) @safe { approved = true; };
    acts.onRejectScreenshot = (string) @safe { rejected = true; };
    acts.onResyncAccounts = () @safe { resynced = true; };
    acts.onOpenPerfalyzer = () @safe { openedPerf = true; };
    acts.onOpenIssueUrl = (string) @safe { openedIssue = true; };
    acts.onAugmentReport = (string) @safe { augmented = true; };

    DuiApp app;
    app.init((ref UiBuilder ui) => LoadReportCatalogView(id, cat, acts),
        new SoftwareBackend(820, 720));
    app.dew.resize(820, 720);
    app.frame();

    foreach (ref n; app.dew.ui.store.nodes)
    {
        if (n.kind != NodeKind.Button) continue;
        if (n.text == "Approve & Attach Screenshot") app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        else if (n.text == "Discard Screenshot") app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        else if (n.text == "Resync From Account") app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        else if (n.text == "Run Perfalyzer Diagnostics") app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        else if (n.text == "Open published issue") app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
        else if (n.text == "Add Feedback") app.tap(n.x + n.w * 0.5f, n.y + n.h * 0.5f);
    }
    assert(approved && rejected && resynced && openedPerf && openedIssue && augmented);

    app.theme.reset(ThemeMode.dark);
    app.frame();
    auto issues = auditLayout(app.dew.ui.store, app.dew.root, app.dew.list);
    foreach (ref iss; issues)
        assert(iss.kind != LayoutIssueKind.textOverflowRight, iss.detail);
}
