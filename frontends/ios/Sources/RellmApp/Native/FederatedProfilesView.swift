import Combine
import SwiftUI

// A Rellm person's linked ("federated") profiles on their profile page: the web app's UserProfilePage section. The links are
// listed (each profile read from its own server, cross-checked: ✅ when it links back, ⚠️ when it doesn't), the person's own posts
// and events can include the linked profiles' (a switch, on by itself once every link checks out), and the owner links and
// unlinks their other signed-in accounts. The rules (reciprocity, when the switch is on) are `RellmCore`'s `FederatedProfiles`.

@MainActor
final class FederatedProfilesModel: ObservableObject {
    @Published private(set) var profiles: FederatedProfiles
    @Published var editing = false
    @Published private(set) var busy = false
    @Published var error: String?
    let host: String
    let userId: String
    private let session: NativeSession
    private var started = false
    private var generation = 0

    init(session: NativeSession, host: String, userId: String) {
        self.session = session
        self.host = host
        self.userId = userId
        self.profiles = FederatedProfiles(ownHost: host, ownUserId: userId)
    }

    /// The linked profiles the feeds should read along with the person's (nothing until they are loaded and the switch is on).
    var authors: [FederatedRellmAuthor] { profiles.authors }

    /// The signed-in account that *is* this person, if any: the one that may edit the links.
    var ownAccount: RellmAccount? {
        session.book.rellm.first { FederatedProfiles.sameHost($0.host, host) && $0.userId == userId && $0.enabled && !$0.needsPassword }
    }

    /// The reader's other signed-in accounts that could still be linked: not this person's own, not already listed. Switched-off
    /// ones too (as on the web): another account on the same server is always off while this one is on.
    var linkableAccounts: [RellmAccount] {
        session.book.rellm.filter { account in
            !account.needsPassword
                && !(FederatedProfiles.sameHost(account.host, host) && account.userId == userId)
                && !profiles.accounts.contains { FederatedProfiles.sameHost($0.host, account.host) && $0.userId == account.userId }
        }
    }

    func setIncluded(_ included: Bool) { profiles.choice = included }

    /// Reads the person's links, then each linked profile from its own server (all at once, each landing as it arrives).
    func load(force: Bool = false) async {
        if started && !force { return }
        started = true
        generation += 1
        let gen = generation
        guard let own = session.dataSource(host: host) else { return }
        guard let accounts = try? await own.federatedAccounts(userId: userId), gen == generation else { return }
        var next = profiles
        next.accounts = accounts
        // What is already known about a still-listed profile stays on screen while it is read again (a refresh doesn't blank it,
        // but a link that has since been added or removed on the other side must show); a failed one starts over.
        next.statuses = next.statuses.filter { key, status in accounts.contains { $0.key == key } && status != .failed }
        for account in accounts where next.statuses[account.key] == nil { next.statuses[account.key] = .loading }
        profiles = next
        // Every link is read again -- a host that isn't a server address is never asked (and never answered by the main server,
        // which `dataSource(host:)` falls back to).
        let sources = accounts.map { ($0, session.strictDataSource(host: $0.host)) }
        await withTaskGroup(of: (String, FederatedProfileStatus).self) { group in
            for (account, source) in sources {
                group.addTask {
                    guard let source, let info = try? await source.federatedProfileInfo(userId: account.userId) else { return (account.key, .failed) }
                    return (account.key, .loaded(info))
                }
            }
            for await (key, status) in group { await self.settle(key, status, generation: gen) }
        }
    }

    /// One linked profile's answer, unless the list was read again meanwhile.
    private func settle(_ key: String, _ status: FederatedProfileStatus, generation gen: Int) {
        guard gen == generation else { return }
        profiles.statuses[key] = status
    }

    func link(_ account: RellmAccount) async {
        await change { data in try await data.federate(with: FederatedAccountRef(host: account.host, userId: account.userId)) }
    }

    func unlink(_ account: FederatedAccountRef) async {
        await change { data in try await data.defederate(from: account) }
    }

    /// `FederateProfile`/`DefederateProfile` always act on the *caller's* own profile, so they are sent as this person's account.
    private func change(_ work: (RellmDataSource) async throws -> Void) async {
        guard let account = ownAccount, let data = session.dataSource(host: host, account: account.id) else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await work(data)
            await load(force: true)
        } catch {
            self.error = WriteFailure.message(for: error)
        }
    }
}

struct FederatedProfilesSection: View {
    @ObservedObject var model: FederatedProfilesModel
    @EnvironmentObject private var session: NativeSession
    @Environment(\.openRoute) private var openRoute
    @Environment(\.appTheme) private var theme
    @State private var selection: String?

    private var canEdit: Bool { model.ownAccount != nil }

    var body: some View {
        if !model.profiles.accounts.isEmpty || canEdit {
            VStack(alignment: .leading, spacing: 8) {
                Text("Federated Profiles").font(.headline)
                ForEach(model.profiles.accounts, id: \.key) { account in
                    HStack(spacing: 8) {
                        entry(account)
                        if model.editing {
                            Button { Task { await model.unlink(account) } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .disabled(model.busy)
                                .accessibilityLabel("Unlink \(account.userId)@\(account.host)")
                        }
                    }
                }
                if canEdit { editControls }
                if let error = model.error { ErrorLine(message: error) }
                if !model.profiles.accounts.isEmpty {
                    Toggle(isOn: Binding(get: { model.profiles.isEnabled }, set: { model.setIncluded($0) })) {
                        Text("Include events and posts from federated profiles").font(.subheadline)
                    }
                    .tint(theme.anchor)
                    if model.profiles.isEnabled && model.profiles.hasUnverified {
                        Label("Profiles that don't link back are marked with a warning on their posts and events.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12)
            .animation(Motion.smooth(duration: 0.25), value: model.profiles)
        }
    }

    /// One linked profile: a button to it, in its own server's colors, with its avatar, `username@host`, real name and the
    /// cross-check once read -- else just `userId@host`.
    @ViewBuilder
    private func entry(_ account: FederatedAccountRef) -> some View {
        SourceStyled(source: FeedSource(kind: .rellm, host: account.host)) { style in
            if case .loaded(let info)? = model.profiles.status(of: account) {
                Button {
                    openRoute(.profile(.rellm(username: info.username, host: account.host)))
                } label: {
                    HStack(spacing: 10) {
                        AvatarView(url: info.author.avatarURL, name: info.username, size: 34)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(info.username)@\(account.host)").font(.subheadline.weight(.semibold)).lineLimit(1)
                            if !info.realName.trimmingCharacters(in: .whitespaces).isEmpty {
                                Text(info.realName).font(.caption).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        badge(model.profiles.reciprocated(info))
                    }
                    .foregroundStyle(style.onPrimary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(style.primary, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(info.username) on \(account.host)")
                .accessibilityValue(model.profiles.reciprocated(info) ? "Both profiles link to each other" : "This profile doesn't link back")
            } else {
                HStack(spacing: 8) {
                    if model.profiles.status(of: account) == .loading { ProgressView().controlSize(.small) }
                    Text("\(account.userId)@\(account.host)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// ✅ when the linked profile links back, ⚠️ when it doesn't (as the web app's `crossCheckBadge`).
    private func badge(_ linksBack: Bool) -> some View {
        Image(systemName: linksBack ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(linksBack ? Color.green : Color.orange)
            .padding(3)
            .background(Circle().fill(Color.white.opacity(0.85)))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var editControls: some View {
        if model.editing {
            let available = model.linkableAccounts
            if available.isEmpty {
                Text("No other linkable accounts available.").font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    Picker("Account", selection: Binding(get: { selection ?? available.first?.id ?? "" }, set: { selection = $0 })) {
                        ForEach(available) { account in Text("\(account.username)@\(account.host)").tag(account.id) }
                    }
                    .labelsHidden()
                    Button("Link Account") {
                        let chosen = selection ?? available.first?.id
                        if let account = available.first(where: { $0.id == chosen }) {
                            selection = nil
                            Task { await model.link(account) }
                        }
                    }
                    .brandProminent()
                    .disabled(model.busy)
                }
            }
            Button("Done") { withAnimation(Motion.smooth) { model.editing = false; model.error = nil } }
                .buttonStyle(.bordered)
        } else {
            Button("Edit Federated Profiles") { withAnimation(Motion.smooth) { model.editing = true } }
                .buttonStyle(.bordered)
        }
    }
}

// MARK: - Unverified profiles on cards

private struct UnverifiedAuthorsKey: EnvironmentKey { static let defaultValue: Set<String> = [] }

extension EnvironmentValues {
    /// The linked Rellm profiles (`host/userId`, host lower-cased) whose posts and events are shown on a profile page although they
    /// don't link back: their cards carry a warning.
    var unverifiedAuthors: Set<String> {
        get { self[UnverifiedAuthorsKey.self] }
        set { self[UnverifiedAuthorsKey.self] = newValue }
    }
}

extension FeedAuthorFilter {
    /// What a profile page puts in `\.unverifiedAuthors`.
    var unverifiedKeys: Set<String> {
        Set(federated.filter { !$0.verified }.map { "\($0.host.lowercased())/\($0.userId)" })
    }
}

/// The ⚠️ on a card by a linked profile that doesn't link back (`Components.FederatedAuthors.withWarningOverlay`).
private struct UnverifiedWarning: ViewModifier {
    let author: FeedAuthor
    @Environment(\.unverifiedAuthors) private var unverified

    static let text = "Unverified federated profile: this account is linked from this user's profile, but doesn't link back to it, so it may not actually be the same person."

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            if author.source.kind == .rellm && unverified.contains("\(author.source.host.lowercased())/\(author.id)") {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.orange)
                    .padding(6)
                    .accessibilityLabel(Self.text)
            }
        }
    }
}

extension View {
    /// Flags this card when its author is a linked profile that doesn't link back.
    func unverifiedWarning(for author: FeedAuthor) -> some View { modifier(UnverifiedWarning(author: author)) }
}
