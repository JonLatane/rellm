import SwiftUI

/// Splash, then the native tab bar over the server's native pages.
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let dark = colorScheme == .dark
        let palette = model.palette(dark: dark)
        let theme = AppTheme(branding: model.branding, dark: dark)
        ZStack {
            if model.phase == .ready {
                MediaAuthorization(session: model.session) {
                    MainTabs(palette: palette, dark: dark, preferences: model.session.preferences)
                }
                    .modifier(PolicyPrompt(session: model.session, dark: dark))
                    .environmentObject(model.session)
                    .environment(\.appTheme, theme)
                    .transition(.opacity)
            }
            if model.phase == .splash {
                SplashView(palette: palette, logo: model.logo(dark: dark), name: model.shortName)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .background(palette.primary.color.ignoresSafeArea())
        #if targetEnvironment(macCatalyst)
            // The Mac version's window never gets smaller than a phone-sized page.
            .frame(minWidth: 420, minHeight: 560)
        #endif
        .task { await model.start() }
        .onAppear { ScreenshotMode.sizeWindow() }
        .onChange(of: scenePhase) { _, phase in
            model.session.inbox.isActive = phase == .active
            if phase == .active {
                Task {
                    await model.refreshIfStale()
                    await model.session.inbox.refresh()
                    await model.session.checkPolicies()
                    await model.session.keepSessionsAlive()
                }
            }
        }
    }
}

/// The app's navigation: each tab's page side by side (created when first shown, then kept, so switching never loses
/// your place), sliding left and right as the selection changes, under the native Liquid Glass bar
/// (`NativeNavigationBar`). Tabs, their titles and icons come from the server's navigation settings.
private struct MainTabs: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: NativeSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let palette: BrandPalette
    let dark: Bool
    /// Observed so that switching "In-App Browser" adds and takes away its page and button at once.
    @ObservedObject var preferences: UserPreferences
    /// The last server tab shown, to go to when something is opened from the browser that belongs on a tab.
    @State private var lastTab = "home"

    /// The screens (Messages, Starred) that exist: each from when something opens it until just after the reader has gone elsewhere
    /// (so it is still there to slide out).
    @State private var openScreens: Set<AppScreen> = []

    /// The pages side by side: the server's tabs, then the in-app browser while it is on, then Messages and Starred while open.
    private var pageItems: [AppTabItem] { model.tabItems + extraItems(screens: openScreens) }
    /// The bars' icons for the pages that aren't server tabs. Messages and Starred have one only while they are the page shown.
    private var barExtras: [AppTabItem] { extraItems(screens: AppTabItem.screen(id: selection).map { [$0] } ?? []) }
    private func extraItems(screens: Set<AppScreen>) -> [AppTabItem] {
        (preferences.inAppBrowser ? [AppTabItem.browser] : []) + AppScreen.allCases.filter(screens.contains).map { AppTabItem.screen($0) }
    }

    /// The audio queue and player, shared by every tab.
    @StateObject private var playback = PlaybackCenter()
    /// The open video, which outlives its viewer (Picture in Picture).
    @StateObject private var video = VideoCenter()
    /// The wide layout's sidebar (open or collapsed).
    @StateObject private var sidebar = SidebarState()
    /// The keyboard shortens the popovers, which sit over everything.
    @StateObject private var keyboard = KeyboardObserver()
    /// How far down the Duo's side strip the system's status area reaches (Live Activities make it longer), for the column's top room.
    @StateObject private var statusArea = StatusAreaProbe()
    /// The Duo strip's back button: which tabs have pages pushed, and how to go back. Plain `@State`, not observed here (a push or
    /// pop must not rebuild every page); the views that read it observe it.
    @State private var stripBack = StripBack()
    /// The bottom safe-area inset (home indicator) as last seen without the keyboard up.
    @State private var restingSafeBottom: CGFloat = 0
    private static let restingInsetLimit: CGFloat = 60
    /// The bottom safe-area inset as a probe behind the whole app reads it (that view, unlike the content, doesn't ignore the keyboard's
    /// safe area), when it is more than any home indicator's: the keyboard's height, or 0.
    @State private var probedKeyboard: CGFloat = 0

    @State private var selection = "home"
    /// A tab chosen that was never built, selected a moment after it is (see `choose`); nil once decided or overtaken.
    @State private var pendingChoice: String?
    /// A sideways swipe between tabs in progress: how far the pages are dragged (`TabSwipeRecognizer`). Held in `@State` as a plain
    /// reference -- never `@StateObject`/`@ObservedObject` here -- so this view does *not* re-run its body for every touch sample:
    /// only `TabDragOffset`, which reads it, does. (Re-running `MainTabs.body` per touch rebuilt every `TabPage`, whose closure
    /// inputs SwiftUI can't compare, which is what made following the finger choppy while the release animation, run by the render
    /// server, stayed smooth.)
    @State private var drag = TabDragState()
    /// Dragging along a tab bar (press, hold, slide) to change tabs: the bars gesture, `pages` says what it moves. Plain `@State`
    /// like `drag` -- this view doesn't observe it, the bars do.
    @State private var scrub = TabScrub()
    /// Tabs that have been shown: their pages exist (and keep their state) from then on.
    @State private var visited: Set<String> = ["home"]
    /// Tabs with a page pushed over their first one (a post, a profile): swiping sideways there is the back gesture's, not the tabs'.
    @State private var pushedTabs: Set<String> = []
    /// What each tab's first page has in its top bar, for the chips drawn over the pages (`barChips`).
    @State private var barAccessories: [String: BarChips] = [:]
    @Environment(\.appTheme) private var theme
    /// The Messages / Starred popover is built and kept (glass and all) while closed, so it opens at once; `panelKind` is the
    /// one it shows (the last opened), and `panelContent` the one whose page is built inside it -- only from just after it
    /// opens until just after it closes, so the pages don't sit in memory (nor load) while closed.
    @State private var panelKind: TopPanelKind = .messages
    @State private var panelContent: TopPanelKind?
    @State private var panelContentTask: Task<Void, Never>?

    var body: some View {
        // The container respects the safe area, so *it* knows the home indicator's and the status bar's heights; what is drawn
        // inside it doesn't (full-bleed: the pages scroll under the status bar, under the top bar and under the floating bar).
        // The top bars leave room for the status bar themselves (`statusInset`) and paint over it, so what scrolls under it
        // shows through there as it does under the rest of the bar.
        GeometryReader { container in
            // While the keyboard is up the system reports *it* as the bottom safe area (hundreds of points), which would make
            // everything laid out from `safeBottom` -- the bar's room, the popovers' heights -- count the keyboard a second time
            // (the Messages popover collapsed to nothing while typing a reply). So the home indicator's inset is the last one
            // seen without a keyboard; no real home-indicator inset is anywhere near `restingInsetLimit`.
            // (And the keyboard's safe-area inset, read by a probe that doesn't ignore it -- `keyboardProbe` -- is a second reading, for a
            // device where the notification's frame wasn't taken for a docked keyboard: the larger of the two is used.)
            let keyboardHeight = max(keyboard.height, probedKeyboard)
            let safeBottom = keyboardHeight > 0 ? restingSafeBottom : container.safeAreaInsets.bottom
            // The iPhone Duo keeps a strip at one side edge for the system's status -- the right in portrait, the right or the
            // left in landscape, by which way it is turned: the tabs go there (`NativeSideNavigationBar`), clear of the pages, on
            // the closed screen and on the open one in landscape (which gets no sidebar). The open Duo held upright keeps its
            // bottom bar.
            let nav = NavBarMetrics.navigation(
                windowSize: container.size,
                leadingInset: container.safeAreaInsets.leading,
                trailingInset: container.safeAreaInsets.trailing,
                placement: statusArea.placement, knownStrip: statusArea.knownStrip, openLayout: statusArea.openLayout)
            let stripSide = nav.stripSide
            let onLeading = stripSide == .leading
            // A strip the system draws is the window's own side inset, outside the container; in a split screen's other half there is
            // none, and the column takes `syntheticWidth` out of the window instead.
            let strip = nav.syntheticWidth > 0 ? nav.syntheticWidth : (onLeading ? container.safeAreaInsets.leading : container.safeAreaInsets.trailing)
            // The whole screen, safe areas and all, and the room the column leaves at its top and bottom edges.
            let screen = CGSize(
                width: container.size.width + container.safeAreaInsets.leading + container.safeAreaInsets.trailing,
                height: container.size.height + container.safeAreaInsets.top + safeBottom)
            let room = stripSide.map {
                nav.syntheticWidth > 0
                    ? NavBarMetrics.splitStripRoom(safeBottom: safeBottom)
                    : NavBarMetrics.sideStripRoom(screen: screen, side: $0, safeBottom: safeBottom, statusExtent: statusArea.extent)
            }
            // (A split screen's own strip is inside the container, at the pages' edge.)
            let bleed = BarBleed(
                leading: container.safeAreaInsets.leading + (onLeading ? nav.syntheticWidth : 0),
                trailing: container.safeAreaInsets.trailing + (onLeading ? 0 : nav.syntheticWidth))
            content(safeTop: container.safeAreaInsets.top, safeBottom: safeBottom, keyboardHeight: keyboardHeight, stripSide: stripSide, syntheticStrip: nav.syntheticWidth, forcesSidebar: nav.forcesSidebar, topStrip: nav.stripOnTop, bleed: bleed)
                .environment(\.statusInset, container.safeAreaInsets.top)
                .ignoresSafeArea(edges: [.top, .bottom])
                // (This overlay is the container's frame -- the safe area -- not the full-bleed one the content above is laid out
                // in, which `ignoresSafeArea` doesn't pass on to it: its bottom edge is `safeBottom` above the screen's, so the column
                // is placed from the screen's edges by offsetting it, and sized from the screen's height, not the container's.)
                .overlay(alignment: onLeading ? .bottomLeading : .bottomTrailing) {
                    if let room {
                        // The strip lies outside the safe area the pages respect: the column sits one strip's width past the
                        // container's edge on its side, between what the system draws (or the camera) at the top and bottom.
                        NativeSideNavigationBar(
                            items: model.tabItems, selection: tabSelection, palette: palette, dark: dark,
                            accountsOpen: session.accountsOpen, signedIn: session.isLoggedIn,
                            toggleAccounts: { withAnimation(Motion.panel) { session.accountsOpen.toggle() } },
                            stripWidth: strip,
                            maxHeight: max(0, screen.height - room.top - room.bottom),
                            // Over the Accounts card only its button stays live (it closes the card); under the Messages/Starred
                            // popover and an event preview nothing in the strip is touched, or read by VoiceOver.
                            tabsEnabled: !session.accountsOpen,
                            extras: barExtras,
                            back: stripBack,
                            // (A split screen's own column has no clock above it.)
                            backShift: nav.syntheticWidth > 0 ? 0 : NavBarMetrics.stripBackShift(screen: screen, side: onLeading ? .leading : .trailing),
                            scrub: scrub,
                            preferences: session.preferences,
                            accountCount: session.book.menuAccounts.count
                        )
                        .padding(onLeading ? .leading : .trailing, 4)
                        .offset(x: nav.syntheticWidth > 0 ? 0 : (onLeading ? -strip : strip), y: safeBottom - room.bottom)
                        .disabled(session.eventPreviews.isShowing || session.panel != nil)
                        .accessibilityHidden(session.eventPreviews.isShowing || session.panel != nil)
                    }
                }
                // Debug "Live Activity Guides": where the system says the status area ends (bar and occlusion regions), where detection
                // would put the column and where it is now (the fixed room) -- from the screen's top, which is `safeTop` above this
                // overlay's own.
                .overlay {
                    if statusArea.showsGuides, let room, let stripSide, nav.syntheticWidth == 0 {
                        let detected = statusArea.detectedExtent
                        let measured = detected.map {
                            NavBarMetrics.sideStripRoom(screen: screen, side: stripSide, safeBottom: safeBottom, statusExtent: $0).top
                        }
                        StatusGuides(lines: StatusGuides.lines(
                            reported: statusArea.reported, regionsBottom: StatusAreaGeometry.topRegions(statusArea.occlusions).map(\.maxY).max(),
                            fixedTop: room.top, measuredTop: measured, safeTop: container.safeAreaInsets.top))
                    }
                }
                // The strip draws the back button of pages pushed over a tab; without it they draw their own.
                .onChange(of: stripSide != nil, initial: true) { _, inStrip in stripBack.inStrip = inStrip }
                // The window changed size or place (a split screen's divider moved, the apps swapped sides): read where it is now.
                // measurement-ok: stored nowhere; asks for a reading that doesn't size the container.
                .onChange(of: container.size) { _, _ in statusArea.refresh() }
                // Seeing the strip's inset is how the app learns it is on a Duo (and how wide the strip is).
                // measurement-ok: `rememberDuoStrip` has a tolerance of its own.
                .onChange(of: max(container.safeAreaInsets.leading, container.safeAreaInsets.trailing), initial: true) { _, inset in
                    session.preferences.rememberDuoStrip(width: inset)
                }
                // measurement-ok: the container's own inset, which nothing laid out in it changes.
                .onChange(of: container.safeAreaInsets.bottom, initial: true) { _, inset in
                    if keyboard.height == 0 && inset <= Self.restingInsetLimit { restingSafeBottom = inset }
                }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // (The content above ignores the keyboard so a card is moved for it once, by hand; this view behind it doesn't, and just reads
        // how much of the bottom the system says the keyboard takes.)
        .background(keyboardProbe)
        // (The iOS 27.1 reserved regions, read for "Detect Live Activities" and its guides.)
        .background(ReservedRegionReader(probe: statusArea))
        .tint(palette.tint.color)
        .environment(\.tabNavigator, navigator)
        .environment(\.stripBack, stripBack)
        .environmentObject(playback)
        .environmentObject(video)
        // Links anywhere outside the tabs' own handlers (the Accounts panel, say) go to the in-app browser too, when it is on.
        .environment(\.openURL, OpenURLAction { url in model.openInBrowser(url) ? .handled : .systemAction })
        // One queue plays both: the audio player starts, stops and follows the video player.
        .onAppear {
            playback.video = video
            let brandings = session.serverBrandings
            video.streamsVideo = { [weak model] host in
                guard let model else { return false }
                return (host == model.session.mainHost ? model.branding : brandings.branding(for: host))?.streamsVideo ?? false
            }
        }
        .environmentObject(sidebar)
        .environmentObject(statusArea)
        // Only the Duo's strip reads it; every other layout never looks at what it reports.
        .task { await statusArea.run(preferences: session.preferences) }
        // An account that is its server's active one is played with the shared token, so a change to either set of tokens
        // refreshes both (`pinnedAccountAuthorizers` reads whichever is newer).
        .onChange(of: session.mediaAuthorizer, initial: true) { _, new in
            playback.authorizer = new
            playback.accountAuthorizers = session.pinnedAccountAuthorizers
        }
        // What was queued from another account's My Media plays with that account's own token, which is kept fresh while it is queued.
        .onChange(of: session.accountMediaTokens, initial: true) { _, _ in playback.accountAuthorizers = session.pinnedAccountAuthorizers }
        .onChange(of: playback.queueAccountIds) { old, new in
            for id in new.subtracting(old) { session.pinMediaAccount(id) }
            for id in old.subtracting(new) { session.unpinMediaAccount(id) }
        }
        .fullScreenCover(isPresented: video.presentation(in: .root)) {
            VideoViewer(center: video).environment(\.mediaAuthorizer, video.authorizer).environmentObject(playback)
        }
        .sheet(isPresented: $playback.showsFullPlayer) {
            PlayerSheet(playback: playback).environmentObject(playback).environmentObject(video).environment(\.appTheme, AppTheme(branding: model.branding, dark: dark))
        }
        .onChange(of: model.tabItems.map(\.id)) { _, ids in
            // The server changed its navigation and the selected tab is gone.
            if !ids.contains(selection) && selection != AppTabItem.browserID && AppTabItem.screen(id: selection) == nil { selection = "home" }
            // A tab that is gone takes its pushed page with it: if it comes back, its page is a fresh root. And its chips, which hold
            // on to the page's model.
            let kept = Set(ids + AppScreen.allCases.map(AppTabItem.screenID))
            pushedTabs.formIntersection(kept)
            barAccessories = barAccessories.filter { kept.contains($0.key) }
        }
        // The App Store screenshot job opens the app on the tab it wants (`ScreenshotMode`); nothing else sets this.
        .onChange(of: model.tabItems.map(\.id), initial: true) { _, _ in
            if let item = ScreenshotMode.item(in: model.tabItems), selection != item.id { selection = item.id }
        }
        // A link to one of the server's pages (`/audio`, `/events`...) asked for its tab -- the server's own, or one added for it.
        .onChange(of: model.requestedTab, initial: true) { _, id in
            guard let id, pageItems.contains(where: { $0.id == id }) else { return }
            model.requestedTab = nil
            withAnimation(.smooth) { choose(id) }
        }
        // ... and, if it asks, with the Accounts panel open (after the tab it chose has settled: choosing a tab closes the panels).
        .task {
            guard ScreenshotMode.opensAccountsPanel else { return }
            try? await Task.sleep(for: .seconds(3))
            withAnimation(Motion.panel) { session.accountsOpen = true }
        }
        // "In-App Browser" switched off: its page is gone.
        .onChange(of: preferences.inAppBrowser) { _, on in
            if !on && selection == AppTabItem.browserID { selection = "home" }
        }
        // Messages (its conversations too) and Starred have screens of their own. Anything else to push on a tab (a post tapped in a
        // popover, say) while the browser is shown: go back to a tab, which takes it. (`initial`: a notification that launched the
        // app may be waiting already.)
        .onChange(of: session.pendingRoute, initial: true) { _, route in
            guard let route else { return }
            if let screen = route.screen {
                openScreen(screen)
            } else if selection == AppTabItem.browserID { withAnimation(.smooth) { choose(lastTab) } }
        }
        .onChange(of: selection) { _, new in
            session.noteNavigation()
            let shownScreen = AppTabItem.screen(id: new)
            if new != AppTabItem.browserID && shownScreen == nil { lastTab = new }
            for screen in openScreens where screen != shownScreen { closeScreenSoon(screen) }
            visited.insert(new)
            pendingChoice = nil
            session.accountsOpen = false
            session.panel = nil
            session.eventPreviews.removeShown()
        }
        // The Accounts card and the Messages/Starred popovers never share the screen.
        .onChange(of: session.accountsOpen) { _, open in
            if open { withAnimation(Motion.panel) { session.panel = nil } }
        }
        .onChange(of: session.panel) { _, panel in
            if panel != nil { withAnimation(Motion.panel) { session.accountsOpen = false } }
            syncPanelContent(open: panel)
        }
        .sheet(item: $session.composer) { request in
            ComposerView(request: request)
        }
    }

    /// Builds the popover's page just after it starts to open (so the card's animation has the first frames to itself) and
    /// drops it a while after it has closed (so it fades out with its page in it).
    private func syncPanelContent(open panel: TopPanelKind?) {
        panelContentTask?.cancel()
        if let panel {
            panelKind = panel
            panelContentTask = Task {
                if panelContent == nil { try? await Task.sleep(for: .milliseconds(90)) }
                guard !Task.isCancelled else { return }
                // (Never inside `withAnimation`: a new page's first layout would animate too, its header sliding in from the
                // left. The card fades the finished page in itself, `PanelPageEntrance`.)
                panelContent = panel
            }
        } else {
            panelContentTask = Task {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                panelContent = nil
            }
        }
    }

    /// What the bars (and anything else a reader taps) select a tab through: see `choose`.
    private var tabSelection: Binding<String> { Binding(get: { selection }, set: { choose($0) }) }

    /// Selects a tab. A tab whose page was never built is built first, *outside* the slide's animation, and selected a moment
    /// later: built inside it, the page lays out while its width is being animated -- the Events calendar measures its width after
    /// it appears, so its columns grew from nothing to full width over the whole slide, every event re-laid out each frame.
    private func choose(_ id: String) {
        guard id != selection else { return }
        if visited.contains(id) {
            pendingChoice = nil
            selection = id
            return
        }
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) { visited.insert(id) }
        pendingChoice = id
        DispatchQueue.main.async {
            // Only if nothing has decided otherwise meanwhile: a newer choice or selection (`onChange(of: selection)` clears
            // this) or a navigation refresh that took the tab away (its fallback to Home must stand).
            guard pendingChoice == id, pageItems.contains(where: { $0.id == id }) else { return }
            pendingChoice = nil
            selection = id
        }
    }

    /// Shows the Messages or Starred screen (its page takes the route that asked for it, `TabPage.consumePendingRoute`).
    private func openScreen(_ screen: AppScreen) {
        // (A calendar preview tapped through on the way isn't covered by a page of its tab: it goes with the tab, like any other.)
        session.eventPreviews.stayed()
        var quiet = Transaction()
        quiet.disablesAnimations = true
        _ = withTransaction(quiet) { openScreens.insert(screen) }
        choose(AppTabItem.screenID(screen))
    }

    /// Takes a screen away once it has slid out, unless the reader is back on it by then. Never under a finger that is moving the
    /// pages: a scrub or a swipe lands on one of the pages it began with, which may be this one (and the others would jump).
    private func closeScreenSoon(_ screen: AppScreen) {
        let id = AppTabItem.screenID(screen)
        Task { @MainActor in
            // Half a second since it was left, or since the last scrub or swipe ended (the slide that follows one included).
            var still = 0
            while still < 5 {
                try? await Task.sleep(for: .milliseconds(100))
                guard selection != id, pendingChoice != id else { return }
                still = scrub.isScrubbing || TabSwipeGuard.swallowsTap ? 0 : still + 1
            }
            openScreens.remove(screen)
            visited.remove(id)
            barAccessories[id] = nil
            pushedTabs.remove(id)
            session.eventPreviews.reset(tab: id)
        }
    }

    /// What the Home strips' maximize buttons use: the tab the server gives a page, if it has one.
    private var navigator: TabNavigator {
        func tab(_ page: PredefinedPage) -> AppTabItem? { model.tabItems.first { $0.target == .page(page) } }
        return TabNavigator(
            canOpen: { tab($0) != nil },
            open: { page in
                guard let item = tab(page) else { return }
                withAnimation(.smooth) { choose(item.id) }
            })
    }

    private var keyboardProbe: some View {
        GeometryReader { probe in
            Color.clear
                .onChange(of: probe.safeAreaInsets.bottom, initial: true) { _, inset in
                    probedKeyboard = SettledMeasurement.settled(probedKeyboard, measured: inset > Self.restingInsetLimit ? inset : 0)
                }
        }
    }

    /// Narrow windows (a phone upright) get the floating bar at the bottom; wide ones (a Mac window, an iPad, a phone
    /// on its side) a collapsible sidebar on the left with the tabs at the top and the Accounts button at the bottom.
    private func content(safeTop: CGFloat, safeBottom: CGFloat, keyboardHeight: CGFloat, stripSide: NavBarMetrics.StripSide?, syntheticStrip: CGFloat, forcesSidebar: Bool, topStrip: Bool, bleed: BarBleed) -> some View {
        GeometryReader { proxy in
            let sideBar = stripSide != nil
            // (The Duo's side strip stands in for the sidebar at any width, so it is never "wide".)
            let wide = forcesSidebar || (proxy.size.width >= NavBarMetrics.sidebarMinWidth && !sideBar)
            // The Accounts card sits beside the Accounts button: at the left with the sidebar's or a left-hand strip's, else the right.
            let cardLeading = wide || stripSide == .leading
            // With no bar along the bottom (the sidebar, or the Duo's side bar) only the home indicator's room is left under the pages.
            let bottomClear = wide || sideBar
            // The sidebar is always there in a wide window, open or folded to its icons.
            let sidebarShown = wide
            let sidebarWidth = sidebar.isExpanded ? NavBarMetrics.sidebarWidth : NavBarMetrics.sidebarCollapsedWidth
            let column: CGFloat = sidebarShown ? sidebarWidth + 16 : 0
            // (The pages run under the sidebar, so their top bars don't move with it: `sideColumn`.)
            let pageSize = CGSize(width: proxy.size.width - syntheticStrip, height: proxy.size.height)
            // Where the sidebar and the Messages/Starred popover start from: under the top bars' row -- and, where that is in the
            // system's strip, under the strip too. Nothing with a scroll view or a navigation stack in it may start inside the top
            // safe area: the system stretches those up to the screen's top, so the sidebar's list lay (unseen) over its own fold
            // button and took its taps, and the popover's header sat above its card.
            let barBottom = topStrip
                ? max(safeTop, TopBarMetrics.stripRowTop(statusInset: safeTop) + TopBarMetrics.height)
                : safeTop + TopBarMetrics.height
            // What the bottom of a scrolling page leaves free: the floating bar (narrow) or just the home indicator.
            let inset = bottomClear ? safeBottom + 12 : PageInsets.bottom(safeBottom: safeBottom)
            let lift = bottomClear ? safeBottom + 8 : NavBarMetrics.top(safeBottom: safeBottom) + 8
            // The Accounts card's side margins, and so the room it has: the pages' width less both.
            let cardMargin: CGFloat = wide ? 8 : NavBarMetrics.horizontalPadding
            ZStack(alignment: .topLeading) {
                ZStack(alignment: wide ? .bottomLeading : .bottom) {
                    pages(size: pageSize, barInset: inset, column: column, barBottom: barBottom, bleed: bleed, syntheticLeading: stripSide == .leading ? syntheticStrip : 0)
                        .environment(\.barBleed, bleed)
                        .environment(\.sideColumn, column)
                        .environment(\.sidebarDrag, sidebar.drag)
                    // (Always built, and shown by fading and scaling, so opening it is just that animation.)
                    let accountsOpen = session.accountsOpen
                    Color.black.opacity(accountsOpen ? 0.25 : 0)
                        .ignoresSafeArea()
                        .onTapGesture { withAnimation(Motion.panel) { session.accountsOpen = false } }
                        .allowsHitTesting(accountsOpen)
                        .accessibilityHidden(true)
                    // A card above the Accounts button, never the full screen: bottom right over the bar, or (wide)
                    // bottom left beside the sidebar's Accounts button. The panel itself handles swiping it away.
                    HStack {
                        if !cardLeading { Spacer(minLength: 0) }
                        AccountsPanel(
                            maxHeight: max(0, proxy.size.height - (keyboardHeight > 0 ? keyboardHeight + 8 : (bottomClear ? safeBottom + 8 : NavBarMetrics.top(safeBottom: safeBottom))) - safeTop - 80),
                            // With the keyboard up: the room between the status bar and the keyboard -- the card may need more (see `LiftedCardLayout`) and reach past the top.
                            keyboardRoom: keyboardHeight > 0 ? max(0, proxy.size.height - keyboardHeight - 8 - safeTop - 12) : nil,
                            // (Never wider than the pages: the Duo's closed screen upright is only ~357 pt of room beside its strip.)
                            availableWidth: max(0, pageSize.width - column - 2 * cardMargin),
                            isOpen: accountsOpen
                        ) {
                            withAnimation(Motion.panel) { session.accountsOpen = false }
                        }
                        if cardLeading { Spacer(minLength: 0) }
                    }
                    .padding(.horizontal, cardMargin)
                    .padding(.leading, column)
                    .modifier(SidebarShift(drag: sidebar.drag))
                    // (The keyboard covers the bar; the card -- its fields and buttons are pinned at the bottom -- rides above it.)
                    .padding(.bottom, keyboardHeight > 0 ? keyboardHeight + 8 : lift)
                    .animation(.smooth(duration: 0.25), value: keyboardHeight)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .scaleEffect(accountsOpen ? 1 : 0.85, anchor: cardLeading ? .bottomLeading : .bottomTrailing)
                    .allowsHitTesting(accountsOpen)
                    .accessibilityHidden(!accountsOpen)
                    // The Messages / Starred popover: drops from the top bar like the Create menu does, over the app, on glass.
                    // Touching anywhere outside it closes it (so it has no close button of its own).
                    // (The card is always built -- glass, shadow and all -- and shown by fading and scaling, so it opens at once; only
                    // its page is built after it has begun to open, and dropped a moment after it closes: `panelContent`.)
                    Group {
                        let panelOpen = session.panel != nil
                        let panel = panelKind
                        Color.black.opacity(panelOpen ? 0.25 : 0)
                            .ignoresSafeArea()
                            .onTapGesture { withAnimation(Motion.panel) { session.panel = nil } }
                            .allowsHitTesting(panelOpen)
                            .accessibilityHidden(true)
                        // Just below the top bar's title row (the status bar's room, then its row). The card drops over the bar's
                        // Countabilibar, when the page has one, rather than under it: it is in front of the whole bar, and so keeps the
                        // room (with the keyboard up, the room above the keyboard).
                        let top = barBottom + 2
                        // Room is left below it and to its left (`PanelMargins`) -- touching there closes it.
                        // What sits in front of the card at the bottom: the bar and, when something plays, the mini player.
                        let chrome = (bottomClear ? safeBottom + 12 : NavBarMetrics.top(safeBottom: safeBottom) + 12) + (playback.showsMiniPlayer ? 64 : 0)
                        // With the keyboard up it covers that chrome, so the card just stops above the keyboard -- unless the keyboard
                        // (or its accessory bar) is too short to cover it all, when the card stops above what is left showing.
                        let bottom = keyboardHeight > 0 ? max(8, chrome + 8 - keyboardHeight) : chrome + PanelMargins.bottom
                        // Never taller than the room above the keyboard: its reply box (which doesn't make room itself, see
                        // `clearsKeyboard`) would otherwise sit behind it in a short window. Without a keyboard the card keeps a
                        // usable minimum.
                        let room = proxy.size.height - top - bottom - keyboardHeight
                        TopPanelCard(
                            kind: panel, content: panelContent, isOpen: panelOpen, maxHeight: keyboardHeight > 0 ? max(100, room) : max(220, room),
                            close: { withAnimation(Motion.panel) { session.panel = nil } },
                            maximize: {
                                session.pendingRoute = panel == .messages ? .messages : .starred
                                withAnimation(Motion.panel) { session.panel = nil }
                            },
                            maximizeRoute: { route in
                                session.pendingRoute = route
                                withAnimation(Motion.panel) { session.panel = nil }
                            }
                        )
                        .environment(
                            \.openRoute,
                            { route in
                                session.pendingRoute = route
                                withAnimation(Motion.panel) { session.panel = nil }
                            }
                        )
                        .environment(
                            \.openURL,
                            OpenURLAction { url in
                                if let route = session.route(for: url) {
                                    session.pendingRoute = route
                                    withAnimation(Motion.panel) { session.panel = nil }
                                    return .handled
                                }
                                return model.openInBrowser(url) ? .handled : .systemAction
                            }
                        )
                        // (It grows and shrinks with the keyboard instead of jumping.)
                        .animation(Motion.smooth(duration: 0.25), value: keyboardHeight)
                        .padding(.top, top)
                        .padding(.leading, PanelMargins.leading + column)
                        .padding(.trailing, 12)
                        // Beside the buttons, which are at the right: the card hangs from them.
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        // (From its own top edge, so it is never above `top`, in the top safe area, while it grows.)
                        .scaleEffect(panelOpen ? 1 : 0.88, anchor: UnitPoint(x: panel == .messages ? 0.74 : 0.88, y: top / max(proxy.size.height, 1)))
                        .allowsHitTesting(panelOpen)
                        .accessibilityHidden(!panelOpen)
                    }
                    // Under the Accounts card it would sit on the card's last rows; it comes back when the card closes.
                    if playback.showsMiniPlayer && !session.accountsOpen {
                        MiniPlayer(playback: playback)
                            .padding(.horizontal, wide ? 12 : NavBarMetrics.horizontalPadding)
                            .padding(.leading, column)
                            .modifier(SidebarShift(drag: sidebar.drag))
                            .padding(.bottom, lift)
                    }
                    VideoMiniWindow(video: video, progress: video.progress, playback: playback, covered: session.accountsOpen || session.panel != nil)
                        .padding(.trailing, wide ? 12 : NavBarMetrics.horizontalPadding)
                        .padding(.bottom, lift)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    if !wide && !sideBar {
                        NativeNavigationBar(
                            items: model.tabItems, selection: tabSelection, palette: palette, dark: dark,
                            accountsOpen: session.accountsOpen, signedIn: session.isLoggedIn,
                            toggleAccounts: { withAnimation(Motion.panel) { session.accountsOpen.toggle() } },
                            extras: barExtras,
                            scrub: scrub
                        )
                        .padding(.bottom, NavBarMetrics.bottomPadding(safeBottom: safeBottom))
                    }
                }
                .frame(width: pageSize.width, height: pageSize.height)
                if sidebarShown {
                    NativeSidebar(
                        items: model.tabItems, selection: tabSelection, palette: palette, dark: dark,
                        accountsOpen: session.accountsOpen, signedIn: session.isLoggedIn,
                        toggleAccounts: { withAnimation(Motion.panel) { session.accountsOpen.toggle() } },
                        extras: barExtras,
                        expanded: sidebar.isExpanded,
                        state: sidebar,
                        swipes: { session.panel == nil && !session.eventPreviews.isShowing }
                    )
                    .padding(.horizontal, 8)
                    .padding(.top, barBottom + 4)
                    .padding(.bottom, max(safeBottom, 8))
                    .disabled(session.eventPreviews.isShowing)
                    // (Nor reachable by VoiceOver under a preview or the Messages/Starred popover, which is modal.)
                    .accessibilityHidden(session.eventPreviews.isShowing || session.panel != nil)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            // (Room for the column of a split screen's strip-less half: the column itself is drawn over it, in the overlay.)
            .padding(stripSide == .leading ? .leading : .trailing, syntheticStrip)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
            // Over the whole layout, the sidebar too, which sits out (no taps, no VoiceOver) while a preview is open.
            .overlay { eventPreviewOverlay(safeTop: safeTop, safeBottom: safeBottom, stripSide: stripSide, syntheticStrip: syntheticStrip) }
            .environment(\.barsInTopStrip, topStrip)
            .environment(\.topStripStatusWidth, NavBarMetrics.topStripReserve(statusArea.trailing))
            .environment(\.showsSidebarButton, sidebarShown)
            .animation(reduceMotion ? nil : .smooth, value: sidebarShown)
            .animation(reduceMotion ? nil : .smooth, value: sidebar.isExpanded)
        }
    }

    /// The Events calendar's preview of a tapped event, with its neighbors to either side, over everything (the tab bar too).
    /// One tapped through to a page stays, hidden and with its scroll positions, until that page is left (`PageOverlays`).
    @ViewBuilder
    private func eventPreviewOverlay(safeTop: CGFloat, safeBottom: CGFloat, stripSide: NavBarMetrics.StripSide?, syntheticStrip: CGFloat) -> some View {
        ForEach(session.eventPreviews.entries) { entry in
            let preview = entry.item
            let id = entry.id
            let covered = entry.isCovered
            EventPreviewOverlay(preview: preview, safeTop: safeTop, safeBottom: safeBottom, close: { closeEventPreview(id) })
                // (The system's own strip is a side safe-area inset the overlay now respects; a split screen's strip-less half has none,
                // its column is drawn over `syntheticStrip` of room kept free here.)
                .padding(stripSide == .leading ? .leading : .trailing, syntheticStrip)
                .environment(
                    \.openRoute,
                    { route in
                        session.eventPreviews.leave(id)
                        session.pendingRoute = route
                    }
                )
                .environment(
                    \.openURL,
                    OpenURLAction { url in
                        // A link under the finger of a pull-down isn't a tap (see `TabSwipeGuard`).
                        if TabSwipeGuard.swallowsTap { return .handled }
                        if let route = session.route(for: url) {
                            session.eventPreviews.leave(id)
                            session.pendingRoute = route
                            return .handled
                        }
                        return model.openInBrowser(url) ? .handled : .systemAction
                    }
                )
                // Under a page it is neither seen nor touched, and nothing in it plays.
                .environment(\.tabIsSelected, !covered)
                .environment(\.tabIsFront, !covered)
                .opacity(covered ? 0 : 1)
                .allowsHitTesting(!covered)
                .accessibilityHidden(covered)
                .animation(Motion.reduced ? nil : .easeOut(duration: 0.2), value: covered)
                // One view per opening: a preview opened while the last is still fading out sits beside it (the "A/B" of the two)
                // instead of reviving the dying view with its old state.
                .id(id)
                // (It grows out of the tapped chip itself on appearing, so it needs no transition then; leaving, it fades and takes
                // no touches, so the next event can be tapped at once.)
                .transition(Motion.reduced ? .identity : .asymmetric(insertion: .identity, removal: AnyTransition(EventPreviewDismissal())))
        }
    }

    /// Closes the preview `id` -- and only that one. The overlay's delayed retries (`finishClosing`) and a link tapped in a card
    /// that is already fading out must never close the preview opened after it.
    private func closeEventPreview(_ id: UUID) {
        // (Not one that is waiting under a page: a delayed retry of its own close must not take it.)
        guard session.eventPreviews.entries.contains(where: { $0.id == id && !$0.isCovered }) else { return }
        withAnimation(Motion.smooth(duration: 0.2)) { session.eventPreviews.close(id) }
    }

    private func pages(size: CGSize, barInset: CGFloat, column: CGFloat, barBottom: CGFloat, bleed: BarBleed, syntheticLeading: CGFloat) -> some View {
        let items = pageItems
        let selected = items.firstIndex { $0.id == selection } ?? 0
        // Something laid over the whole app: the page under it is still mounted (and selected), but nobody is reading it.
        let covered = session.panel != nil || session.accountsOpen || session.eventPreviews.isShowing
        // What a scrub along a tab bar moves (nil, so the bars only take taps, while Debug's "Drag Between Tabs" is off or something
        // covers the pages -- the bottom bar sits above the Accounts card and the popovers, and must not move the pages under them). The pages
        // follow the finger through `drag`, as a swipe does; releasing lands on a tab through the same slide as a swipe's.
        scrub.driver = session.preferences.scrubsTabs && items.count > 1 && !covered
            ? TabScrub.Driver(
                ids: items.map(\.id), selected: selection,
                follow: { fraction in
                    let width = max(size.width, 1)
                    let clamped = min(max(fraction, 0), CGFloat(items.count - 1))
                    // Past the first or last tab the pages resist, as under a swipe.
                    drag.set(-(clamped - CGFloat(selected)) * width + rubberBand(-(fraction - clamped) * width, limit: width))
                },
                prepare: { index in
                    // The pages either side may never have been shown: have them ready as they slide in.
                    for neighbor in [index - 1, index, index + 1] where items.indices.contains(neighbor) {
                        if !visited.contains(items[neighbor].id) { visited.insert(items[neighbor].id) }
                    }
                },
                settle: { index, landed in
                    guard let index else {
                        withAnimation(Motion.smooth(duration: 0.25)) { drag.set(0) }
                        return
                    }
                    let id = items[index].id
                    // (Main-actor isolated by name: a local function doesn't pick the enclosing closure's isolation up on its own.)
                    @MainActor func land() {
                        withAnimation(Motion.smooth(duration: 0.34)) {
                            drag.set(0)
                            // (A page taken away since the scrub began -- a navigation refresh -- can't be landed on.)
                            if pageItems.contains(where: { $0.id == id }) { selection = id }
                        }
                        // (The bar's highlight, held on the target until now, follows the selection from here.)
                        landed()
                    }
                    if visited.contains(id) {
                        land()
                    } else {
                        // (A flick can carry past the tabs that were made ready: build the page first, outside the slide.)
                        var quiet = Transaction()
                        quiet.disablesAnimations = true
                        _ = withTransaction(quiet) { visited.insert(id) }
                        DispatchQueue.main.async { MainActor.assumeIsolated { land() } }
                    }
                })
            : nil
        return ZStack {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Group {
                    if item.id == AppTabItem.browserID && (visited.contains(item.id) || item.id == selection) {
                        BrowserPage(model: model.browser, preferences: preferences, bottomInset: barInset + (playback.showsMiniPlayer ? 64 : 0))
                            .environment(\.tabIsSelected, item.id == selection)
                            .environment(\.tabIsFront, item.id == selection && !covered)
                    } else if item.id != AppTabItem.browserID && (visited.contains(item.id) || item.id == selection) {
                        TabPage(item: item, barInset: barInset, playerShown: playback.showsMiniPlayer, onPushedChange: { pushed in
                            if pushed { pushedTabs.insert(item.id) } else { pushedTabs.remove(item.id) }
                        }, onAccessoryChange: { accessory, expansion in
                            barAccessories[item.id] = accessory.map { BarChips(accessory: $0, expansion: expansion) }
                        })
                        .environment(\.tabIsSelected, item.id == selection)
                        .environment(\.stripTabItem, item)
                        .environment(\.tabIsFront, item.id == selection && !covered)
                        .mediaScope("tab:\(item.id)")
                    } else {
                        Color.clear
                    }
                }
                .frame(width: size.width, height: size.height)
                .offset(x: CGFloat(index - selected) * size.width)
                .allowsHitTesting(index == selected && !session.accountsOpen && session.panel == nil && !session.eventPreviews.isShowing)
                .accessibilityHidden(index != selected || covered)
            }
        }
        // (All the pages move together with the finger; see `TabDragOffset`.)
        .modifier(TabDragOffset(drag: drag))
        .frame(width: size.width, height: size.height)
        .clipped()
        .overlay(alignment: .topLeading) {
            if !bleed.isZero { barChips(items, selected: selected, covered: covered, pageWidth: size.width, top: barBottom, bleed: bleed, synthetic: syntheticLeading) }
        }
        .animation(reduceMotion ? nil : Animation.smooth(duration: 0.35), value: selection)
        // A sideways swipe drags the pages with the finger and, on release, settles on the nearest tab (a flick goes one tab
        // on). (A UIKit recognizer on the window: horizontal scrollers keep a drag that starts on them until they run out of
        // content, and what drags sideways itself says so with `blocksTabSwipe()`; see `TabSwipeRecognizer`.)
        .background(
            TabSwipeRecognizer(
                isEnabled: {
                    session.panel == nil && !session.accountsOpen && !session.eventPreviews.isShowing && !pushedTabs.contains(selection)
                },
                reservedBottom: barInset + (playback.showsMiniPlayer ? 64 : 0),
                reservedLeading: column,
                began: {
                    // The pages either side may never have been shown: have them ready as they slide in.
                    for neighbor in [selected - 1, selected + 1] where items.indices.contains(neighbor) {
                        visited.insert(items[neighbor].id)
                    }
                },
                changed: { x in
                    // Past the first or last tab the pages resist.
                    let atEdge = (x > 0 && selected == 0) || (x < 0 && selected == items.count - 1)
                    drag.set(atEdge ? rubberBand(x, limit: size.width) : x)
                },
                ended: { translation, velocity, isTrackpad in
                    // Where the pages would come to rest: the nearest tab to where they are, a decisive flick counting for
                    // more than where the finger happened to be.
                    let width = max(size.width, 1)
                    let projected = translation + velocity * 0.09
                    var step = Int((-projected / width).rounded())
                    step = max(-1, min(1, step))
                    if isTrackpad { step = TrackpadSwipe.page(translation: translation, velocity: velocity, width: width) }
                    let target = max(0, min(items.count - 1, selected + step))
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) {
                        drag.set(0)
                        if pageItems.contains(where: { $0.id == items[target].id }) { selection = items[target].id }
                    }
                },
                cancelled: {
                    // A touch the system took away (a call, a scroll that won) puts the pages back.
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { drag.set(0) }
                }))
    }

    /// The chips of the tabs' Countabilibars where they reach past the pages' edges (`BarBleed`), each over the room its page's
    /// top bar keeps for it: from one edge of the window to the other, and so under the control strip's tabs, which are drawn over
    /// all of this. They slide with the pages, a window's width apart, so a neighbor's never show in the strip. The layer ignores the
    /// side safe areas (a scroll view merely placed over one would inset its chips by it, on top of the margins they already have);
    /// `synthetic` is the room at the leading edge that isn't one, a split screen's own strip.
    private func barChips(_ items: [AppTabItem], selected: Int, covered: Bool, pageWidth: CGFloat, top: CGFloat, bleed: BarBleed, synthetic: CGFloat) -> some View {
        let width = pageWidth + bleed.leading + bleed.trailing
        return ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if let chips = barAccessories[item.id] {
                    // (A page pushed over the tab's first one covers its bar.)
                    let pushed = pushedTabs.contains(item.id)
                    let live = index == selected && !covered && !pushed
                    chips.accessory.view
                        .environment(\.barChipsPlace, .over(bleed))
                        .environment(\.countabilibarExpansion, chips.expansion)
                        .foregroundStyle(theme.onBar)
                        .tint(theme.onBar)
                        .frame(width: width, alignment: .leading)
                        .padding(.leading, -synthetic)
                        .offset(x: CGFloat(index - selected) * width)
                        .opacity(pushed ? 0 : 1)
                        .animation(Motion.smooth(duration: 0.2), value: pushed)
                        .allowsHitTesting(live)
                        .accessibilityHidden(!live)
                        .transition(.opacity)
                }
            }
        }
        .modifier(TabDragOffset(drag: drag))
        .padding(.top, top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea(.container, edges: .horizontal)
    }

    /// Drag distance beyond the end of the tabs: it follows the finger, ever more reluctantly.
    private func rubberBand(_ x: CGFloat, limit: CGFloat) -> CGFloat {
        let distance = abs(x)
        let eased = limit * 0.25 * (1 - 1 / (distance / (limit * 0.5) + 1))
        return x < 0 ? -eased : eased
    }
}

/// A tab's Countabilibar, and which of its sources is open.
private struct BarChips {
    let accessory: TopBarAccessory
    let expansion: CountabilibarExpansion
}

/// The room the Messages / Starred popover leaves free below and to the left of it, so there is somewhere to touch to close it.
private enum PanelMargins {
    static let leading: CGFloat = 44
    static let bottom: CGFloat = 56
}

/// Where a mention, a tapped name, post or event leads: pushed onto the tab's own stack.
@MainActor
private final class TabRouter: ObservableObject {
    @Published var path: [AppRoute] = []
}

/// One tab: a navigation stack in the server's colors, with the page the tab is for (and profiles pushed over it).
private struct TabPage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: NativeSession
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appTheme) private var theme
    @EnvironmentObject private var sidebar: SidebarState
    @Environment(\.tabIsSelected) private var tabIsSelected
    @StateObject private var router = TabRouter()
    /// The tab's first page has been scrolled under its top bar.
    @State private var scrolled = false
    /// The Messages or Starred screen rather than a server tab: its first page is that list, whose own buttons (New message) are in
    /// the bar in place of the one that opens the popover.
    private var screen: AppScreen? { AppTabItem.screen(id: item.id) }
    @State private var actions: AnyView?
    /// What the tab's first page has put in its top bar under the title row (its Countabilibar).
    @State private var accessory: TopBarAccessory?
    let item: AppTabItem
    /// How much of the page's bottom the bar (or just the home indicator) covers.
    let barInset: CGFloat
    /// The mini player sits over the bar, so the page's content ends a little higher.
    var playerShown = false
    /// Whether a page is pushed over the tab's first one (told whenever that changes).
    var onPushedChange: (Bool) -> Void = { _ in }
    /// Told what the tab's first page has in its top bar, whenever that changes, and which source is open in it.
    var onAccessoryChange: (TopBarAccessory?, CountabilibarExpansion) -> Void = { _, _ in }
    @StateObject private var expansion = CountabilibarExpansion()

    /// What a popover's "maximize" (or a tap inside one, or a link that opened the app) asked for: the selected tab shows it.
    private func consumePendingRoute() {
        guard let route = session.pendingRoute else { return }
        // Messages, its conversations and Starred are their own screens' alone, whichever page is selected (it may still be on its way in,
        // when it opens already on the conversation instead of pushing it).
        if let wanted = route.screen {
            guard screen == wanted else { return }
            let stack = route.screenStack
            session.pendingRoute = nil
            guard router.path != stack else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = !tabIsSelected
            withTransaction(transaction) { router.path = stack }
            return
        }
        guard tabIsSelected else { return }
        session.pendingRoute = nil
        // (Maximizing what is already open adds nothing.)
        guard router.path.last != route else {
            session.eventPreviews.stayed()
            return
        }
        // (A calendar preview this was tapped in waits for the stack to be this deep again.)
        session.eventPreviews.pushing(tab: item.id, depth: router.path.count)
        router.path.append(route)
    }

    /// The reader deleted their account: back to before its profile, or Home when the profile is this tab's own first page.
    private func leavePages(ofDeleted account: RellmAccount?) {
        guard let account else { return }
        // (Then the tab itself is the first page that is theirs: everything over it was opened from it.)
        guard item.target == .profile, tabProfile.isProfile(of: account, mainHost: session.mainHost) else {
            return router.path.leavePages(ofDeleted: account, mainHost: session.mainHost)
        }
        router.path.removeAll()
        if tabIsSelected { model.requestedTab = "home" }
    }

    /// The person a profile tab shows: its path is their name.
    private var tabProfile: ProfileRef { .rellm(username: item.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")), host: nil) }

    /// Pushes a page over this tab's -- or, for Messages, its conversations and Starred, has their own screen show it.
    private func push(_ route: AppRoute) {
        guard let wanted = route.screen else { return router.path.append(route) }
        // (On that screen a link to Messages goes back to its list: never a second list over a conversation.)
        if screen == wanted { router.path = route.screenStack } else { session.pendingRoute = route }
    }

    var body: some View {
        NavigationStack(path: $router.path) {
            page
                .errorPopoverHost()
                .clearingSideColumn()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.background.ignoresSafeArea())
                // The page keeps one width while it slides in from off the screen (`PageSafeAreaPin`).
                .background { PageSafeAreaPin(isOn: true).ignoresSafeArea() }
                .navigationTitle(item.id == "home" ? model.shortName : item.title)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: AppRoute.self) { RouteDestination(route: $0) }
                // The first page of a tab has its own bar -- tinted Liquid Glass from the top of the screen -- instead of the
                // system navigation bar; pages pushed over it use the system bar, with a back button.
                .toolbar(.hidden, for: .navigationBar)
                .environment(\.reportScrolled, { scrolled = $0 })
                .onPreferenceChange(TopBarAccessoryKey.self) { accessory = $0 }
                .onPreferenceChange(PageBarActionsKey.self) { actions = $0?.view }
                .safeAreaInset(edge: .top, spacing: 0) {
                    NativeTopBar(title: item.id == "home" ? model.shortName : item.title, item: item, scrolled: scrolled, accessory: accessory, covered: !router.path.isEmpty,
                        actions: screen != nil ? actions : nil, showsMessages: screen != .messages, showsStarred: screen != .starred)
                        .environment(\.countabilibarExpansion, expansion)
                }
        }
        .toolbarBackground(theme.bar, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(theme.theme.primary.isDark ? .dark : .light, for: .navigationBar)
        .environment(\.barInset, barInset + (playerShown ? 64 : 0))
        .environment(\.openRoute, { push($0) })
        .environment(\.leaveRoute, { router.path.leave($0) })
        .onChange(of: router.path.isEmpty) { _, empty in onPushedChange(!empty) }
        .onChange(of: accessory, initial: true) { _, new in onAccessoryChange(new, expansion) }
        .onChange(of: router.path) { _, _ in session.noteNavigation() }
        // A link to this tab's page (`/events`) shows the page itself, not what was pushed over it earlier (a tab switch keeps those).
        .onChange(of: model.tabResets[item.id]) { _, _ in
            session.eventPreviews.reset(tab: item.id)
            router.path.removeAll()
        }
        // Back to where a calendar preview was tapped through from: it returns, as it was.
        .onChange(of: router.path.count) { _, depth in session.eventPreviews.changed(tab: item.id, depth: depth) }
        // What a popover's "maximize" (or a tap inside one) asked for: the selected tab shows it.
        .onChange(of: session.pendingRoute) { _, _ in consumePendingRoute() }
        .onChange(of: session.deletedAccount) { _, account in leavePages(ofDeleted: account) }
        // Or set while another page (the in-app browser) was shown: take it once this tab is the one selected.
        .onChange(of: tabIsSelected) { _, _ in consumePendingRoute() }
        // A route set before this tab was on screen (a link that launched the app) has no change to observe: take it on appearing.
        .onAppear { consumePendingRoute() }
        .environment(
            \.openURL,
            OpenURLAction { url in
                // A link under the finger of a tab swipe (the pages move with it, so to the link the touch never moved) isn't
                // a tap: the same rule as the cards' `onTapGesture`s, for every link -- a post's text, a People row, a button.
                if TabSwipeGuard.swallowsTap { return .handled }
                // A mention opens the person's profile inside the app, a link to a post or event of one of the reader's servers
                // opens it here too; everything else goes to the browser.
                if let route = session.route(for: url) {
                    push(route)
                    return .handled
                }
                // A link to one of the server's top-level pages (`/audio`, `/events`) shows its tab, a new one if the server has none.
                if model.showTab(for: url) { return .handled }
                // Everything else: the in-app browser when it is on, else the system's.
                if model.openInBrowser(url) { return .handled }
                return .systemAction
            })
    }

    @ViewBuilder
    private var page: some View {
        switch item.target {
        case nil where screen == .messages: MessagesPage()
        case nil where screen == .starred: StarredPage()
        case nil: HomePage()
        case .page(.home)?: HomePage()
        case .page(.events)?: EventsPage()
        case .page(.posts)?: PostsPage()
        case .page(.people)?: UsersPage()
        case .page(.about)?: AboutPage()
        case .page(.media)?: MediaTabPage()
        case .page(.video)?: MediaKindPage(kind: .video)
        case .page(.audio)?: MediaKindPage(kind: .audio)
        case .page(.images)?: MediaKindPage(kind: .image)
        case .page(.market)?: MarketPage()
        case .page(_)?:
            UnavailablePage(title: item.title, path: item.path)
        case .post(let id)?: PostTabPage(postId: id)
        case .profile?: ProfilePage(ref: tabProfile)
        }
    }
}
