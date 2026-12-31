import SwiftUI

/// Every signed-in account's sessions on one page: the web app's `/sessions`. "My Sessions" lists each Rellm account -- switched-off
/// ones too, since switching an account off only stops the app using it -- under its avatar and name, each device with when it was
/// last active, renamed or signed out; an admin also gets the "Admin" tab (`GetAccountSessions`, one server at a time). The lists are
/// asked for again every 10 seconds (5 s / 30 s / 1 min selectable, or paused) and animate to what the server says.
/// (A single account's list is also reachable from its profile: `SessionsPage`.)
struct AllSessionsPage: View {
    enum Tab: String, CaseIterable, Identifiable {
        case mine = "My Sessions", admin = "Admin"
        var id: String { rawValue }
    }

    @EnvironmentObject private var session: NativeSession
    @Environment(\.barInset) private var barInset
    /// Not while another tab, or a panel over this one, is showing: the page stays built but reads nothing.
    @Environment(\.tabIsFront) private var tabIsFront
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = AllSessionsModel()
    @State private var tab: Tab = .mine
    @State private var interval = SessionsRefreshInterval.standard
    @State private var paused = false
    /// The server the Admin tab shows (when the reader is an admin on several); nil = the first one.
    @State private var adminHost: String?
    /// The admin listing's accounts that are unfolded (all start folded, as on the web).
    @State private var expanded: Set<String> = []
    /// The reader's own accounts that are folded away (all start open, as on the web).
    @State private var collapsed: Set<String> = []

    /// What makes the polling start over: another tab, interval or server, an account coming or going, or pausing/resuming.
    private struct PollKey: Hashable {
        var tab: Tab
        var interval: SessionsRefreshInterval
        var paused: Bool
        var showing: Bool
        var accounts: [String]
        /// The admin account the Admin tab acts as (not just its server: the first eligible admin there can change).
        var adminAccountId: String?
    }

    var body: some View {
        let accounts = SessionsOverview.accounts(in: session.book)
        let admins = SessionsOverview.adminAccounts(in: session.book) { session.isAdmin(accountId: $0.id) }
        let isAdmin = !admins.isEmpty
        let shownTab: Tab = isAdmin ? tab : .mine
        let adminAccount = admins.first { $0.host == adminHost } ?? admins.first
        List {
            if isAdmin {
                Picker("Sessions", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            controls
            if shownTab == .admin, let adminAccount {
                if admins.count > 1 { serverPicker(admins, selected: adminAccount) }
                AdminSessionsRows(model: model.admin(for: adminAccount, session: session), expanded: $expanded)
            } else if accounts.isEmpty {
                Text("No one is signed in.").foregroundStyle(.secondary)
            } else {
                ForEach(accounts) { account in
                    AccountSessionsSection(
                        account: account, model: model.card(for: account, session: session),
                        isExpanded: Binding(
                            get: { !collapsed.contains(account.id) },
                            set: { open in if open { collapsed.remove(account.id) } else { collapsed.insert(account.id) } }
                        ))
                }
            }
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .barTitle("Sessions")
        .navigationBarTitleDisplayMode(.inline)
        .animation(Motion.smooth, value: accounts.map(\.id))
        .task(id: PollKey(tab: shownTab, interval: interval, paused: paused, showing: tabIsFront && scenePhase == .active, accounts: accounts.map(\.id), adminAccountId: adminAccount?.id)) {
            model.prune(keeping: accounts)
            await model.poll(tab: shownTab == .admin ? .admin : .mine, accounts: accounts, admin: adminAccount, every: paused || !tabIsFront || scenePhase != .active ? nil : interval, session: session)
        }
        // An account on another server can reuse a local user ID, so what was unfolded on one server isn't unfolded on the next.
        .onChange(of: adminAccount?.host) { _, _ in expanded = [] }
        .refreshable { await model.refresh(tab: shownTab == .admin ? .admin : .mine, accounts: accounts, admin: adminAccount, session: session) }
    }

    /// How often the page refreshes, and pause/resume. The spinner is always laid out and only fades, so it never shifts the rest.
    private var controls: some View {
        HStack(spacing: 12) {
            ProgressView().opacity(model.refreshing ? 1 : 0).accessibilityLabel(model.refreshing ? "Refreshing" : "")
            Spacer()
            Menu {
                Picker("Refresh interval", selection: $interval) {
                    ForEach(SessionsRefreshInterval.allCases) { Text($0.label).tag($0) }
                }
            } label: {
                Label(interval.label, systemImage: "timer").font(.subheadline)
            }
            .accessibilityLabel("Refresh interval")
            Button { paused.toggle() } label: {
                Image(systemName: paused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(paused ? "Resume refreshing" : "Pause refreshing")
        }
        .listRowBackground(Color.clear)
        .animation(Motion.smooth, value: model.refreshing)
    }

    private func serverPicker(_ admins: [RellmAccount], selected: RellmAccount) -> some View {
        Picker("Server", selection: Binding(get: { selected.host }, set: { adminHost = $0 })) {
            ForEach(admins) { Text($0.host).tag($0.host) }
        }
    }
}

/// One account's card: its avatar and name, folding open to its devices as the Admin tab's accounts do, with the rename alert for them.
private struct AccountSessionsSection: View {
    let account: RellmAccount
    @ObservedObject var model: SessionsModel
    @Binding var isExpanded: Bool
    @State private var renaming: SessionItem?
    @State private var newName = ""

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $isExpanded) {
                MySessionsRows(model: model, renaming: $renaming, newName: $newName)
            } label: {
                HStack(spacing: 10) {
                    AvatarView(url: account.avatarURL, name: account.shownName, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.shownName).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("@\(account.username)@\(account.host)" + (account.enabled ? "" : " · switched off"))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if !model.items.isEmpty {
                            Text(model.items.count == 1 ? "1 session" : "\(model.items.count) sessions").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .alert("Rename device", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let item = renaming { Task { await model.rename(item, to: newName) } }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }
}

/// The page's models: one `SessionsModel` per account and one `AdminSessionsModel` per server, kept while the page is up so a
/// poll updates what is on screen rather than starting over.
@MainActor
final class AllSessionsModel: ObservableObject {
    enum Which { case mine, admin }
    private enum Load {
        case devices(SessionsModel)
        case accounts(AdminSessionsModel)
    }

    @Published private(set) var refreshing = false
    private var cards: [String: SessionsModel] = [:]
    private var admins: [String: AdminSessionsModel] = [:]
    /// Reads in flight, so the spinner stays up until the last one is done.
    private var inFlight = 0

    func card(for account: RellmAccount, session: NativeSession) -> SessionsModel {
        if let existing = cards[account.id] { return existing }
        let model = SessionsModel(session: session, account: account)
        cards[account.id] = model
        return model
    }

    func admin(for account: RellmAccount, session: NativeSession) -> AdminSessionsModel {
        // Per account, not per server: the first eligible admin on a server can change, and a model pins the account it acts as.
        if let existing = admins[account.id] { return existing }
        let model = AdminSessionsModel(session: session, account: account)
        admins[account.id] = model
        return model
    }

    /// Forgets the models of accounts that are gone (signed out, session ended), so a later sign-in starts from the server.
    func prune(keeping accounts: [RellmAccount]) {
        let ids = Set(accounts.map(\.id))
        cards = cards.filter { ids.contains($0.key) }
        admins = admins.filter { ids.contains($0.key) }
    }

    /// What `tab` shows: every account's devices, or the admin server's accounts. One load per server read.
    private func loads(tab: Which, accounts: [RellmAccount], admin: RellmAccount?, session: NativeSession) -> [Load] {
        switch tab {
        case .mine: return accounts.map { .devices(card(for: $0, session: session)) }
        case .admin: return admin.map { [.accounts(self.admin(for: $0, session: session))] } ?? []
        }
    }

    /// One read, with the spinner up while any read is in flight.
    private func read(_ load: Load) async {
        inFlight += 1
        refreshing = true
        defer {
            inFlight -= 1
            if inFlight == 0 { refreshing = false }
        }
        switch load {
        case .devices(let model): await model.load()
        case .accounts(let model): await model.load()
        }
    }

    /// Reads what `tab` shows now (pull to refresh), every read in a task of its own so a slow server doesn't hold up the others,
    /// and cancelled with the caller.
    func refresh(tab: Which, accounts: [RellmAccount], admin: RellmAccount?, session: NativeSession) async {
        let loads = loads(tab: tab, accounts: accounts, admin: admin, session: session)
        guard !loads.isEmpty else { return }
        let tasks = loads.map { load in Task { @MainActor in await self.read(load) } }
        await withTaskCancellationHandler {
            for task in tasks { await task.value }
        } onCancel: {
            for task in tasks { task.cancel() }
        }
    }

    /// Reads now and then every `interval` until cancelled; `nil` (paused) reads nothing at all. Each server runs its own loop --
    /// read, wait, read -- so a slow one never delays another's next read, and never has two reads of its own stacked.
    func poll(tab: Which, accounts: [RellmAccount], admin: RellmAccount?, every interval: SessionsRefreshInterval?, session: NativeSession) async {
        guard let interval else { return }
        let loads = loads(tab: tab, accounts: accounts, admin: admin, session: session)
        await withTaskGroup(of: Void.self) { group in
            for load in loads {
                group.addTask { @MainActor in
                    while !Task.isCancelled {
                        await self.read(load)
                        try? await Task.sleep(for: .seconds(interval.seconds))
                    }
                }
            }
        }
    }
}
