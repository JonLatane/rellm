import SwiftUI

/// The Accounts panel: every account the app uses (Rellm servers, Mastodon, Bluesky), with what each needs, and a form
/// to add another. A card that floats above the bottom bar, like the web app's.
struct AccountsPanel: View {
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @StateObject private var holder = Holder()
    @Environment(\.appTheme) private var theme
    let close: () -> Void

    var body: some View {
        let model = holder.model(session: session, name: app.displayName)
        AccountsPanelContent(model: model, close: close)
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: AccountsModel?
        func model(session: NativeSession, name: String) -> AccountsModel {
            if let created { return created }
            let model = AccountsModel(session: session, clientName: name)
            created = model
            return model
        }
    }
}

private struct AccountsPanelContent: View {
    @ObservedObject var model: AccountsModel
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme
    let close: () -> Void
    @State private var adding = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Accounts").font(.headline)
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary) }
                    .accessibilityLabel("Close")
            }
            .padding([.horizontal, .top], 16)
            .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if session.storageProblem {
                        Label("This device's secure storage isn't working, so accounts may be signed out when the app closes.", systemImage: "lock.trianglebadge.exclamationmark")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    rellmSection
                    mastodonSection
                    blueskySection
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
                .padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: 520)
        .glassCard(cornerRadius: 24)
        .overlay { if model.isBusy { ProgressView().padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
        .onAppear { if session.book.isEmpty { adding = true } }
    }

    // MARK: Sections

    @ViewBuilder
    private var rellmSection: some View {
        let book = session.book
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Rellm")
            ForEach(session.rellmServers, id: \.self) { host in
                VStack(alignment: .leading, spacing: 6) {
                    Text(host).font(.subheadline.weight(.semibold))
                    let accounts = book.rellmAccounts(on: host)
                    if accounts.isEmpty {
                        Text("Not signed in").font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(accounts) { account in
                        AccountRow(
                            title: account.shownName, subtitle: "@\(account.username)",
                            avatar: account.avatarMediaId.flatMap { ServerEndpoint(account.host)?.mediaURL(id: $0, size: "small") },
                            problem: account.needsPassword ? "Signed out. Sign in again from Add an account." : nil,
                            isEnabled: account.enabled,
                            setEnabled: { value in Task { await model.setEnabled(value, id: account.id) } },
                            removeTitle: "Sign out", remove: { Task { await model.signOut(account) } })
                    }
                    if host != session.mainHost, accounts.isEmpty {
                        Button("Remove server", role: .destructive) { Task { await model.remove(server: host) } }.font(.footnote)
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
