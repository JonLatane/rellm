import SwiftUI

/// The Accounts panel: every account the app uses (Rellm servers, Mastodon, Bluesky) with what each needs -- for a Rellm
/// account, its media storage, subscriptions and AI models -- the servers being read, and a form to add another account.
/// A card above the Accounts button (bottom right), not the whole screen: swipe it down or to the right to dismiss it.
struct AccountsPanel: View {
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @StateObject private var holder = Holder()
    /// The tallest the card gets (the container decides, so it never reaches under the status bar).
    var maxHeight: CGFloat = 560
    let close: () -> Void

    var body: some View {
        let model = holder.model(session: session, name: app.displayName)
        AccountsPanelContent(model: model, details: holder.details(session: session), maxHeight: maxHeight, close: close)
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: AccountsModel?
        private var detailsModel: AccountDetailsModel?
        func model(session: NativeSession, name: String) -> AccountsModel {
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
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme
    @Environment(\.tabNavigator) private var navigator
    let maxHeight: CGFloat
    let close: () -> Void
    @State private var adding = false
    @State private var myMediaFor: RellmAccount?
    @State private var drag: CGSize = .zero

    /// How far a swipe has to go (points) before letting go dismisses the panel.
    private static let dismissDistance: CGFloat = 70

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if session.storageProblem {
                        Label("This device's secure storage isn't working, so accounts may be signed out when the app closes.", systemImage: "lock.trianglebadge.exclamationmark")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    rellmSection
                    mastodonSection
                    blueskySection
                    serversSection
                    DisclosureGroup(isExpanded: $adding) {
                        AddAccountForm(model: model, servers: session.rellmServers, onDone: { withAnimation { adding = false } })
                            .padding(.top, 8)
                    } label: {
                        Label("Add an account", systemImage: "plus.circle").font(.subheadline.weight(.semibold))
                    }
                    if let message = model.message, !message.isEmpty {
                        Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: 400)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .glassCard(cornerRadius: 26)
        .overlay { if model.isBusy { ProgressView().padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
        .offset(x: max(0, drag.width), y: max(0, drag.height))
        .opacity(1 - min(0.5, Double(max(drag.width, drag.height, 0)) / 400))
        // A swipe to the right anywhere on the card also dismisses it; it can't be mistaken for scrolling (that is vertical).
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.5, value.translation.width > 0 else { return }
                    drag = CGSize(width: value.translation.width, height: 0)
                }
                .onEnded { value in finish(value, horizontalOnly: true) }
        )
        .onAppear { if session.book.isEmpty { adding = true } }
        .sheet(item: $myMediaFor) { account in
            NavigationStack {
                MyMediaView(accountId: account.id)
                    .environment(\.barInset, 12)
                    .navigationTitle("My Media")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { myMediaFor = nil } } }
            }
        }
        .accessibilityAction(.escape) { close() }
    }

    /// A grab bar and the title. Dragging it in any direction (down or right) moves the card and, far enough, closes it.
    private var header: some View {
        VStack(spacing: 6) {
            Capsule().fill(.secondary.opacity(0.5)).frame(width: 40, height: 5).padding(.top, 8)
            HStack {
                Text("Accounts").font(.headline)
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary) }
                    .accessibilityLabel("Close")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { drag = CGSize(width: $0.translation.width, height: $0.translation.height) }
                .onEnded { finish($0, horizontalOnly: false) }
        )
    }

    private func finish(_ value: DragGesture.Value, horizontalOnly: Bool) {
        let far = value.translation.width > Self.dismissDistance || (!horizontalOnly && value.translation.height > Self.dismissDistance)
        // A quick flick counts too.
        let flick = value.predictedEndTranslation.width > 220 || (!horizontalOnly && value.predictedEndTranslation.height > 260)
        if far || flick {
            close()
            drag = .zero
        } else {
            withAnimation(.smooth) { drag = .zero }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var rellmSection: some View {
        let book = session.book
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Rellm")
            ForEach(session.rellmServers, id: \.self) { host in
                VStack(alignment: .leading, spacing: 8) {
                    let accounts = book.rellmAccounts(on: host)
                    if accounts.isEmpty {
                        HStack {
                            Text(host).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("Not signed in").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(accounts) { account in
                        RellmAccountCard(
                            account: account, details: details, model: model,
                            openMyMedia: session.mediaAccounts.contains(where: { $0.id == account.id }) ? { myMediaFor = account } : nil,
                            openMarket: navigator.canOpen(.market) ? { close(); navigator.open(.market) } : nil)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var mastodonSection: some View {
        let accounts = session.book.mastodon
        if !accounts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Mastodon")
                ForEach(accounts) { account in
                    AccountRow(
                        title: account.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? account.username, subtitle: account.handle,
                        avatar: account.avatarURL.flatMap { URL(string: $0) },
                        problem: account.needsReauth ? "Connect again from Add an account." : nil,
                        isEnabled: account.enabled,
                        setEnabled: { value in Task { await model.setEnabled(value, id: account.id) } },
                        removeTitle: "Disconnect", remove: { Task { await model.disconnect(account) } })
                }
            }
        }
    }

    @ViewBuilder
    private var blueskySection: some View {
        let accounts = session.book.bluesky
        if !accounts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Bluesky")
                ForEach(accounts) { account in
                    AccountRow(
                        title: account.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? account.handle, subtitle: "@\(account.handle)",
                        avatar: account.avatarURL.flatMap { URL(string: $0) },
                        problem: account.needsReauth ? "Connect again from Add an account." : nil,
                        isEnabled: account.enabled,
                        setEnabled: { value in Task { await model.setEnabled(value, id: account.id) } },
                        removeTitle: "Disconnect", remove: { Task { await model.removeLocal(id: account.id) } })
                }
            }
        }
    }

    /// The servers whose public content the app reads: other Rellm servers, Mastodon instances and the Bluesky feed --
    /// the ones the server recommends and the ones the reader added -- each switched on or off here.
    @ViewBuilder
    private var serversSection: some View {
        let book = session.book
        let others = session.rellmServers.filter { $0 != session.mainHost }
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Servers")
            ForEach(others, id: \.self) { host in
                serverRow(
                    title: host, subtitle: "Rellm", source: FeedSource(kind: .rellm, host: host),
                    remove: book.rellmAccounts(on: host).isEmpty ? { Task { await model.remove(server: host) } } : nil)
            }
            ForEach(book.browsedMastodon, id: \.self) { host in
                serverRow(
                    title: host, subtitle: "Mastodon", source: FeedSource(kind: .mastodon, host: host),
                    remove: { Task { await model.stopBrowsingMastodon(host) } })
            }
            if let appView = book.browsedBluesky {
                serverRow(
                    title: appView == BlueskyAPI.publicHost ? "bsky.app" : appView, subtitle: "Bluesky", source: .bluesky,
                    remove: { Task { await model.stopBrowsingBluesky() } })
            }
            if others.isEmpty && book.browsedMastodon.isEmpty && book.browsedBluesky == nil {
                Text("Add a server below to read its posts without an account.").font(.footnote).foregroundStyle(.secondary)
            }
            AddServerRow(model: model)
        }
    }

    private func serverRow(title: String, subtitle: String, source: FeedSource, remove: (() -> Void)?) -> some View {
        let paused = session.book.isPaused(source)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Toggle("Show", isOn: Binding(get: { !paused }, set: { on in Task { await model.setPaused(!on, source) } })).labelsHidden()
            if let remove {
                Menu {
                    Button("Remove", role: .destructive, action: remove)
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .accessibilityLabel("More")
            }
        }
    }
}

/// One Rellm account, with its storage, subscriptions and AI models under it.
private struct RellmAccountCard: View {
    let account: RellmAccount
    @ObservedObject var details: AccountDetailsModel
    @ObservedObject var model: AccountsModel
    let openMyMedia: (() -> Void)?
    let openMarket: (() -> Void)?
    @State private var expanded = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                AccountRow(
                    title: account.shownName, subtitle: "@\(account.username) · \(account.host)",
                    avatar: account.avatarMediaId.flatMap { ServerEndpoint(account.host)?.mediaURL(id: $0, size: "small") },
                    problem: account.needsPassword ? "Signed out. Sign in again from Add an account." : nil,
                    isEnabled: account.enabled,
                    setEnabled: { value in Task { await model.setEnabled(value, id: account.id) } },
                    removeTitle: "Sign out", remove: { Task { await model.signOut(account) } })
            }
            if account.enabled && !account.needsPassword {
                Button {
                    withAnimation(.smooth) { expanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).rotationEffect(.degrees(expanded ? 90 : 0))
                        Text(expanded ? "Hide details" : "Storage, subscriptions & AI").font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(theme.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if expanded { detailsView }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground).opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        .task(id: expanded) { if expanded { await details.load(account) } }
    }

    @ViewBuilder
    private var detailsView: some View {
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
        .transition(.opacity)
    }
}

/// "Add a server": a Rellm server or a Mastodon instance to read without an account.
private struct AddServerRow: View {
    @ObservedObject var model: AccountsModel
    @State private var text = ""
    @State private var kind: Kind = .rellm

    enum Kind: String, CaseIterable, Identifiable {
        case rellm = "Rellm", mastodon = "Mastodon"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Add a server (e.g. rellm.org)", text: $text)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .onSubmit(add)
                Picker("Network", selection: $kind) { ForEach(Kind.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.menu)
                Button("Add", action: add).buttonStyle(.bordered).disabled(text.isEmpty || model.isBusy)
            }
        }
    }

    private func add() {
        let value = text
        guard !value.isEmpty else { return }
        Task {
            let ok = kind == .rellm ? await model.addServer(value) : await model.browseMastodon(value)
            if ok { text = "" }
        }
    }
}

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text.uppercased()).font(.caption.weight(.bold)).foregroundStyle(.secondary) }
}

private struct AccountRow: View {
    let title: String
    let subtitle: String
    let avatar: URL?
    let problem: String?
    let isEnabled: Bool
    let setEnabled: (Bool) -> Void
    let removeTitle: String
    let remove: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            AvatarView(url: avatar, name: title, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(problem ?? subtitle).font(.caption).foregroundStyle(problem == nil ? Color.secondary : Color.orange).lineLimit(2)
            }
            Spacer(minLength: 0)
            Toggle("Use", isOn: Binding(get: { isEnabled }, set: setEnabled)).labelsHidden()
            Menu {
                Button(removeTitle, role: .destructive, action: remove)
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3)
            }
            .accessibilityLabel("More")
        }
        .accessibilityElement(children: .contain)
    }
}

/// The three ways to add an account.
private struct AddAccountForm: View {
    @ObservedObject var model: AccountsModel
    let servers: [String]
    let onDone: () -> Void

    enum Network: String, CaseIterable, Identifiable {
        case rellm = "Rellm", mastodon = "Mastodon", bluesky = "Bluesky"
        var id: String { rawValue }
    }

    @State private var network: Network = .rellm
    @State private var host = ""
    @State private var username = ""
    @State private var password = ""
    @State private var instance = ""
    @State private var handle = ""
    @State private var appPassword = ""
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Network", selection: $network) { ForEach(Network.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
            switch network {
            case .rellm: rellm
            case .mastodon: mastodon
            case .bluesky: bluesky
            }
        }
        .onAppear { if host.isEmpty { host = servers.first ?? "" } }
    }

    private var rellm: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Server (e.g. rellm.org)", text: $host)
                .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            if servers.count > 1 {
                Menu("Choose a server") { ForEach(servers, id: \.self) { server in Button(server) { host = server } } }.font(.footnote)
            }
            TextField("Username", text: $username)
                .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            SecureField("Password", text: $password).textContentType(.password).textFieldStyle(.roundedBorder)
            HStack {
                Button("Sign In") {
                    Task { if await model.signIn(host: host, username: username, password: password) { password = ""; onDone() } }
                }
                .buttonStyle(.borderedProminent)
                Button("Create Account") {
                    Task { if await model.createAccount(host: host, username: username, password: password) { password = ""; onDone() } }
                }
                .buttonStyle(.bordered)
            }
            .disabled(host.isEmpty || username.isEmpty || password.isEmpty || model.isBusy)
        }
    }

    private var mastodon: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Server (e.g. mastodon.social)", text: $instance)
                .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            Text("You'll approve the app on your server's own page; the app never sees your password.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Connect") {
                Task { if await model.connectMastodon(instance: instance) { instance = ""; onDone() } }
            }
            .buttonStyle(.borderedProminent)
            .disabled(instance.isEmpty || model.isBusy)
        }
    }

    private var bluesky: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Handle (e.g. you.bsky.social)", text: $handle)
                .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            SecureField("App Password", text: $appPassword).textFieldStyle(.roundedBorder)
            Text("Use an App Password, not your account password.").font(.footnote).foregroundStyle(.secondary)
            if let url = URL(string: "https://bsky.app/settings/app-passwords") {
                Link("Create an App Password", destination: url).font(.footnote)
            }
            Button("Connect") {
                Task { if await model.connectBluesky(handle: handle, appPassword: appPassword) { handle = ""; appPassword = ""; onDone() } }
            }
            .buttonStyle(.borderedProminent)
            .disabled(handle.isEmpty || appPassword.isEmpty || model.isBusy)
        }
    }
}
