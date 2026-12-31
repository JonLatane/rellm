import SwiftUI

/// The Accounts panel: every account the app uses (Rellm servers, Mastodon, Bluesky) with what each needs -- for a Rellm
/// account, its media storage, subscriptions and AI models -- the servers being read, and a form to add another account.
/// A card above the Accounts button (bottom right), not the whole screen: swipe its top (the grab bar and title) down to dismiss
/// it. Nothing else dismisses it by swiping -- sideways drags belong to the server chips (scrolling, reordering) and the form.
struct AccountsPanel: View {
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @StateObject private var holder = Holder()
    /// The tallest the card gets (the container decides, so it never reaches under the status bar).
    var maxHeight: CGFloat = 560
    /// While the keyboard is up: the room between the status bar and the keyboard (nil: no keyboard). That is what the card sizes to
    /// instead of `maxHeight`, and it may go past it (`LiftedCardLayout`).
    var keyboardRoom: CGFloat?
    /// The width the container leaves the card (the pages' width less its margins; nil: not known). The card is that wide at most
    /// (`AccountsCardGeometry`) instead of always up to 400 pt.
    var availableWidth: CGFloat?
    /// The panel is kept built while it is closed, so opening it is only an animation: what it does when it opens (loading
    /// each account's details, opening the add form for a reader with no account) waits for this to turn true.
    var isOpen = true
    let close: () -> Void

    var body: some View {
        let model = holder.model(session: session, name: { [app] in app.shortName })
        AccountsPanelContent(
            model: model, details: holder.details(session: session), brandings: session.serverBrandings, logos: session.networkLogos,
            maxHeight: maxHeight, keyboardRoom: keyboardRoom, availableWidth: availableWidth, isOpen: isOpen, close: close)
        .environment(\.accountsPanelOpen, isOpen)
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: AccountsModel?
        private var detailsModel: AccountDetailsModel?
        func model(session: NativeSession, name: @escaping @MainActor () -> String) -> AccountsModel {
            if let created { return created }
            let model = AccountsModel(session: session, clientName: name)
            created = model
            return model
        }
        func details(session: NativeSession) -> AccountDetailsModel {
            if let detailsModel { return detailsModel }
            let made = AccountDetailsModel(session: session)
            detailsModel = made
            return made
        }
    }
}

private struct AccountsPanelContent: View {
    @ObservedObject var model: AccountsModel
    @ObservedObject var details: AccountDetailsModel
    @EnvironmentObject private var video: VideoCenter
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var brandings: ServerBrandingStore
    /// Mastodon instances' logos (their chips and account rows show them once they are known).
    @ObservedObject private var logos: NetworkLogoStore
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.tabNavigator) private var navigator
    let maxHeight: CGFloat
    let keyboardRoom: CGFloat?
    let availableWidth: CGFloat?
    let isOpen: Bool
    let close: () -> Void
    @State private var form = AddFormState()
    @State private var myMediaFor: RellmAccount?
    @State private var expandedAccount: String?

    init(model: AccountsModel, details: AccountDetailsModel, brandings: ServerBrandingStore, logos: NetworkLogoStore, maxHeight: CGFloat, keyboardRoom: CGFloat?, availableWidth: CGFloat?, isOpen: Bool, close: @escaping () -> Void) {
        self.model = model
        self.details = details
        _brandings = ObservedObject(wrappedValue: brandings)
        _logos = ObservedObject(wrappedValue: logos)
        self.maxHeight = maxHeight
        self.keyboardRoom = keyboardRoom
        self.availableWidth = availableWidth
        self.isOpen = isOpen
        self.close = close
    }

    var body: some View {
        sized(
            VStack(spacing: 0) {
                header
                AccountsTabs(preferences: session.preferences, isDemo: session.isDemo) { accountsTab }
            }
            .modifier(CardWidth(width: availableWidth.map(AccountsCardGeometry.width(available:))))
        )
        // The whole card fades in and out (`liquidGlassCard`).
        .liquidGlassCard(cornerRadius: 26, isPresented: isOpen)
        .overlay {
            if model.isBusy && isOpen {
                ProgressView().padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12)).transition(.opacity)
            }
        }
        .animation(Motion.smooth, value: model.isBusy)
        // (Each time it opens: a reader with no account goes straight to the form, and other servers' branding is refreshed.)
        .onChange(of: isOpen, initial: true) { _, open in
            if open {
                if session.book.isEmpty { form.open = true }
                // The Rellm form's Server field starts as the app's own server (what a reader usually signs in to); whatever was
                // typed, or picked from a server chip, is left alone.
                if form.server.isEmpty { form.server = session.mainHost }
            } else {
                // Closed (the panel stays built): nothing typed in a password field stays behind for whoever opens it next.
                form.password = ""
                form.appPassword = ""
                session.accountsNotice = nil
                // ... and a field still being edited doesn't keep the keyboard up behind the hidden card.
                resignTextFocusEverywhere()
            }
        }
        .task(id: OpenKey(open: isOpen, servers: session.rellmServers)) {
            guard isOpen else { return }
            await brandings.refresh(session.rellmServers.filter { $0 != session.mainHost })
            await logos.refreshMastodon(session.book.browsedMastodon + session.book.mastodon.map(\.instanceHost))
        }
        .onChange(of: session.browserSignIns) { _, _ in
            form.username = ""
            form.password = ""
            form.resetCode(keepContact: false)
            withAnimation(Motion.smooth) { form.open = false }
        }
        .sheet(item: $myMediaFor) { account in
            MyMediaSheet(account: account) { myMediaFor = nil }
        }
        .modifier(VideoSheetFlag(sheetUp: myMediaFor != nil))
        .accessibilityAction(.escape) { close() }
    }

    /// The card's height: as tall as its content, up to the room it has -- above the keyboard while one is up -- but never shorter
    /// than its header, tabs and add-account form, so with the keyboard up on a short screen it reaches past the top of the screen
    /// rather than hiding the form behind the keyboard (`LiftedCardLayout`).
    private func sized<Card: View>(_ card: Card) -> some View {
        LiftedCardLayout(room: keyboardRoom ?? maxHeight) { card }
    }

    /// The servers, the accounts, and -- pinned under them -- the way to add either.
    @ViewBuilder private var accountsTab: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if session.isDemo { demoBanner }
                    if session.storageProblem {
                        Label("This device's secure storage isn't working, so accounts may be signed out when the app closes.", systemImage: "lock.trianglebadge.exclamationmark")
                            .font(.footnote).foregroundStyle(.orange)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    serverStrip
                    if !session.book.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Divider()
                            accountList
                            manageSessionsLink
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                // Whatever appears or goes (the storage warning, the account list) eases in and out, and the card grows or
                // shrinks with it.
                .animation(Motion.smooth, value: session.storageProblem)
                .animation(Motion.smooth, value: session.book.isEmpty)
            }
            .scrollBounceBehavior(.basedOnSize)
            // The way to add an account or a server -- the button, and the forms that replace it -- stays at the bottom of the card
            // whatever is above it: only the servers and accounts scroll.
            VStack(alignment: .leading, spacing: 10) {
                Divider()
                AddAccountOrServer(model: model, state: $form, servers: session.rellmServers, lookFor: lookForHost)
                if let notice = session.accountsNotice, !notice.isEmpty {
                    Label(notice, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if let message = model.message, !message.isEmpty {
                    Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .animation(Motion.smooth, value: model.message)
            .animation(Motion.smooth, value: session.accountsNotice)
    }

    /// The title and the close button. (The card isn't dragged shut: a tap outside it, the button or VoiceOver's escape closes it.)
    private var header: some View {
        HStack {
            Text("Accounts").font(.headline)
            if session.isDemo {
                Text("DEMO").font(.caption2.weight(.heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Color.orange))
                    .accessibilityLabel("Demo")
            }
            Spacer()
            Button(action: close) { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary) }
                .accessibilityLabel("Close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    /// Said at the top of the card while the screenshot job's made-up accounts are in it (`DemoAccounts`).
    private var demoBanner: some View {
        Label("Demo accounts: made up for this picture. None of them is a real account, and nothing is sent to any server for them.",
              systemImage: "theatermasks")
            .font(.footnote).foregroundStyle(.orange)
            .accessibilityElement(children: .combine)
    }

    // MARK: Looks

    /// A server's name, logo and colors, as its own web app wears them (its primary and navigation colors, with the text
    /// colors that contrast with each).
    private func lookForHost(_ host: String) -> ServerLook {
        let branding = host == session.mainHost ? app.branding : (brandings.branding(for: host) ?? .fallback)
        return ServerLook(
            branding: branding, host: host, dark: scheme == .dark,
            logoURL: ServerEndpoint(host).flatMap { endpoint in
                let id = scheme == .dark ? (branding.logo.squareMediaIdDark ?? branding.logo.squareMediaId) : branding.logo.squareMediaId
                return id.flatMap { endpoint.mediaURL(id: $0, size: "small") }
            })
    }

    private func look(for chip: ServerChipKind) -> ServerLook {
        switch chip {
        case .rellm(let host): return lookForHost(host)
        case .mastodon(let host):
            return ServerLook.network(name: host, host: host, color: 0x6364FF, dark: scheme == .dark, logoURL: logos.mastodonLogo(for: host))
        case .bluesky:
            let host = session.book.browsedBluesky ?? BlueskyAPI.publicHost
            return ServerLook.network(
                name: host == BlueskyAPI.publicHost ? "bsky.app" : host, host: host, color: 0x0285FF, dark: scheme == .dark, butterfly: true)
        }
    }

    // MARK: Servers

    private var serverStrip: some View {
        let chips = session.book.serverChips(main: session.mainHost)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(chips.enumerated()), id: \.element.key) { index, chip in
                    serverChip(chip, index: index, count: chips.count).transition(.reorderItem)
                }
            }
            .animatedReorder(chips.map(\.key))
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    private func serverChip(_ chip: ServerChipKind, index: Int, count: Int) -> some View {
        let book = session.book
        let source: FeedSource
        var remove: (() -> Void)?
        var external: URL?
        switch chip {
        case .rellm(let host):
            source = FeedSource(kind: .rellm, host: host)
            if host != session.mainHost {
                external = URL(string: "https://\(host)")
                if book.rellmAccounts(on: host).isEmpty { remove = { Task { await model.remove(server: host) } } }
            }
        case .mastodon(let host):
            source = FeedSource(kind: .mastodon, host: host)
            external = URL(string: "https://\(host)")
            remove = { Task { await model.stopBrowsingMastodon(host) } }
        case .bluesky:
            source = .bluesky
            remove = { Task { await model.stopBrowsingBluesky() } }
        }
        let host: String? = { if case .rellm(let host) = chip { return host } else { return nil } }()
        let disconnected = host.map { brandings.unreachable.contains($0) && $0 != session.mainHost } ?? false
        return ServerChipView(
            look: look(for: chip), key: chip.key,
            enabled: source.kind == .bluesky ? book.blueskyAppViewOn : !book.isPaused(source),
            setEnabled: { on in Task { await model.setPaused(!on, source) } },
            canMoveLeft: AccountBook.canMove(index: index, by: -1, count: count, firstFixed: true),
            canMoveRight: AccountBook.canMove(index: index, by: 1, count: count, firstFixed: true),
            move: { delta in Task { await model.moveServer(chip.key, by: delta) } },
            drop: { dragged in Task { await model.moveServer(dragged, onto: chip.key) } },
            fixed: index == 0,
            external: external, remove: remove, disconnected: disconnected,
            reconnect: host.map { host in { Task { await brandings.refresh([host], force: true) } } },
            info: host.map { host in {
                // Closes the panel and opens the server's information/settings page, as "View Profile" does for an account.
                close()
                session.pendingRoute = .serverSettings(host: host)
            } },
            select: {
                // A server's chip fills the form's Server field, as in the web app.
                switch chip {
                case .rellm(let host): form.select(network: .rellm, host: host)
                case .mastodon(let host): form.select(network: .mastodon, host: host)
                case .bluesky: form.select(network: .bluesky, host: "")
                }
            })
    }

    // MARK: Accounts

    private var accountList: some View {
        let rows = session.book.accountRows
        return VStack(spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.element.key) { index, row in
                accountChip(row, index: index, count: rows.count).transition(.reorderItem)
            }
        }
        .animatedReorder(rows.map(\.key))
    }

    /// The way to the Sessions page (every account's devices together), last in the accounts list as on the web. Shown whenever there
    /// is any Rellm account -- a switched-off one counts, its sessions are still signed in.
    @ViewBuilder private var manageSessionsLink: some View {
        if !session.book.rellm.isEmpty {
            Button {
                close()
                session.pendingRoute = .sessions
            } label: {
                Label("Manage Sessions...", systemImage: "iphone.and.arrow.forward").font(.footnote)
            }
            .frame(maxWidth: .infinity)
            .accessibilityHint("Opens every account's signed-in devices")
        }
    }

    /// "View Profile" in an account's options: closes the panel and opens the account's own profile page.
    private func viewProfileButton(_ ref: ProfileRef) -> some View {
        Button {
            close()
            session.pendingRoute = .profile(ref)
        } label: {
            Label("View Profile", systemImage: "person.crop.circle")
        }
        .buttonStyle(.bordered)
        .font(.footnote)
    }

    @ViewBuilder
    private func accountChip(_ row: AccountRowKind, index: Int, count: Int) -> some View {
        let book = session.book
        let up = AccountBook.canMove(index: index, by: -1, count: count, firstFixed: false)
        let down = AccountBook.canMove(index: index, by: 1, count: count, firstFixed: false)
        switch row {
        case .rellm(let id):
            if let account = book.rellm.first(where: { $0.id == id }) {
                let serverLook = lookForHost(account.host)
                AccountChipView(
                    look: serverLook, key: id, title: account.shownName,
                    badge: "\(account.host) | \(serverLook.name)",
                    avatar: account.avatarURL,
                    problem: account.needsPassword ? "Signed out. Sign in again below." : nil,
                    enabled: account.enabled, setEnabled: { on in Task { await model.setEnabled(on, id: id) } },
                    canMoveUp: up, canMoveDown: down,
                    move: { delta in Task { await model.moveAccount(id, by: delta) } },
                    drop: { dragged in Task { await model.moveAccount(dragged, onto: id) } },
                    removeQuestion: SignOutQuestion(account: "\(account.username)@\(account.host)"), remove: { Task { await model.signOut(account) } },
                    expandable: true,
                    expanded: expandedAccount == id,
                    toggleExpanded: { withAnimation(Motion.smooth) { expandedAccount = expandedAccount == id ? nil : id } }
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        // Read as the account itself only while it can act (a Limited profile is visible only to itself); a switched-off or signed-out row falls back to the unpinned lookup, which a pinned, unusable account would refuse.
                        viewProfileButton(.rellmUser(id: account.userId, host: account.host, accountId: account.enabled && !account.needsPassword ? account.id : nil))
                        // (Storage, subscriptions and AI models are the account's own: not for one that is off or signed out.)
                        if account.enabled && !account.needsPassword {
                            RellmAccountDetails(
                                account: account, details: details,
                                openMyMedia: session.mediaAccounts.contains(where: { $0.id == account.id }) ? { myMediaFor = account } : nil,
                                openMarket: navigator.canOpen(.market) ? { close(); navigator.open(.market) } : nil)
                        }
                    }
                }
            }
        case .mastodon(let id):
            if let account = book.mastodon.first(where: { $0.id == id }) {
                AccountChipView(
                    look: ServerLook.network(
                        name: account.instanceHost, host: account.instanceHost, color: 0x6364FF, dark: scheme == .dark,
                        logoURL: logos.mastodonLogo(for: account.instanceHost)), key: id,
                    title: account.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? account.username,
                    badge: account.handle, avatar: account.avatarURL.flatMap { URL(string: $0) },
                    problem: account.needsReauth ? "Connect again below." : nil,
                    enabled: account.enabled, setEnabled: { on in Task { await model.setEnabled(on, id: id) } },
                    canMoveUp: up, canMoveDown: down,
                    move: { delta in Task { await model.moveAccount(id, by: delta) } },
                    drop: { dragged in Task { await model.moveAccount(dragged, onto: id) } },
                    removeQuestion: SignOutQuestion(disconnecting: account.handle), remove: { Task { await model.disconnect(account) } },
                    expandable: true,
                    expanded: expandedAccount == id,
                    toggleExpanded: { withAnimation(Motion.smooth) { expandedAccount = expandedAccount == id ? nil : id } }
                ) {
                    viewProfileButton(.mastodon(username: account.username, instance: account.instanceHost))
                }
            }
        case .bluesky(let id):
            if let account = book.bluesky.first(where: { $0.id == id }) {
                AccountChipView(
                    look: ServerLook.network(name: "Bluesky", host: "bsky.app", color: 0x0285FF, dark: scheme == .dark, butterfly: true), key: id,
                    title: account.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? account.handle,
                    badge: "@\(account.handle)", avatar: account.avatarURL.flatMap { URL(string: $0) },
                    problem: account.needsReauth ? "Connect again below." : nil,
                    enabled: account.enabled, setEnabled: { on in Task { await model.setEnabled(on, id: id) } },
                    canMoveUp: up, canMoveDown: down,
                    move: { delta in Task { await model.moveAccount(id, by: delta) } },
                    drop: { dragged in Task { await model.moveAccount(dragged, onto: id) } },
                    removeQuestion: SignOutQuestion(disconnecting: "@\(account.handle)"), remove: { Task { await model.removeLocal(id: id) } },
                    expandable: true,
                    expanded: expandedAccount == id,
                    toggleExpanded: { withAnimation(Motion.smooth) { expandedAccount = expandedAccount == id ? nil : id } }
                ) {
                    viewProfileButton(.bluesky(handle: account.did))
                }
            }
        }
    }
}

// MARK: - Looks

/// A server as its chips and account rows wear it: the primary and navigation colors with the text color that contrasts with
/// each (`primaryTextColor` / `navTextColor` in `ColorMeta` terms), its name and its logo.
struct ServerLook: Equatable {
    var name: String
    var host: String
    var logoURL: URL?
    /// Drawn in place of a logo image: Bluesky's butterfly.
    var butterfly = false
    var primary: Color
    var onPrimary: Color
    var nav: Color
    var onNav: Color

    init(branding: ServerBranding, host: String, dark: Bool, logoURL: URL?) {
        let theme = AppTheme(branding: branding, dark: dark)
        name = branding.shortDisplayName(fallback: host)
        self.host = host
        self.logoURL = logoURL
        primary = theme.bar
        onPrimary = theme.onBar
        nav = Color(hex: theme.theme.navColor)
        onNav = Color(hex: theme.theme.navTextColor)
    }

    /// The navigation color of the networks that have none of their own: a medium grey (its text color is the one that contrasts).
    static let networkNavColor: UInt32 = 0x808086

    /// Mastodon and Bluesky have a brand color of their own and, in place of a navigation color, a medium grey.
    static func network(name: String, host: String, color: UInt32, dark: Bool, logoURL: URL? = nil, butterfly: Bool = false) -> ServerLook {
        var branding = ServerBranding()
        branding.name = name
        branding.shortName = name
        branding.primaryColor = color
        branding.navigationColor = networkNavColor
        var look = ServerLook(branding: branding, host: host, dark: dark, logoURL: logoURL)
        look.butterfly = butterfly
        return look
    }
}

// MARK: - Server chips

/// A square-ish chip for one server, as in the web app: on top, in its primary color, its logo and name with a reorder arrow
/// to each side and the host under them; below, in its navigation color, the switch that turns it on or off, a link to its
/// site and a button to remove it. Tapping the top fills the form's Server field. Long-press and drag it onto another to
/// reorder (the first, the app's own server, stays put).
private struct ServerChipView: View {
    let look: ServerLook
    let key: String
    let enabled: Bool
    let setEnabled: (Bool) -> Void
    let canMoveLeft: Bool
    let canMoveRight: Bool
    let move: (Int) -> Void
    let drop: (String) -> Void
    let fixed: Bool
    let external: URL?
    let remove: (() -> Void)?
    let disconnected: Bool
    let reconnect: (() -> Void)?
    /// Opens the server's information (and, for an admin of it, its settings): only a Rellm server has any.
    let info: (() -> Void)?
    let select: () -> Void

    static let width: CGFloat = 138

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                HStack(spacing: 2) {
                    arrow("chevron.left", visible: canMoveLeft, label: "Move left") { move(-1) }
                    VStack(spacing: 4) {
                        ServerLogo(look: look, size: 34)
                        Text(look.name).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    arrow("chevron.right", visible: canMoveRight, label: "Move right") { move(1) }
                }
                Text(look.host).font(.caption2).lineLimit(1).minimumScaleFactor(0.7).opacity(0.85)
                if disconnected { Text("Disconnected").font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 1).background(.red, in: Capsule()).foregroundStyle(.white) }
            }
            .foregroundStyle(look.onPrimary)
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(look.primary)
            .contentShape(Rectangle())
            .onTapGesture(perform: select)
            HStack(spacing: 8) {
                Toggle("Show \(look.name)", isOn: Binding(get: { enabled }, set: setEnabled)).labelsHidden().tint(switchTint).scaleEffect(0.8).fixedSize()
                Spacer(minLength: 0)
                if disconnected, let reconnect {
                    Button(action: reconnect) { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Reconnect")
                } else if let external {
                    BrowserLink(url: external) { Image(systemName: "arrow.up.right.square") }.accessibilityLabel("Open \(look.host)")
                }
                if let info {
                    Button(action: info) { Image(systemName: "info.circle") }.accessibilityLabel("\(look.name) server info")
                }
                if let remove {
                    Button(action: remove) { Image(systemName: "xmark") }.accessibilityLabel("Remove \(look.name)")
                }
            }
            .font(.footnote.weight(.bold))
            .foregroundStyle(look.onNav)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(look.nav)
        }
        .frame(width: Self.width)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.secondary.opacity(0.35), lineWidth: 0.5))
        .opacity(enabled ? 1 : 0.55)
        .modifier(ReorderDrag(key: key, fixed: fixed, drop: drop))
        .accessibilityElement(children: .contain)
    }

    /// The switch sits on the chip's nav-colored footer, so a nav-colored track would vanish into it (the white nav of a
    /// Mastodon or Bluesky chip especially): it takes the chip's primary color, or the system green when that is no different.
    private var switchTint: Color { look.primary == look.nav ? .green : look.primary }

    private func arrow(_ symbol: String, visible: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.caption.weight(.bold)).frame(width: 18, height: 30)
        }
        .buttonStyle(.plain)
        // Always laid out (just faded when it can't be used), so a chip's width doesn't change with its place.
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityLabel(label)
        .accessibilityHidden(!visible)
    }
}

/// A server's logo (or its first letter until it loads, or when it has none).
private struct ServerLogo: View {
    let look: ServerLook
    let size: CGFloat

    var body: some View {
        Group {
            if look.butterfly {
                // (In the chip's contrasting color: the butterfly's own blue would vanish on Bluesky's blue chip.)
                BlueskyButterfly().fill(look.onPrimary).padding(size * 0.08)
            } else if let url = look.logoURL {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFit() } else { letter }
                }
            } else {
                letter
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityHidden(true)
    }

    private var letter: some View {
        ZStack {
            look.onPrimary.opacity(0.18)
            Text(AvatarInitial.letter(for: look.name)).font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(look.onPrimary)
        }
    }
}

/// Lift-and-drop reordering: the dragged item's key travels as text, the item dropped on takes its place.
private struct ReorderDrag: ViewModifier {
    let key: String
    let fixed: Bool
    let drop: (String) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay { if targeted { RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 2) } }
            .modifier(MaybeDraggable(key: key, enabled: !fixed))
            .dropDestination(for: String.self) { items, _ in
                guard let dragged = items.first, dragged != key else { return false }
                drop(dragged)
                return true
            } isTargeted: { targeted = $0 }
    }
}

private struct MaybeDraggable: ViewModifier {
    let key: String
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled { content.draggable(key) } else { content }
    }
}

// MARK: - Account chips

/// One account, as in the web app: a row in its server's primary color with the account's name and, in the server's
/// navigation color, which server it is on; the switch that turns it on or off, up/down arrows to reorder it and a menu to
/// sign out. A Rellm account opens to show its storage, subscriptions and AI models.
private struct AccountChipView<Details: View>: View {
    let look: ServerLook
    let key: String
    let title: String
    let badge: String
    let avatar: URL?
    let problem: String?
    let enabled: Bool
    let setEnabled: (Bool) -> Void
    let canMoveUp: Bool
    let canMoveDown: Bool
    let move: (Int) -> Void
    let drop: (String) -> Void
    /// What the ✕ asks before it does `remove`.
    let removeQuestion: SignOutQuestion
    let remove: () -> Void
    let expandable: Bool
    let expanded: Bool
    let toggleExpanded: () -> Void
    @ViewBuilder var details: () -> Details
    @State private var confirmsRemoval = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(spacing: 0) {
                    arrow("chevron.up", visible: canMoveUp, label: "Move up") { move(-1) }
                    arrow("chevron.down", visible: canMoveDown, label: "Move down") { move(1) }
                }
                Toggle("Use \(title)", isOn: Binding(get: { enabled }, set: setEnabled)).labelsHidden().tint(look.nav).scaleEffect(0.85).fixedSize()
                Button(action: toggleExpanded) {
                    HStack(spacing: 8) {
                        AvatarView(url: avatar, name: title, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.subheadline.weight(.bold)).lineLimit(1)
                            if let problem {
                                Text(problem).font(.caption2).lineLimit(2)
                            } else {
                                Text(badge)
                                    .font(.caption2.weight(.semibold)).lineLimit(1)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(look.nav, in: Capsule())
                                    .foregroundStyle(look.onNav)
                            }
                        }
                        Spacer(minLength: 0)
                        if expandable {
                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).rotationEffect(.degrees(expanded ? 90 : 0))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!expandable)
                Button { confirmsRemoval = true } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(removeQuestion.action) \(title)")
                .confirmsSignOut(removeQuestion, isPresented: $confirmsRemoval, remove)
            }
            .foregroundStyle(look.onPrimary)
            .padding(8)
            if expanded && expandable {
                details()
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(Color.primary)
                    .background(Color(.systemBackground).opacity(0.92))
                    .transition(.opacity)
            }
        }
        .background(look.primary.opacity(enabled ? 1 : 0.55))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .modifier(ReorderDrag(key: key, fixed: false, drop: drop))
        .accessibilityElement(children: .contain)
    }

    private func arrow(_ symbol: String, visible: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.caption2.weight(.bold)).frame(width: 24, height: 18) }
            .buttonStyle(.plain)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityLabel(label)
            .accessibilityHidden(!visible)
    }
}

/// A Rellm account's storage, subscriptions and AI models, loaded when its row opens.
private struct RellmAccountDetails: View {
    let account: RellmAccount
    @ObservedObject var details: AccountDetailsModel
    let openMyMedia: (() -> Void)?
    let openMarket: (() -> Void)?
    @Environment(\.accountsPanelOpen) private var panelOpen

    var body: some View {
        let loaded = details.details[account.id]
        VStack(alignment: .leading, spacing: 10) {
            StorageMeter(details: loaded, loading: details.loading.contains(account.id))
            HStack {
                if let openMyMedia { Button(action: openMyMedia) { Label("My Media", systemImage: "photo.on.rectangle") }.buttonStyle(.bordered) }
                if let openMarket { Button(action: openMarket) { Label("Market", systemImage: "cart") }.buttonStyle(.bordered) }
            }
            .font(.footnote)
            VStack(alignment: .leading, spacing: 4) {
                Label("Subscriptions", systemImage: "creditcard").font(.footnote.weight(.semibold))
                if loaded?.failed.contains("subscriptions") == true {
                    Text("Couldn't load subscriptions.").font(.footnote).foregroundStyle(.secondary)
                } else if let subs = loaded?.subscriptions, !subs.isEmpty {
                    ForEach(subs) { sub in SubscriptionRow(item: sub) }
                } else if loaded != nil {
                    Text("None").font(.footnote).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Label("AI models", systemImage: "sparkles").font(.footnote.weight(.semibold))
                if loaded?.failed.contains("ai") == true {
                    Text("Couldn't load AI models.").font(.footnote).foregroundStyle(.secondary)
                } else if let models = loaded?.aiModels, !models.isEmpty {
                    ForEach(models) { item in
                        HStack {
                            Text(item.name).font(.footnote)
                            Spacer()
                            Text(item.granted ? "Shared with you" : item.provider).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else if loaded != nil {
                    Text("None").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        // (Each time the panel opens, not while it is kept built and closed.)
        .task(id: panelOpen) { if panelOpen { await details.load(account) } }
    }
}

private struct OpenKey: Equatable {
    let open: Bool
    let servers: [String]
}

private struct AccountsPanelOpenKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// Whether the Accounts panel is open (it is kept built while closed, so what runs when it appears waits for this).
    var accountsPanelOpen: Bool {
        get { self[AccountsPanelOpenKey.self] }
        set { self[AccountsPanelOpenKey.self] = newValue }
    }
}

// MARK: - Add an account or a server

/// The "Add Account/Server" form's fields, kept by the panel so a tapped server chip can fill them.
struct AddFormState: Equatable {
    enum Network: String, CaseIterable, Identifiable {
        case rellm = "Rellm", mastodon = "Mastodon", bluesky = "Bluesky"
        var id: String { rawValue }
    }

    var open = false
    var network: Network = .rellm
    var server = ""
    var username = ""
    var password = ""
    var instance = ""
    var handle = ""
    var appPassword = ""
    /// Text/email code sign-in (`ContactSignIn.swift`): the method picked, the phone number or email typed, the consent box,
    /// the code, and the challenge once a code has been sent. `codeRequest` counts requests, so a reply to one the form has
    /// moved on from (another method picked, the code step backed out of) is dropped -- the web app's `replyIsCurrent`.
    var loginMethod: ContactLoginMethod = .password
    var contact = ""
    var consent = false
    var code = ""
    var challenge: VerificationChallenge?
    /// The server and contact the challenge's code was sent for: the code (and the contact) go back to exactly those, whatever
    /// the form says by then -- never to another server the reader has switched the Server field to.
    var challengeHost: String?
    var challengeContact: ContactLogin?
    var codeRequest = 0

    /// Picks a sign-in method. Each has its own contact value and consent (agreeing to a text isn't agreeing to an email),
    /// so nothing carries over.
    mutating func pick(_ method: ContactLoginMethod) {
        guard method != loginMethod else { return }
        loginMethod = method
        resetCode(keepContact: false)
    }

    /// Backs out of the code step (or clears it all), abandoning any request in flight.
    mutating func resetCode(keepContact: Bool) {
        if !keepContact { contact = ""; consent = false }
        code = ""
        challenge = nil
        challengeHost = nil
        challengeContact = nil
        codeRequest += 1
    }

    mutating func select(network: Network, host: String) {
        withAnimation(Motion.smooth) {
            open = true
            self.network = network
            switch network {
            case .rellm: server = host
            case .mastodon: instance = host
            case .bluesky: break
            }
        }
    }
}

/// The form the web app's panel has under its accounts: a button that opens it, then Rellm / Mastodon / Bluesky tabs with a
/// back arrow. Rellm: the Server field first (with a clear button); a server the app doesn't know yet offers "Add Server",
/// one it knows opens the Username and Password fields and the Log In / Create Account buttons -- tinted with that server's
/// own colors.
private struct AddAccountOrServer: View {
    @ObservedObject var model: AccountsModel
    @Binding var state: AddFormState
    let servers: [String]
    let lookFor: (String) -> ServerLook
    @EnvironmentObject private var session: NativeSession
    /// The sign-in methods each server offered (`AccountsModel.loginMethods`), asked once per server.
    @State private var methodsByHost: [String: [ContactLoginMethod]] = [:]
    /// "Create Account" was tapped: the server's terms are up, and only accepting them makes the account.
    @State private var pendingSignUp: PendingSignUp?
    @Environment(\.accountsPanelOpen) private var panelOpen

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // The three forms sit side by side, in the tabs' order, and slide as the tabs are switched: Rellm to Bluesky
            // or Mastodon moves toward the left, back again toward the right. The height follows the shown form's.
            // Always built (folded to nothing while the button is shown), so opening it is only an animation: built when it
            // opens, the first time hitched (the text fields' first use) and laid itself out once before measuring.
            SlidingPager(pages: AddFormState.Network.allCases, selection: state.network, collapsed: !state.open) { network in
                switch network {
                case .rellm: rellm
                case .mastodon: mastodon
                case .bluesky: bluesky
                }
            }
            // (The gap under the header is only there while the forms are.)
            .padding(.top, state.open ? 10 : 0)
        }
        .animation(Motion.smooth, value: state.open)
        .animation(Motion.smooth, value: state.network)
        .sheet(item: $pendingSignUp) { pending in
            TermsSheet(
                title: pending.terms.serverName, subtitle: "Create \(pending.username) on \(pending.host)",
                sections: pending.terms.sections, host: pending.host, look: lookFor(pending.host),
                cancelTitle: "Cancel", cancel: { pendingSignUp = nil }
            ) {
                pendingSignUp = nil
                Task { await createAccount(pending) }
            }
        }
    }

    /// The server whose colors tint the form: the one typed in the Server field when it is a known server, else the app's own.
    private var themeHost: String {
        let typed = normalized(state.server)
        return servers.contains(typed) ? typed : session.mainHost
    }

    private var look: ServerLook { lookFor(themeHost) }

    private func normalized(_ text: String) -> String { ServerEndpoint(text)?.host ?? text.trimmingCharacters(in: .whitespaces).lowercased() }

    private var knownServer: Bool { servers.contains(normalized(state.server)) }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        if !state.open {
            Button { withAnimation(Motion.smooth) { state.open = true } } label: {
                Text("Add Account/Server…").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .buttonStyle(ThemedButtonStyle(look: look))
        } else {
            HStack(spacing: 6) {
                if !session.book.isEmpty {
                    Button { withAnimation(Motion.smooth) { state.open = false } } label: { Text("←").font(.subheadline.weight(.bold)).frame(width: 36, height: 34) }
                        .buttonStyle(ThemedButtonStyle(look: look, filled: false))
                        .disabled(model.isBusy)
                        .accessibilityLabel("Back")
                }
                ForEach(AddFormState.Network.allCases) { network in
                    Button { withAnimation(Motion.smooth) { state.network = network } } label: {
                        Text(network.rawValue).font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(ThemedButtonStyle(look: look, filled: state.network == network))
                    .accessibilityAddTraits(state.network == network ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Rellm

    private var rellm: some View {
        VStack(alignment: .leading, spacing: 10) {
            ClearableField(title: "Server", text: $state.server, keyboard: .URL, content: .URL, disabled: model.isBusy)
                .onSubmit { Task { await addServer() } }
            // A server the app doesn't know yet: add it first (the web app's "Add Server").
            if showsAddServer {
                Button { Task { await addServer() } } label: {
                    Text(model.isBusy ? "Checking…" : "Add Server").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                }
                .buttonStyle(ThemedButtonStyle(look: look, nav: true))
                .disabled(model.isBusy)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if knownServer {
                // Username, Password and the buttons (only for the app's own server: `PasswordSignIn`) appear (and go) together, the form growing (shrinking) around them.
                VStack(alignment: .leading, spacing: 10) {
                    // Password / Text message / Email, when the server offers more than the password.
                    if offersPassword && methods.count > 1 {
                        Picker("Sign in with", selection: Binding(get: { method }, set: { picked in withAnimation(Motion.smooth) { state.pick(picked) } })) {
                            ForEach(methods) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .disabled(model.isBusy)
                        .blocksTabSwipe()
                    }
                    if offersPassword {
                        if method == .password {
                            passwordFields
                        } else {
                            codeFields
                        }
                    }
                    browserSignInFields
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(Motion.smooth, value: knownServer)
        .animation(Motion.smooth, value: offersPassword)
        .animation(Motion.smooth, value: showsAddServer)
        .animation(Motion.smooth, value: method)
        .animation(Motion.smooth, value: state.challenge)
        // The code was sent by one server: pointing the form at another abandons that step.
        .onChange(of: state.server) { old, new in
            // A password typed or filled for one server never goes to another.
            if normalized(old) != normalized(new) { state.password = "" }
            if let host = state.challengeHost, normalized(state.server) != host {
                withAnimation(Motion.smooth) { state.resetCode(keepContact: false) }
            }
        }
        .task(id: knownServer ? normalized(state.server) : "") {
            guard knownServer else { return }
            let host = normalized(state.server)
            // (Only an answer is remembered: a lookup that failed or was cancelled is tried again next time.)
            if methodsByHost[host] == nil, let found = await model.loginMethods(host: host), !Task.isCancelled { methodsByHost[host] = found }
        }
    }

    /// Whether the typed server is signed in to here, by password or code, rather than only through its own page.
    private var offersPassword: Bool {
        PasswordSignIn.isOffered(
            server: normalized(state.server), ownHost: session.mainHost, otherHostsAllowed: session.preferences.passwordSignInOnOtherHosts)
    }

    /// "Sign in from <server>…": the server's own sign-in page in the reader's own browser, where their password manager matches it by
    /// host and the app never sees the password (the web app's `UI.signInFromButton`, the other way round). With the Debug tab's
    /// "Sign in Via Webview" on, a second, warned-against button shows the same page in the Accounts panel's web tab.
    @ViewBuilder
    private var browserSignInFields: some View {
        let host = normalized(state.server)
        VStack(alignment: .leading, spacing: 8) {
            // Not for the app's own server: the browser would keep the tap on the return link (same host as the page) in the browser
            // instead of opening the app, and the form above already gets this host's saved login from the password manager.
            if host.lowercased() != session.mainHost.lowercased() {
                Button { Task { await model.signInFromBrowser(host: host) } } label: {
                    Text("Sign in from \(host)…").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                }
                .buttonStyle(ThemedButtonStyle(look: look, nav: true))
                .disabled(model.isBusy)
                Text("Opens your browser to sign in on \(host) itself, then brings you back here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // (Nor the web view for the app's own server: with no return link it could never finish -- see the note above.)
            if session.preferences.signsInViaWebView && host.lowercased() != session.mainHost.lowercased() {
                Button { Task { await model.signInInWebView(host: host) } } label: {
                    Text("Sign in Via Webview").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                }
                .buttonStyle(ThemedButtonStyle(look: look, filled: false))
                .disabled(model.isBusy)
                Text(WebSignInTab.warning).font(.caption.weight(.semibold)).foregroundStyle(.orange)
            }
        }
        .animation(Motion.smooth, value: session.preferences.signsInViaWebView)
    }

    /// The ways the typed server lets people sign in (just the password until it has said).
    private var methods: [ContactLoginMethod] { methodsByHost[normalized(state.server)] ?? [.password] }

    /// The method in use: the one picked, if the typed server offers it.
    private var method: ContactLoginMethod { methods.contains(state.loginMethod) ? state.loginMethod : .password }

    @ViewBuilder
    private var passwordFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            // AutoFill sees only the app's associated hosts, never the Server field, so the fields are offered for filling only while the
            // typed server is one of them (and the password is dropped when the server changes: see `onChange(of: state.server)`).
            let fillable = AppConfiguration.loginHosts(ownHost: session.mainHost).contains(normalized(state.server).lowercased())
            TextField("Username", text: $state.username)
                .textContentType(fillable ? .username : nil).textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            SecureField("Password", text: $state.password).textContentType(fillable ? .password : nil).textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                Button { Task { await signIn() } } label: {
                    Text("Log In").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                }
                .buttonStyle(ThemedButtonStyle(look: look))
                Button { Task { await startSignUp() } } label: {
                    Text("Create Account").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                }
                .buttonStyle(ThemedButtonStyle(look: look, filled: false))
            }
            .disabled(state.username.isEmpty || state.password.isEmpty || model.isBusy)
        }
    }

    /// Text/email sign-in: the phone number or email and the consent box, then -- once a code is sent -- the code, its
    /// expiry and "Resend code" (counting down until the server allows another), as the web app's `ContactAuthView`.
    @ViewBuilder
    private var codeFields: some View {
        if let challenge = state.challenge {
            VStack(alignment: .leading, spacing: 10) {
                Text("We sent a code to \(ContactAuth.sentToLabel(challenge.sentTo)). Enter it to sign in.")
                    .font(.footnote)
                TextField("6-digit code", text: Binding(get: { state.code }, set: { state.code = ContactAuth.sanitizeCode($0) }))
                    .textContentType(.oneTimeCode).keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await submitCode() } }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: 8) {
                        if let note = ContactAuth.expiryNote(challenge, now: context.date) {
                            Text(note).font(.caption).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            Button { Task { await submitCode() } } label: {
                                Text("Log In").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                            }
                            .buttonStyle(ThemedButtonStyle(look: look))
                            .disabled(!ContactAuth.codeIsComplete(state.code) || model.isBusy)
                            let wait = ContactAuth.resendSecondsLeft(challenge, now: context.date)
                            Button { Task { await sendCode() } } label: {
                                Text(wait > 0 ? "Resend (\(ContactAuth.formatCountdown(wait)))" : "Resend Code")
                                    .font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                                    .monospacedDigit()
                            }
                            .buttonStyle(ThemedButtonStyle(look: look, filled: false))
                            .disabled(wait > 0 || model.isBusy)
                        }
                    }
                }
                Button(method == .sms ? "Use a different number" : "Use a different address") {
                    withAnimation(Motion.smooth) { state.resetCode(keepContact: true) }
                }
                .font(.footnote)
                .disabled(model.isBusy)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if method == .sms {
                    TextField("Phone number", text: $state.contact)
                        .textContentType(.telephoneNumber).keyboardType(.phonePad)
                        .textFieldStyle(.roundedBorder)
                    Text("Include your country code, like +19195551234.").font(.caption).foregroundStyle(.secondary)
                } else {
                    TextField("Email", text: $state.contact)
                        .textContentType(.emailAddress).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                }
                Toggle(isOn: $state.consent) {
                    Text(ContactAuth.consentText(method)).font(.caption)
                }
                .toggleStyle(.switch)
                Button { Task { await sendCode() } } label: {
                    Text(model.isBusy ? "Sending…" : "Send Code").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                }
                .buttonStyle(ThemedButtonStyle(look: look))
                .disabled(!ContactAuth.canSendCode(method: method, contact: state.contact, consent: state.consent) || model.isBusy)
            }
        }
    }

    /// The first phase (and "Resend Code"): asks the server to send a code.
    private func sendCode() async {
        // A resend goes to the server and contact the code step was opened for.
        guard let contact = state.challengeContact ?? ContactAuth.contact(method: method, typed: state.contact) else { return }
        let host = state.challengeHost ?? normalized(state.server)
        state.codeRequest += 1
        let request = state.codeRequest
        let step = await model.codeSignIn(host: host, contact: contact, code: nil, consent: state.consent)
        // (A first send's reply is dropped if the Server field has been pointed somewhere else meanwhile: the form must never show
        // one server's challenge under another.)
        guard state.codeRequest == request, state.challengeHost == host || normalized(state.server) == host,
            case .challenge(let challenge) = step
        else { return }
        withAnimation(Motion.smooth) {
            state.code = ""
            state.challenge = challenge
            state.challengeHost = host
            state.challengeContact = contact
        }
    }

    /// The second phase: signs in with the code.
    private func submitCode() async {
        guard ContactAuth.codeIsComplete(state.code), !model.isBusy, state.challenge != nil,
              let host = state.challengeHost, let contact = state.challengeContact else { return }
        state.codeRequest += 1
        let request = state.codeRequest
        let step = await model.codeSignIn(host: host, contact: contact, code: state.code, consent: state.consent)
        guard state.codeRequest == request, step == .signedIn else { return }
        withAnimation(Motion.smooth) {
            state.resetCode(keepContact: false)
            state.open = false
        }
    }

    /// The "Add Server" button is offered for a server the app doesn't know yet.
    private var showsAddServer: Bool { !knownServer && !state.server.trimmingCharacters(in: .whitespaces).isEmpty }

    private func addServer() async {
        if await model.addServer(state.server) { state.server = normalized(state.server) }
    }

    private func signIn() async {
        if await model.signIn(host: normalized(state.server), username: state.username, password: state.password) { finishPasswordForm() }
    }

    /// Fetches the server's terms and puts them up (the web app's Create Account confirmation).
    private func startSignUp() async {
        let host = normalized(state.server)
        let username = state.username
        let password = state.password
        guard let terms = await model.signUpTerms(host: host) else { return }
        // Nothing comes up over a form that was closed or changed while the server answered.
        guard panelOpen, state.open, normalized(state.server) == host, state.username == username, state.password == password else { return }
        pendingSignUp = PendingSignUp(host: host, username: username, password: password, terms: terms)
    }

    private func createAccount(_ pending: PendingSignUp) async {
        if await model.createAccount(host: pending.host, username: pending.username, password: pending.password, accepting: pending.terms) { finishPasswordForm() }
    }

    private func finishPasswordForm() {
        state.password = ""
        state.username = ""
        withAnimation(Motion.smooth) { state.open = false }
    }

    // MARK: Mastodon

    private var mastodon: some View {
        VStack(alignment: .leading, spacing: 10) {
            ClearableField(title: "Server (e.g. mastodon.social)", text: $state.instance, keyboard: .URL, content: .URL, disabled: model.isBusy)
            Text("Connect signs you in on your server's own page; the app never sees your password. Add Server only reads its public posts.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button { Task { if await model.browseMastodon(state.instance) { state.instance = "" } } } label: {
                    Text("Add Server").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                }
                .buttonStyle(ThemedButtonStyle(look: look, nav: true))
                Button {
                    Task { if await model.connectMastodon(instance: state.instance) { state.instance = ""; withAnimation(Motion.smooth) { state.open = false } } }
                } label: {
                    Text("Connect").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                }
                .buttonStyle(ThemedButtonStyle(look: look))
            }
            .disabled(state.instance.trimmingCharacters(in: .whitespaces).isEmpty || model.isBusy)
        }
    }

    // MARK: Bluesky

    private var bluesky: some View {
        VStack(alignment: .leading, spacing: 10) {
            ClearableField(title: "Handle (e.g. you.bsky.social)", text: $state.handle, keyboard: .default, content: .username, disabled: model.isBusy)
            SecureField("App Password", text: $state.appPassword).textFieldStyle(.roundedBorder)
            Text("Use an App Password, not your account password.").font(.footnote).foregroundStyle(.secondary)
            if let url = URL(string: "https://bsky.app/settings/app-passwords") {
                BrowserLink(url: url) { Text("Create an App Password") }.font(.footnote)
            }
            Button {
                Task {
                    if await model.connectBluesky(handle: state.handle, appPassword: state.appPassword) {
                        state.handle = ""
                        state.appPassword = ""
                        withAnimation(Motion.smooth) { state.open = false }
                    }
                }
            } label: {
                Text("Connect").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
            }
            .buttonStyle(ThemedButtonStyle(look: look))
            .disabled(state.handle.isEmpty || state.appPassword.isEmpty || model.isBusy)
        }
    }
}

/// A sign-up waiting on the reader's acceptance of the server's terms.
private struct PendingSignUp: Identifiable {
    let id = UUID()
    let host: String
    let username: String
    let password: String
    let terms: SignUpTerms
}

/// The server's description, privacy policy and media policy, to be read to the end before "Accept and Continue" creates the
/// account (the web app's `createAccountConfirmationModal`).
struct TermsSheet: View {
    let title: String
    let subtitle: String
    let sections: [SignUpTerms.Section]
    let host: String
    let look: ServerLook
    var cancelTitle: String
    let cancel: () -> Void
    /// Why accepting didn't go through, and whether it is being sent.
    var error: String? = nil
    var isBusy = false
    let accept: () -> Void
    @State private var reachedEnd = false
    @State private var viewportHeight: CGFloat = 0
    @State private var contentBottom: CGFloat = .infinity

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(title).font(.title3.bold())
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                        VStack(alignment: .leading, spacing: 6) {
                            if !section.title.isEmpty { Text(section.title).font(.headline) }
                            // (Images become their alt text: reading a server's terms fetches nothing from a host it chose.)
                            RichBlocksView(blocks: MarkdownParser(base: URL(string: "https://\(host)/")).parse(section.markdown).withoutImages)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: SignUpTermsBottom.self, value: proxy.frame(in: .named("signUpTerms")).maxY)
                })
            }
            .coordinateSpace(name: "signUpTerms")
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { viewportHeight = proxy.size.height; checkEnd() }
                    // measurement-ok: only compared, to see whether the end has been shown.
                    .onChange(of: proxy.size.height) { _, height in viewportHeight = height; checkEnd() }
            })
            // measurement-ok: only compared, to see whether the end has been shown.
            .onPreferenceChange(SignUpTermsBottom.self) { bottom in
                contentBottom = bottom
                checkEnd()
            }
            Divider()
            VStack(spacing: 8) {
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                if !reachedEnd { Text("Scroll to the end to continue.").font(.caption).foregroundStyle(.secondary) }
                HStack(spacing: 8) {
                    Button(action: cancel) {
                        Text(cancelTitle).font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                    }
                    .buttonStyle(ThemedButtonStyle(look: look, filled: false))
                    .disabled(isBusy)
                    Button(action: accept) {
                        Text("Accept and Continue").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                    }
                    .buttonStyle(ThemedButtonStyle(look: look))
                    .disabled(!reachedEnd || isBusy)
                }
            }
            .padding()
        }
        // Links in the terms open in the browser, not on a page hidden under this sheet.
        .environment(\.openURL, OpenURLAction { _ in .systemAction })
    }

    /// Once the end has been on screen it stays accepted-able; text that fits without scrolling counts at once.
    private func checkEnd() {
        if viewportHeight > 0, contentBottom <= viewportHeight + 2 { reachedEnd = true }
    }
}

private struct SignUpTermsBottom: PreferenceKey {
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// A text field with a clear button (the web app's `fieldClearButton`).
private struct ClearableField: View {
    let title: String
    @Binding var text: String
    let keyboard: UIKeyboardType
    let content: UITextContentType
    let disabled: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField(title, text: $text)
                .textContentType(content).keyboardType(keyboard).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
            }
        }
        .padding(8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        .disabled(disabled)
    }
}

/// The form's buttons, in a server's colors: primary with its contrasting text (or, `nav`, the navigation color), or an
/// outline of the primary color when not `filled`.
private struct ThemedButtonStyle: ButtonStyle {
    let look: ServerLook
    var filled = true
    var nav = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = nav ? look.nav : look.primary
        let text = nav ? look.onNav : look.onPrimary
        configuration.label
            .foregroundStyle(filled ? text : fill)
            .background(filled ? fill : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(fill, lineWidth: filled ? 0 : 1.5))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}


/// One account's My Media, in a sheet. A video started in here is shown by a cover of the sheet's own (the app's cover can't be
/// presented from under a sheet).
private struct MyMediaSheet: View {
    let account: RellmAccount
    let done: () -> Void
    @EnvironmentObject private var video: VideoCenter

    var body: some View {
        NavigationStack {
            MyMediaView(accountId: account.id)
                .environment(\.barInset, 12)
                .errorPopoverHost()
                .navigationTitle("My Media")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
        }
        .fullScreenCover(isPresented: video.presentation(in: .myMedia)) {
            VideoViewer(center: video).environment(\.mediaAuthorizer, video.authorizer)
        }
    }
}

/// Tells the video player a sheet is up, so it presents its viewer there.
private struct VideoSheetFlag: ViewModifier {
    let sheetUp: Bool
    @EnvironmentObject private var video: VideoCenter

    func body(content: Content) -> some View {
        content.onChange(of: sheetUp) { _, up in video.sheetUp = up }
    }
}

/// The card's width: exactly `width` when the container's room is known (never more than it has, whatever the content would like),
/// else the old "up to 400 pt".
private struct CardWidth: ViewModifier {
    let width: CGFloat?

    @ViewBuilder func body(content: Content) -> some View {
        if let width {
            content.frame(width: width)
        } else {
            content.frame(maxWidth: AccountsCardGeometry.maxWidth)
        }
    }
}

/// Sizes its one child to its natural height, at most `room` -- unless even the child's least height (what it needs when the scrolling
/// part has been squeezed to nothing: the Accounts card's header, tabs and form) is more, which wins. The parent bottom-aligns the card
/// over the keyboard, so the excess goes off the top of the screen, never under the keyboard.
private struct LiftedCardLayout: Layout {
    var room: CGFloat

    var animatableData: CGFloat {
        get { room }
        set { room = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let card = subviews.first else { return .zero }
        let natural = card.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let least = card.sizeThatFits(ProposedViewSize(width: proposal.width, height: 0))
        return CGSize(width: natural.width, height: min(natural.height, max(room, least.height)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        card.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
