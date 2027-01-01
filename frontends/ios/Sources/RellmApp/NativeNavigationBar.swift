import SwiftUI

/// Sizes of the bottom bar, and where that puts the content above it.
enum NavBarMetrics {
    /// Height of the tab strip and of the Login/Accounts button beside it.
    static let rowHeight: CGFloat = 56
    static let gap: CGFloat = 8
    static let horizontalPadding: CGFloat = 12
    static let accountsWidth: CGFloat = 76
    /// The bottom bar's Accounts and browser buttons: narrow and textless, beside the tab strip rather than part of its glass.
    /// They touch: the room between their glyphs is what each has around its own.
    static let barAccountsWidth: CGFloat = 42
    static let barExtraWidth: CGFloat = 34
    /// The Accounts button in the control strip is just the avatars (no label), so it is shorter than a row.
    static let stripAccountsHeight: CGFloat = 44
    /// The browser's, Messages' and Starred's buttons in the control strip, stacked right on it.
    static let stripExtraHeight: CGFloat = 36
    /// The control strip's back button: the size other apps' have there (measured from a screenshot of the Claude app's). Without
    /// titles the column of tabs below it is as wide (`ControlStripStyle.iconOnly`); with them it is wider.
    static let stripBackDiameter: CGFloat = 48
    /// The system centers its clock this much nearer the pages than the column of tabs is centered (measured from screenshots, on
    /// the closed Duo and the open one alike).
    static let stripClockShift: CGFloat = 6
    /// At this width and wider (a Mac window, an iPad, a phone on its side; not the Duo, which keeps its side strip) the tabs move to a sidebar on the left.
    static let sidebarMinWidth: CGFloat = 700
    static let sidebarWidth: CGFloat = 248
    /// Folded, the sidebar is just the icons.
    static let sidebarCollapsedWidth: CGFloat = 64
    /// Held upright, the open Duo's system strip is along the top and the top bar's row sits in it: the room left at its trailing
    /// end for the system's own clock and battery is this at least (they end about here with no Live Activity)...
    static let topStripStatusWidth: CGFloat = 120
    /// ...and this when a Live Activity can't be ruled out (`StatusAreaProbe` measured nothing, or "Detect Live Activities" is off):
    /// with one showing the status started ~205 pt in from the edge, from a screenshot. Both are estimates.
    static let topStripActivityStatusWidth: CGFloat = 210
    /// Added to a measured status area's reach. Negative: the row's last button has its own room around its glyph, and the
    /// reading reaches past what is drawn, so adding to it left a wide gap on a Duo (screenshots, with and without an activity).
    static let topStripStatusMargin: CGFloat = -8
    /// The room for the measured reach (`StatusAreaProbe.trailing`).
    static func topStripReserve(_ reach: CGFloat?) -> CGFloat {
        StatusAreaGeometry.trailingReserve(
            reach, floor: topStripStatusWidth, worst: topStripActivityStatusWidth, margin: topStripStatusMargin)
    }
    /// A side safe-area inset this wide is the iPhone Duo's strip, which the system keeps for its own status (the clock, the
    /// battery) and the app is not drawn in. It is at the right edge in one landscape orientation and at the left in the other
    /// (and at the right in portrait). A phone's landscape notch side is at most ~62 pt, and an iPad or a Mac window has no side
    /// inset, so nothing else reaches this.
    static let sideStripMinInset: CGFloat = 72
    /// The closed screen is 466 pt wide (1398 px at 3x) and the open, inner one 669 pt (2007 px): held upright, a screen this wide
    /// or wider is the open Duo, which keeps its bottom bar. Measured on the whole screen -- the window plus its side insets --
    /// not on what the pages are left with.
    static let sideStripMaxPortraitScreenWidth: CGFloat = 600

    /// The strip's width until one has been measured (third-party guides' figure; the measured one wins).
    static let duoDefaultStripWidth: CGFloat = 84
    /// No iPhone is this wide or wider short of the open Duo (669 pt), and the smallest iPad is 744 pt.
    static let duoOpenScreenShortSides: Range<CGFloat> = sideStripMaxPortraitScreenWidth..<700

    /// Whether the *screen* (never a window, which a split view or a resize changes) can only be the open Duo's -- so the app
    /// knows it is on one before it has ever seen the side strip. Never on a Mac, whose scaled displays can be any size.
    static func isOpenDuoScreen(_ screen: CGSize) -> Bool {
        #if targetEnvironment(macCatalyst) || os(macOS)
            return false
        #else
            return !ProcessInfo.processInfo.isiOSAppOnMac && duoOpenScreenShortSides.contains(min(screen.width, screen.height))
        #endif
    }

    /// Which edge of the screen the strip is at.
    enum StripSide { case leading, trailing }

    /// Where the tabs go in the Duo's strip, or nil for the bottom bar (or the sidebar of a wide window): the side that has the
    /// strip's inset -- the Duo closed, in either orientation, and open in landscape -- except on the open Duo held upright (a
    /// portrait window on a screen as wide as the open display), which keeps its bottom bar.
    static func sideStrip(windowSize: CGSize, leadingInset: CGFloat, trailingInset: CGFloat) -> StripSide? {
        guard max(leadingInset, trailingInset) >= sideStripMinInset else { return nil }
        let upright = windowSize.height > windowSize.width
        if upright && windowSize.width + leadingInset + trailingInset >= sideStripMaxPortraitScreenWidth { return nil }
        return trailingInset >= leadingInset ? .trailing : .leading
    }
    /// How the open or closed Duo navigates right now.
    struct DuoNavigation: Equatable {
        /// Where the column of tabs is, or nil for the bottom bar (or the sidebar of a wide window).
        var stripSide: StripSide?
        /// Width the window gives up, at the `stripSide` edge, to a column the system has no strip for: the half of a split screen away
        /// from the system's strip. 0 where the strip is real (its own inset) or there is none.
        var syntheticWidth: CGFloat = 0
        /// The sidebar, whatever the window's width (the open Duo's "Sidebar Navigation").
        var forcesSidebar = false
        /// The system's strip is along the top (the open Duo held upright, filling the screen): the top bars' rows sit in it,
        /// with the bottom bar or the sidebar alike.
        var stripOnTop = false
    }

    /// The navigation for a window: the side strip where the system keeps one (`sideStrip`), and on the open display (a screen at least
    /// `sideStripMaxPortraitScreenWidth` across) also
    /// - **split screen** (the window narrower than the screen): the column on the window's outer edge -- the left one for the app at the
    ///   left, the right one for the app at the right. The half beside the system's strip already has its inset; the other half has none,
    ///   so it makes room itself, `knownStrip` wide (what the strip measured when last seen, else `duoDefaultStripWidth`);
    /// - **the whole display**: the bottom bar held upright and the strip in landscape, or -- "Sidebar Navigation" -- the sidebar either way.
    /// With no `placement` (the system wouldn't say) the window is taken to fill the screen, which leaves the strip as it was.
    static func navigation(
        windowSize: CGSize, leadingInset: CGFloat, trailingInset: CGFloat,
        placement: WindowPlacement?, knownStrip: CGFloat?, openLayout: DuoOpenLayout
    ) -> DuoNavigation {
        let real = sideStrip(windowSize: windowSize, leadingInset: leadingInset, trailingInset: trailingInset)
        let isDuo = max(leadingInset, trailingInset) >= sideStripMinInset || knownStrip != nil
            || placement.map { isOpenDuoScreen($0.screen) } == true
        guard isDuo, let placement, min(placement.screen.width, placement.screen.height) >= sideStripMaxPortraitScreenWidth else {
            return DuoNavigation(stripSide: real)
        }
        let tolerance: CGFloat = 1
        let window = placement.window
        let split = window.width < placement.screen.width - tolerance || window.height < placement.screen.height - tolerance
        guard split else {
            // (Upright, the whole open display has no side strip -- `sideStrip` -- and the system's is along the top.)
            let onTop = windowSize.height > windowSize.width
            return openLayout == .sidebar
                ? DuoNavigation(stripSide: nil, forcesSidebar: true, stripOnTop: onTop)
                : DuoNavigation(stripSide: real, stripOnTop: onTop && real == nil)
        }
        // A split window with a side inset of its own has the system's strip there, whichever half of the screen the placement says it
        // is in: the column goes in that strip (the blank area at the screen's edge), never at the window's other side. (Only split
        // windows: one filling the open display keeps its bottom bar or sidebar whatever inset it has.)
        if max(leadingInset, trailingInset) >= sideStripMinInset {
            return DuoNavigation(stripSide: trailingInset >= leadingInset ? .trailing : .leading)
        }
        let atLeft = window.minX <= tolerance
        let atRight = window.maxX >= placement.screen.width - tolerance
        guard atLeft != atRight else { return DuoNavigation(stripSide: real) }
        let side: StripSide = atLeft ? .leading : .trailing
        return DuoNavigation(stripSide: side, syntheticWidth: knownStrip ?? duoDefaultStripWidth)
    }
    /// A column inside a split-screen window has no status area above it (the system's is at the screen's strip, in the other half or
    /// beside this one), so it keeps just the margins.
    static func splitStripRoom(safeBottom: CGFloat) -> StripRoom {
        StripRoom(top: sideStripLandscapeTopMargin, bottom: bottomPadding(safeBottom: safeBottom))
    }

    /// The room the strip's column leaves free at the screen's top and bottom edges, in points from those edges.
    struct StripRoom: Equatable {
        var top: CGFloat
        var bottom: CGFloat
    }
    /// Where the column sits in the strip, for the whole screen `screen` (the window plus every safe-area inset).
    ///
    /// - Held upright (the closed Duo) the system draws its status at the top of the strip -- the clock, and the connection and
    ///   battery ring, which end ~163 pt down -- so the column stays below it. (As it has been placed since it shipped, which is
    ///   what the reader approved: raised by the home indicator's inset, `safeBottom`, from where `bottomPadding` alone would put it.)
    /// - On its side the *closed* screen hides the status bar, as an iPhone does, but the camera hole is in the strip's corner: at the
    ///   bottom end when the strip is at the right, at the top end when it is at the left (the same corner of the same screen, turned
    ///   half a turn), so the column stops short of it there and has the rest of the strip's height.
    /// - On its side the *open* display always draws the status (it is an iPad's), at the top of the strip on either side, so the
    ///   column starts below that.
    ///
    /// `statusExtent` is how far down the strip the system's status area reaches right now (`StatusAreaProbe`): given, the top reserve
    /// follows it -- room for Live Activities only while they are showing; nil (not measured, or the setting is off) keeps the
    /// worst case, room for two.
    static func sideStripRoom(screen: CGSize, side: StripSide, safeBottom: CGFloat, statusExtent: CGFloat? = nil) -> StripRoom {
        let padding = bottomPadding(safeBottom: safeBottom)
        if screen.height > screen.width {
            return StripRoom(
                top: topReserve(statusExtent, floor: sideStripPortraitTopFloor, worst: sideStripPortraitTopReserve),
                bottom: safeBottom + padding)
        }
        if min(screen.width, screen.height) >= sideStripMaxPortraitScreenWidth {
            return StripRoom(
                top: topReserve(statusExtent, floor: sideStripOpenLandscapeTopFloor, worst: sideStripOpenLandscapeTopReserve),
                bottom: padding)
        }
        switch side {
        case .trailing: return StripRoom(top: sideStripLandscapeTopMargin, bottom: max(padding, sideStripCameraClearance))
        case .leading: return StripRoom(top: max(sideStripLandscapeTopMargin, sideStripCameraClearance), bottom: padding)
        }
    }
    /// How far sideways the strip's back button sits from the middle of the tabs, to be right under the clock: towards the pages, and
    /// not at all on the closed screen on its side, which shows no clock.
    static func stripBackShift(screen: CGSize, side: StripSide) -> CGFloat {
        let showsClock = screen.height > screen.width || min(screen.width, screen.height) >= sideStripMaxPortraitScreenWidth
        guard showsClock else { return 0 }
        return side == .trailing ? -stripClockShift : stripClockShift
    }
    /// The reserve for a measured status area: what it reaches (the reading already leaves room past what is drawn), never less than `floor` (the status with no Live Activity,
    /// as measured from screenshots -- a reading below it can't be the whole status area) and never more than `maxTopReserve` (a reading
    /// that large is not a status area). Unmeasured, the worst case.
    static func topReserve(_ extent: CGFloat?, floor: CGFloat, worst: CGFloat) -> CGFloat {
        guard let extent, extent > 0 else { return worst }
        return min(maxTopReserve, max(floor, extent + sideStripStatusMargin))
    }
    /// The status is drawn to ~163 pt down upright with no Live Activity, ~110 pt on the open display in landscape; a margin below
    /// each. Upright the reserved regions then reach 174 pt (245 with one activity), and that is where other apps' strip buttons
    /// start, so the floor is just under it: it only catches a reading that isn't the status (the status bar's frame alone says 2).
    /// `sideStripStatusMargin` adds nothing: the reading itself reaches ~11 pt below what is drawn (screenshots).
    static let sideStripPortraitTopFloor: CGFloat = 170
    static let sideStripOpenLandscapeTopFloor: CGFloat = 120
    static let sideStripStatusMargin: CGFloat = 0
    static let maxTopReserve: CGFloat = 400
    /// Held upright the status ends ~248 pt down with two Live Activities showing (their pills come first in the strip: in the
    /// screenshots a sports score and a camera indicator) -- ~163 pt with none -- so this is the worst case measured, with a margin. There is no way to ask how
    /// many are showing, so the column always leaves room for two; a third would still overlap it.
    static let sideStripPortraitTopReserve: CGFloat = 250
    /// The open display's status (clock, connection and battery ring) ends ~110 pt down, ~209 pt with two Live Activities (the same
    /// worst case as upright); a margin below it.
    static let sideStripOpenLandscapeTopReserve: CGFloat = 212
    static let sideStripLandscapeTopMargin: CGFloat = 12
    /// How far from its end of the strip the closed screen's camera hole reaches, with a margin. An estimate from screenshots of the
    /// column overlapping it (nothing here has run on a Duo): change this one number if the column still touches it, or leaves too much room.
    static let sideStripCameraClearance: CGFloat = 100
    /// How solid the selected tab's highlight is: the server's primary color, nearly opaque, so the tab (drawn in the color that
    /// contrasts with it) reads the same whatever the page behind the glass looks like.
    static let selectedOpacity: Double = 0.96

    /// Space under the bar. It sits near the bottom edge but clear of the screen's rounded corners and of the home indicator's
    /// gesture area (`safeBottom`, 34 pt on a phone with one): raised from the 12 pt it had, which tapped into both.
    static func bottomPadding(safeBottom: CGFloat) -> CGFloat { max(safeBottom - 10, 12) }

    /// Where the bar's top edge is, from the bottom of the screen.
    static func top(safeBottom: CGFloat) -> CGFloat { bottomPadding(safeBottom: safeBottom) + rowHeight }
}

/// The Liquid Glass bar at the bottom: the server's tabs in a scrolling strip (it scrolls when there are more tabs
/// than fit), and beside it a fixed Login/Accounts button that opens the Accounts panel.
struct NativeNavigationBar: View {
    let items: [AppTabItem]
    @Binding var selection: String
    let palette: BrandPalette
    let dark: Bool
    /// Whether the Accounts panel is open, whether anyone is signed in, and the way to press the button.
    let accountsOpen: Bool
    let signedIn: Bool
    let toggleAccounts: () -> Void
    /// The pages that aren't server tabs -- the in-app browser while it is on, Messages or Starred while shown: an icon each, between the
    /// tabs and Accounts.
    var extras: [AppTabItem] = []
    /// Dragging along the bar scrubs between tabs (`TabScrub`).
    @ObservedObject var scrub: TabScrub

    var body: some View {
        GlassGroup(spacing: NavBarMetrics.gap) {
            HStack(spacing: 0) {
                TabStrip(items: items, selection: $selection, palette: palette, dark: dark, scrub: scrub)
                    .padding(.trailing, 4)
                ForEach(extras) { item in
                    ExtraPageButton(
                        item: item, selection: $selection, scrub: scrub, palette: palette, width: NavBarMetrics.barExtraWidth,
                        height: NavBarMetrics.rowHeight)
                    .transition(.reorderItem)
                }
                AccountsButton(
                    open: accountsOpen, signedIn: signedIn, toggle: toggleAccounts, palette: palette,
                    width: NavBarMetrics.barAccountsWidth, height: NavBarMetrics.rowHeight, maxShown: 2, growsToFit: true)
            }
            // (The tabs make room as Messages' or Starred's button comes, and take it back as it goes.)
            .animation(Motion.smooth, value: extras.map(\.id))
        }
        .padding(.horizontal, NavBarMetrics.horizontalPadding)
    }
}

/// The bar for the iPhone Duo's side strip: the same glass tabs and Login/Accounts button as `NativeNavigationBar`, but
/// stacked in a column in the strip at the screen's right or left edge (`NavBarMetrics.StripSide`), which the app has no other use for. The bar
/// fills `maxHeight` (the room `NavBarMetrics.sideStripRoom` leaves between what the system or the camera draws at the strip's ends): the tabs hang from the top of
/// it and the Accounts button stays at the bottom, so a short column leaves a gap between them rather than sinking onto the button.
///
/// The column has an explicit height -- its tabs' own height, but never more than `maxHeight` less the Accounts button -- and
/// scrolls inside it when there are more tabs than that, keeping the selected tab in view (as the bottom strip does).
struct NativeSideNavigationBar: View {
    let items: [AppTabItem]
    @Binding var selection: String
    let palette: BrandPalette
    let dark: Bool
    let accountsOpen: Bool
    let signedIn: Bool
    let toggleAccounts: () -> Void
    /// The strip's width; the column is a little narrower, to sit inside it.
    let stripWidth: CGFloat
    /// The most height the whole bar (tabs, gap and Accounts button) may take.
    let maxHeight: CGFloat
    /// False while something modal is over the app (the Accounts card): the tabs then neither take touches nor show to VoiceOver,
    /// and only the Accounts button, which closes the card, stays live.
    var tabsEnabled = true
    /// The in-app browser while it is on, Messages or Starred while shown: an icon each, just above Accounts.
    var extras: [AppTabItem] = []
    /// Pages pushed over the selected tab (`StripBack`): while there are any, a round back button sits above the tabs, which
    /// shift down to make room for it.
    @ObservedObject var back: StripBack
    /// How far the back button is from the middle of the column (`NavBarMetrics.stripBackShift`).
    var backShift: CGFloat = 0
    /// Dragging along the column scrubs between tabs (`TabScrub`).
    @ObservedObject var scrub: TabScrub
    /// "Control Strip Navigation Style". (Observed here: `MainTabs`, which builds this, doesn't watch the preferences.)
    @ObservedObject var preferences: UserPreferences
    /// How many accounts' avatars the Accounts button shows.
    let accountCount: Int
    /// The selected tab's highlight slides to the tab under the finger, and between tabs on a tap.
    @Namespace private var highlightSpace

    /// The most width anything in the strip takes, and the column's own while the tabs have titles.
    private var width: CGFloat { max(0, min(NavBarMetrics.accountsWidth, stripWidth - 8)) }
    private var iconOnly: Bool { preferences.controlStripStyle == .iconOnly }
    /// Icons only: as wide as the back button above, and right under it (`columnShift`).
    private var columnWidth: CGFloat { iconOnly ? backDiameter : width }
    private var columnShift: CGFloat { iconOnly ? backShift : 0 }
    /// (Icons only, the sizes are those of the Claude app's strip, from a screenshot: an icon every 52 pt, a 44 pt circle.)
    private var tabHeight: CGFloat { iconOnly ? 48 : NavBarMetrics.rowHeight - 6 }
    private var tabSpacing: CGFloat { iconOnly ? 4 : 2 }
    private var columnPadding: CGFloat { iconOnly ? 0 : 8 }
    /// The selected tab's highlight: a circle behind a bare icon.
    private var highlightSize: CGSize {
        iconOnly ? CGSize(width: columnWidth - 4, height: columnWidth - 4) : CGSize(width: columnWidth - 8, height: tabHeight)
    }
    /// The Accounts button is the column's width, and wider only for more avatars than fit in that.
    private var accountsWidth: CGFloat {
        guard iconOnly else { return width }
        let avatars = AccountsMenuIcon.rowWidth(
            count: accountCount, avatarSize: AccountsButton.avatarSize, maxShown: AccountsButton.stripMaxShown)
        return min(width, max(columnWidth, avatars + 10))
    }
    /// It lines up with the column too, as far as its width leaves room in the strip for that.
    private var accountsShift: CGFloat {
        let room = (width - accountsWidth) / 2
        return min(max(columnShift, -room), room)
    }
    /// The tab under the finger while scrubbing, else the selected one.
    private var highlightedID: String { scrub.preview ?? selection }

    /// The tabs' height all together, which is what the column takes when it fits.
    private var contentHeight: CGFloat {
        let count = CGFloat(items.count)
        return count * tabHeight + max(count - 1, 0) * tabSpacing + 2 * columnPadding
    }
    private var showsBack: Bool { back.canGoBack(tab: selection) }
    private var backDiameter: CGFloat { min(NavBarMetrics.stripBackDiameter, width) }
    /// The column's own height: its content, or what is left of `maxHeight` below it for the back button (while it shows) and the
    /// Accounts button.
    private var columnHeight: CGFloat { columnHeight(withBack: showsBack) }
    /// How much of its height without the back button the column gives up while it shows: nothing while the tabs still fit.
    private var hiddenByBack: CGFloat { showsBack ? columnHeight(withBack: false) - columnHeight : 0 }
    private func columnHeight(withBack: Bool) -> CGFloat {
        let backRoom = withBack ? backDiameter + NavBarMetrics.gap : 0
        let extrasRoom = CGFloat(extras.count) * NavBarMetrics.stripExtraHeight
        return min(contentHeight, max(0, maxHeight - NavBarMetrics.stripAccountsHeight - NavBarMetrics.gap - backRoom - extrasRoom))
    }

    var body: some View {
        // The back button is always there, behind the column's top, and only fades and grows as the column slides off it. Inserted
        // and removed instead, in one glass container with the column, its glass drifted in from the screen's edge and out again
        // (filmed in the simulator).
        ZStack(alignment: .top) {
            backButton
                .scaleEffect(showsBack ? 1 : 0.6)
                .offset(x: backShift)
                .opacity(showsBack ? 1 : 0)
                .allowsHitTesting(showsBack)
            VStack(spacing: NavBarMetrics.gap) {
                ScrollViewReader { reader in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: tabSpacing) {
                            ForEach(items) { item in tabButton(item).id(item.id) }
                        }
                        .animation(Motion.smooth(duration: 0.3), value: highlightedID)
                        .padding(.vertical, columnPadding)
                        .frame(width: columnWidth)
                    }
                    // (Nothing to scroll when it all fits.)
                    .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                    // A scrub (press, hold, slide) owns the drag: the column doesn't also scroll under the finger. One tab per tab's
                    // height of drag, fewer points when the column scrolls so every tab is within reach of the room it has.
                    .scrollDisabled(scrub.isScrubbing)
                    .tabScrub(
                        scrub, axis: .vertical,
                        pitch: min(tabHeight + tabSpacing, columnHeight / CGFloat(max(items.count, 1))))
                    // The back button coming in may leave the tabs less room than they need (on the Messages screen, whose own button
                    // is in the strip too). The scroll view isn't resized for it, which stuttered: it keeps the height it has
                    // without the button, only the glass around it closes up, and what that covers is scrollable room at its end.
                    .contentMargins(.bottom, hiddenByBack, for: .scrollContent)
                    .frame(width: columnWidth, height: columnHeight(withBack: false))
                    .frame(height: columnHeight, alignment: .top)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .glassSurface(in: Capsule())
                    .offset(x: columnShift)
                    .disabled(!tabsEnabled)
                    .accessibilityHidden(!tabsEnabled)
                    // A swipe between pages can select a tab the column has scrolled past: bring it into view.
                    .onChange(of: selection, initial: true) { _, id in
                        withAnimation(.smooth) { reader.scrollTo(id, anchor: .center) }
                    }
                    // A scrub brings the tab under the finger into view as it goes (the drag is measured on the screen, not in the
                    // column, so this can't move it).
                    .onChange(of: scrub.preview) { _, id in
                        if let id { withAnimation(Motion.smooth) { reader.scrollTo(id, anchor: .center) } }
                    }
                    // So can a branding refresh that reorders or adds tabs while the selection stays the same.
                    .onChange(of: items.map(\.id)) { _, _ in
                        reader.scrollTo(selection, anchor: .center)
                    }
                    // And the back button coming or going, which makes the column shorter or taller under the selected tab
                    // (after the new height has been laid out).
                    .onChange(of: showsBack) { _, _ in
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(60))
                            withAnimation(.smooth) { reader.scrollTo(selection, anchor: .center) }
                        }
                    }
                }
                VStack(spacing: 0) {
                    ForEach(extras) { item in
                        ExtraPageButton(
                            item: item, selection: $selection, scrub: scrub, palette: palette, width: columnWidth,
                            height: NavBarMetrics.stripExtraHeight, onPrimary: true)
                        .offset(x: columnShift)
                        .disabled(!tabsEnabled)
                        .accessibilityHidden(!tabsEnabled)
                        .transition(.reorderItem)
                    }
                    AccountsButton(
                        open: accountsOpen, signedIn: signedIn, toggle: toggleAccounts, palette: palette, width: accountsWidth,
                        maxShown: AccountsButton.stripMaxShown)
                    .offset(x: accountsShift)
                    .animation(Motion.smooth, value: accountCount)
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .padding(.top, showsBack ? backDiameter + NavBarMetrics.gap : 0)
            .animation(Motion.smooth, value: extras.map(\.id))
        }
        // (The tabs slide down as the button comes in, and back up as it goes.)
        .animation(Motion.smooth, value: showsBack)
        .animation(Motion.smooth, value: preferences.controlStripStyle)
        .frame(width: width, height: maxHeight, alignment: .top)
    }

    /// Goes back one page of the selected tab, through however many were pushed.
    private var backButton: some View {
        Button {
            back.goBack(tab: selection)
        } label: {
            Image(systemName: "chevron.backward")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: backDiameter, height: backDiameter)
                .foregroundStyle(Color.primary)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassSurface(in: Circle(), interactive: true)
        .disabled(!tabsEnabled || !showsBack)
        .accessibilityHidden(!tabsEnabled || !showsBack)
        .accessibilityLabel("Back")
    }

    private func tabButton(_ item: AppTabItem) -> some View {
        let selected = item.id == selection
        let highlighted = item.id == highlightedID
        return Button {
            selection = item.id
        } label: {
            VStack(spacing: 2) {
                TabIconImage(item: item, dark: dark, size: 21)
                    .frame(width: 28, height: 26)
                if !iconOnly {
                    Text(item.title)
                        .font(.caption2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 4)
            .frame(width: highlightSize.width, height: highlightSize.height)
            .background {
                if highlighted {
                    Capsule().fill(palette.nav.color.opacity(NavBarMetrics.selectedOpacity))
                        .matchedGeometryEffect(id: "tab-highlight", in: highlightSpace)
                }
            }
            .foregroundStyle(highlighted ? palette.onNav.color : Color.primary)
            .frame(width: columnWidth, height: tabHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct TabStrip: View {
    let items: [AppTabItem]
    @Binding var selection: String
    let palette: BrandPalette
    let dark: Bool
    @ObservedObject var scrub: TabScrub
    /// The selected tab's highlight slides to the tab under the finger while scrubbing, and between tabs on a tap.
    @Namespace private var highlightSpace

    /// The tab under the finger while scrubbing, else the selected one.
    private var highlightedID: String { scrub.preview ?? selection }
    /// A tab's width and the gap beside it, about: the drag per tab when they all fit.
    private static let tabPitch: CGFloat = 68

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(items) { item in
                            tabButton(item).id(item.id)
                        }
                    }
                    .animation(Motion.smooth(duration: 0.3), value: highlightedID)
                    .padding(.horizontal, 8)
                    // Few tabs sit in the middle of the strip; many scroll.
                    .frame(minWidth: proxy.size.width)
                    // A horizontal ScrollView puts its content at the top; fill the strip's height so the tabs (and the
                    // selected one's highlight) sit centered with the same inset on every side.
                    .frame(height: NavBarMetrics.rowHeight)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                // A scrub (press, hold, slide) owns the drag: the strip doesn't also scroll under the finger. One tab per
                // `tabPitch` of drag, fewer points when the strip scrolls so every tab is within reach of the room it has.
                .scrollDisabled(scrub.isScrubbing)
                .tabScrub(scrub, axis: .horizontal, pitch: min(Self.tabPitch, proxy.size.width / CGFloat(max(items.count, 1))))
                .clipShape(Capsule())
                // Tabs scrolled past the ends fade out instead of being cut off flat.
                .mask(
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                    })
                .onChange(of: selection) { _, id in
                    withAnimation(.smooth) { reader.scrollTo(id, anchor: .center) }
                }
                // A scrub brings the tab under the finger into view as it goes (the drag is measured on the screen, not in the
                // strip, so this can't move it).
                .onChange(of: scrub.preview) { _, id in
                    if let id { withAnimation(Motion.smooth) { reader.scrollTo(id, anchor: .center) } }
                }
            }
        }
        .frame(height: NavBarMetrics.rowHeight)
        .glassSurface(in: Capsule())
    }

    private func tabButton(_ item: AppTabItem) -> some View {
        let selected = item.id == selection
        let highlighted = item.id == highlightedID
        return Button {
            selection = item.id
        } label: {
            VStack(spacing: 2) {
                icon(item)
                    .frame(width: 28, height: 26)
                Text(item.title)
                    .font(.caption2)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 64, minHeight: NavBarMetrics.rowHeight - 10)
            .background {
                if highlighted {
                    Capsule().fill(palette.nav.color.opacity(NavBarMetrics.selectedOpacity))
                        .matchedGeometryEffect(id: "tab-highlight", in: highlightSpace)
                }
            }
            .foregroundStyle(highlighted ? palette.onNav.color : Color.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab-\(item.id)") // (the UI tests find the tabs by it)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func icon(_ item: AppTabItem) -> some View {
        TabIconImage(item: item, dark: dark, size: 21)
    }
}

/// A tab's icon: its custom image, else its SF Symbol.
struct TabIconImage: View {
    let item: AppTabItem
    let dark: Bool
    var size: CGFloat = 21

    var body: some View {
        if let image = (dark ? item.darkImage : nil) ?? item.image {
            // Every icon is drawn at one size, whatever it is (`TabIconRenderer` made them all the same square).
            Image(uiImage: image).renderingMode(.original).resizable().scaledToFit()
        } else {
            Image(systemName: item.systemImage).font(.system(size: size))
        }
    }
}

/// Opens and closes the Accounts panel. Just the avatars (or the person placeholder), with no label and no glass of its own: a
/// bubble shows behind it only while it is pressed or hovered over, and the tint capsule while its panel is open.
private struct AccountsButton: View {
    /// Several avatars' size, and how many the Duo's strip shows.
    static let avatarSize: CGFloat = 22
    static let stripMaxShown = 4

    let open: Bool
    let signedIn: Bool
    let toggle: () -> Void
    let palette: BrandPalette
    var width: CGFloat
    var height: CGFloat = NavBarMetrics.stripAccountsHeight
    /// How many avatars fit side by side.
    var maxShown = 4
    /// `width` is only the least it takes: several avatars and a "+2" get the room they need.
    var growsToFit = false
    @State private var hovering = false

    var body: some View {
        Button {
            toggle()
        } label: {
            // The avatars of the accounts in use (a plain person icon until there are any).
            AccountsMenuIcon(signedIn: signedIn, symbolSize: 22, avatarSize: Self.avatarSize, singleSize: 30, maxShown: maxShown)
                .frame(height: 30)
                // (It sits over the pages in the bottom bar, with nothing behind it: a halo keeps it legible.)
                .shadow(color: Color(uiColor: .systemBackground).opacity(0.9), radius: 3)
                .padding(.horizontal, growsToFit ? 5 : 0)
                .frame(minWidth: width, maxWidth: growsToFit ? nil : width, minHeight: height, maxHeight: height)
                .background {
                    if open { Capsule().fill(palette.tint.color.opacity(0.18)).padding(3) }
                }
                .foregroundStyle(open ? palette.tint.color : Color.primary)
                .contentShape(Capsule())
        }
        .buttonStyle(BubbleOnPressStyle(shown: hovering))
        .onHover { hovering = $0 }
        .accessibilityLabel(signedIn ? "Accounts" : "Login")
        .accessibilityAddTraits(open ? .isSelected : [])
    }
}

/// The button of a page that isn't a server tab (the in-app browser, Messages), styled as the Accounts button beside it.
/// While its page is shown (or it is under a scrubbing finger) its glyph takes the
/// server's navigation color, with nothing behind it.
private struct ExtraPageButton: View {
    let item: AppTabItem
    @Binding var selection: String
    @ObservedObject var scrub: TabScrub
    let palette: BrandPalette
    var width: CGFloat
    var height: CGFloat
    /// Over the server's primary color (the Duo's strip) rather than a page.
    var onPrimary = false
    @State private var hovering = false

    var body: some View {
        let highlighted = (scrub.preview ?? selection) == item.id
        Button {
            selection = item.id
        } label: {
            Image(systemName: item.systemImage)
                .font(.system(size: 22))
                // (The halo is the page's color: around a glyph chosen to read on the primary color it would only blur it.)
                .shadow(color: Color(uiColor: .systemBackground).opacity(highlighted && onPrimary ? 0 : 0.9), radius: 3)
                .frame(width: width, height: height)
                .foregroundStyle(highlighted ? (onPrimary ? palette.navOnPrimary : palette.navTint).color : Color.primary)
                .contentShape(Capsule())
        }
        .buttonStyle(BubbleOnPressStyle(shown: hovering))
        .onHover { hovering = $0 }
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selection == item.id ? .isSelected : [])
    }
}

/// The Accounts, browser, Messages and Starred buttons' bubble: a flat, faint highlight (no Liquid Glass) behind them only while pressed or hovered
/// over, fading in and out.
private struct BubbleOnPressStyle: ButtonStyle {
    let shown: Bool

    func makeBody(configuration: Configuration) -> some View {
        let visible = shown || configuration.isPressed
        configuration.label
            .background {
                Capsule().fill(Color.primary.opacity(0.12))
                    .opacity(visible ? 1 : 0)
            }
            .animation(.easeOut(duration: 0.15), value: visible)
    }
}

// MARK: - Sidebar (wide windows)

/// Whether the sidebar is open (icons and names) or folded (icons only). It is there either way.
@MainActor
final class SidebarState: ObservableObject {
    private static let key = "rellm.sidebar.expanded"
    @Published var isExpanded: Bool {
        didSet { UserDefaults.standard.set(isExpanded, forKey: Self.key) }
    }

    init() {
        isExpanded = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true
    }

    /// How much wider (narrower: negative) than at rest a swipe has the sidebar right now. Only small modifiers observe it (the
    /// sidebar's width, its names' opacity, what makes room beside it), never the pages: a touch re-runs those alone.
    let drag = FollowingOffset()
    /// Where the finger was when the swipe was recognized, so the sidebar doesn't jump by what recognizing it took; nil when no
    /// swipe is in progress.
    private var dragOrigin: CGFloat?
    private var dragStarted = false
    private var ignoresTapsUntil = Date.distantPast
    /// A swipe that began on a row must not also press it.
    var ignoresTaps: Bool { Date() < ignoresTapsUntil }

    static let travel = NavBarMetrics.sidebarWidth - NavBarMetrics.sidebarCollapsedWidth

    func toggle() {
        endDrag()
        drag.value = 0
        isExpanded.toggle()
    }

    func beginDrag() {
        dragStarted = true
        dragOrigin = nil
        ignoresTapsUntil = .distantFuture
    }

    /// The finger is `translation` points towards open (`SidebarDrag.towardsOpen`) from where it came down.
    func followDrag(_ translation: CGFloat) {
        guard dragStarted else { return }
        let origin = dragOrigin ?? translation
        dragOrigin = origin
        let openness = SidebarDrag.openness(expanded: isExpanded, dragged: translation - origin, travel: Self.travel)
        drag.value = (openness - (isExpanded ? 1 : 0)) * Self.travel
    }

    /// The finger lifted (or, with no velocity, the system took the touch away): settle on the end it was going to.
    func settleDrag(velocity: CGFloat) {
        guard dragStarted else { return }
        endDrag()
        let openness = (isExpanded ? 1 : 0) + drag.value / Self.travel
        let opens = SidebarDrag.opens(openness: openness, velocity: velocity, travel: Self.travel)
        withAnimation(Motion.smooth(duration: 0.3)) {
            drag.value = 0
            if opens != isExpanded { isExpanded = opens }
        }
    }

    /// The sidebar left the screen (the window narrowed), perhaps with a finger still on it.
    func abandonDrag() {
        endDrag()
        drag.value = 0
    }

    private func endDrag() {
        guard dragStarted else { return }
        dragStarted = false
        dragOrigin = nil
        ignoresTapsUntil = Date().addingTimeInterval(0.25)
    }
}

/// The sidebar's width: its resting one, plus what a swipe has added.
private struct SidebarWidth: ViewModifier {
    @ObservedObject var drag: FollowingOffset
    let expanded: Bool

    func body(content: Content) -> some View {
        content.frame(width: (expanded ? NavBarMetrics.sidebarWidth : NavBarMetrics.sidebarCollapsedWidth) + drag.value)
    }
}

/// A row's name fades in and out with how open the sidebar is.
private struct SidebarNameOpacity: ViewModifier {
    @ObservedObject var drag: FollowingOffset
    let expanded: Bool

    func body(content: Content) -> some View {
        content.opacity(Double(min(max((expanded ? 1 : 0) + drag.value / SidebarState.travel, 0), 1)))
    }
}

/// The wide layout's navigation: the server's tabs from the top, the Login/Accounts button at the bottom, in a
/// floating Liquid Glass column that folds to just its icons (the button in the top bar, a sideways swipe on it, ⌃⌘S).
struct NativeSidebar: View {
    let items: [AppTabItem]
    @Binding var selection: String
    let palette: BrandPalette
    let dark: Bool
    let accountsOpen: Bool
    let signedIn: Bool
    let toggleAccounts: () -> Void
    /// The in-app browser while it is on, Messages or Starred while shown: a row each, between the tabs and Accounts.
    var extras: [AppTabItem] = []
    /// Names beside the icons, or the icons alone.
    let expanded: Bool
    /// What a swipe on the sidebar moves (not observed here: the modifiers that follow it do).
    let state: SidebarState
    /// Whether a swipe may start now (nothing is open over the app).
    let swipes: () -> Bool
    @Environment(\.layoutDirection) private var layoutDirection

    /// A row's width with the names showing. They are laid out at it whatever the column's width, so folding uncovers and
    /// covers them rather than re-truncating them on every frame.
    private static let rowWidth = NavBarMetrics.sidebarWidth - 16
    /// Where a row's name starts: its padding, the icon's room and the gap.
    private static let labelLeading: CGFloat = 48

    var body: some View {
        let rightToLeft = layoutDirection == .rightToLeft
        return VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        row(item, index: index)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            Divider().padding(.horizontal, 12)
            ForEach(Array(extras.enumerated()), id: \.element.id) { index, item in
                row(item, index: items.count + index, isExtra: true)
                    .padding(.horizontal, 8)
                    .padding(.top, index == 0 ? 6 : 0)
                    .transition(.opacity)
            }
            accountsRow
                .padding([.horizontal, .bottom], 8)
                .padding(.top, extras.isEmpty ? 8 : 0)
        }
        .animation(Motion.smooth, value: extras.map(\.id))
        .modifier(SidebarWidth(drag: state.drag, expanded: expanded))
        .glassSurface(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        // A sideways swipe opens and folds it, following the finger.
        .background(
            TabSwipeRecognizer(
                isEnabled: swipes, coversPages: true,
                began: { state.beginDrag() },
                changed: { state.followDrag(SidebarDrag.towardsOpen($0, rightToLeft: rightToLeft)) },
                ended: { _, velocity, _ in state.settleDrag(velocity: SidebarDrag.towardsOpen(velocity, rightToLeft: rightToLeft)) },
                cancelled: { state.settleDrag(velocity: 0) }))
        .onDisappear { state.abandonDrag() }
    }

    /// An icon with its name to the right, the name showing only while the sidebar is open.
    private func label<Icon: View>(_ title: String, height: CGFloat, @ViewBuilder icon: () -> Icon) -> some View {
        icon()
            .frame(width: 24)
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .overlay(alignment: .leading) {
                Text(title)
                    .lineLimit(1)
                    .padding(.leading, Self.labelLeading)
                    .padding(.trailing, 12)
                    .frame(width: Self.rowWidth, alignment: .leading)
                    .modifier(SidebarNameOpacity(drag: state.drag, expanded: expanded))
                    .accessibilityHidden(true)
            }
    }

    /// `isExtra`: the browser, Messages or Starred, closer together than the tabs and selected by the color of its glyph and name alone.
    private func row(_ item: AppTabItem, index: Int, isExtra: Bool = false) -> some View {
        let selected = item.id == selection
        let button = Button {
            guard !state.ignoresTaps else { return }
            selection = item.id
        } label: {
            label(item.title, height: isExtra ? 34 : 40) {
                TabIconImage(item: item, dark: dark, size: 18)
                    .frame(width: 24, height: 24)
            }
            .background {
                if selected && !isExtra { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.nav.color.opacity(NavBarMetrics.selectedOpacity)) }
            }
            .foregroundStyle(selected ? (isExtra ? palette.navTint : palette.onNav).color : Color.primary)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(item.title)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        // ⌘1...⌘9 for the first nine tabs.
        return Group {
            if index < 9 {
                button.keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            } else {
                button
            }
        }
    }

    private var accountsRow: some View {
        Button {
            guard !state.ignoresTaps else { return }
            toggleAccounts()
        } label: {
            label(signedIn ? "Accounts" : "Login", height: 44) {
                // Folded there is room for one avatar.
                AccountsMenuIcon(signedIn: signedIn, symbolSize: 20, avatarSize: 22, singleSize: 26, maxShown: expanded ? 3 : 1)
                    .frame(minWidth: 24, minHeight: 26)
                    .fixedSize()
                    .frame(width: 24, alignment: expanded ? .leading : .center)
            }
            .background {
                if accountsOpen { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.tint.color.opacity(0.18)) }
            }
            .foregroundStyle(accountsOpen ? palette.tint.color : Color.primary)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(signedIn ? "Accounts" : "Login")
        .accessibilityLabel(signedIn ? "Accounts" : "Login")
        .accessibilityAddTraits(accountsOpen ? .isSelected : [])
    }
}
