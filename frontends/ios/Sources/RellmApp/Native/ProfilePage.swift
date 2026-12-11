import Combine
import SwiftUI

/// Loads a `ProfileRef` and keeps its result for the page.
@MainActor
final class ProfileModel: ObservableObject {
    enum State { case loading, loaded(ProfileSummary), failed(String) }
    @Published private(set) var state: State = .loading
    let ref: ProfileRef
    private let session: NativeSession
    private var started = false

    init(session: NativeSession, ref: ProfileRef) {
        self.session = session
        self.ref = ref
    }

    func load(force: Bool = false) async {
        if started && !force { return }
        started = true
        state = .loading
        let loader = ProfileLoader(accounts: session.accounts, rpc: session.rpc, mainHost: session.mainHost)
        do {
            state = .loaded(try await loader.load(ref))
        } catch let error as ProfileError {
            state = .failed(error == .notFound ? "We couldn't find that person." : "That kind of profile isn't supported.")
        } catch {
            state = .failed(FeedFailure.message(for: error))
        }
        await session.reload()
    }
}

/// A person: their header, with their posts and (on Rellm) their events beneath it -- the same feed and calendar views
/// the tabs use, narrowed to them.
struct ProfilePage: View {
    let ref: ProfileRef
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @Environment(\.barInset) private var barInset

    var body: some View {
        let model = holder.model(session: session, ref: ref)
        ProfileBody(model: model)
            .sourceThemed(ref.source(mainHost: session.mainHost))
            .contentMargins(.bottom, barInset, for: .scrollContent)
            .contentMargins(.bottom, barInset, for: .scrollIndicators)
            .barTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .task { await model.load() }
    }

    private var title: String {
        switch ref {
        case .rellm(let username, _), .mastodon(let username, _): return "@" + username
        case .rellmUser: return "Profile"
        case .bluesky(let handle): return handle.hasPrefix("did:") ? "Profile" : "@" + handle
        }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: ProfileModel?
        func model(session: NativeSession, ref: ProfileRef) -> ProfileModel {
            if let created, created.ref == ref { return created }
            let model = ProfileModel(session: session, ref: ref)
            created = model
            return model
        }
    }
}

private struct ProfileBody: View {
    @ObservedObject var model: ProfileModel

    var body: some View {
        switch model.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Can't open profile", systemImage: "person.crop.circle.badge.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await model.load(force: true) } }
            }
        case .loaded(let summary):
            ProfileLoaded(summary: summary)
        }
    }
}

/// What a page that embeds both feeds shows under its header.
enum FeedSection: String, CaseIterable, Identifiable {
    case posts = "Posts", events = "Events"
    var id: String { rawValue }
}

/// What a loaded profile shows. Also the Home tab's body when the tab is a person (a server's custom "profile" tab).
struct ProfileLoaded: View {
    let summary: ProfileSummary
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @StateObject private var holder = Holder()
    @State private var section: FeedSection = .posts
    @Environment(\.appTheme) private var theme

    var body: some View {
        let models = holder.models(session: session, summary: summary, hidesStarted: app.branding.hidesStartedOrLongEventsByDefault)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if summary.isRellm { RellmProfileSection(summary: summary) }
                if let federated = models.federated { FederatedProfilesSection(model: federated) }
                if summary.isRellm {
                    HStack(spacing: 10) {
                        Picker("Show", selection: $section) { ForEach(FeedSection.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented)
                            .blocksTabSwipe()
                        // The person's own feeds, as the web profile's export buttons.
                        if section == .posts, let target = models.posts.exportTarget { PostsExportButton(target: target) }
                    }
                    .padding(.horizontal, 12)
                }
                switch section {
                case .posts: PostsFeedContent(model: models.posts, showControls: false)
                case .events:
                    HStack(spacing: 10) {
                        EventFilterToolbarButton(model: models.events)
                        EventLayoutPicker(model: models.events)
                        EventToolbarButtons(model: models.events)
                    }
                    .padding(.horizontal, 12)
                    EventsContent(model: models.events, showControls: false, strip: true).padding(.horizontal, 12)
                }
            }
            .padding(.top, 8)
        }
        .reportsScroll()
        // Cards by a linked profile that doesn't link back carry a warning.
        .environment(\.unverifiedAuthors, models.posts.filter?.unverifiedKeys ?? [])
        .refreshable {
            await models.federated?.load(force: true)
            if section == .posts { await models.posts.refresh() } else { await models.events.reload() }
        }
        .task { await models.federated?.load() }
        .onChange(of: app.branding.hidesStartedOrLongEventsByDefault) { _, hides in models.events.applyFilterDefault(hides) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                AvatarView(url: summary.author.avatarURL, name: summary.author.name, size: 72)
                VStack(alignment: .leading, spacing: 2) {
                    RichInlineText(Linkifier.apply(to: summary.author.name, style: [.bold], emoji: summary.author.emoji, detectMentions: false))
                        .font(.title2)
                    Text(summary.author.handle).foregroundStyle(.secondary)
                }
            }
            if !summary.bio.isEmpty { RichBlocksView(blocks: summary.bio) }
            if let url = session.webLink(forProfile: summary.author.profile, fallback: summary.webURL) {
                HStack(spacing: 16) {
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    BrowserLink("Open in Browser", url: url)
                }
                .font(.subheadline)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 12)
    }

    @MainActor
    final class Holder: ObservableObject {
        struct Models {
            let posts: PostsModel
            let events: EventsModel
            /// A Rellm person's linked profiles (nil for a Mastodon or Bluesky profile).
            let federated: FederatedProfilesModel?
        }
        private var created: Models?
        private var wiring: AnyCancellable?
        func models(session: NativeSession, summary: ProfileSummary, hidesStarted: Bool) -> Models {
            if let created { return created }
            let posts = PostsModel(session: session, filter: summary.filter)
            let events = EventsModel(session: session, filter: summary.filter, embedded: true, hidesStartedOrLong: hidesStarted)
            var federated: FederatedProfilesModel?
            if summary.isRellm, let host = summary.filter.rellmHost, let userId = summary.filter.rellmUserId {
                let model = FederatedProfilesModel(session: session, host: host, userId: userId)
                federated = model
                // The feeds read the linked profiles along with the person's own, as the profiles load and the switch is flipped.
                wiring = model.$profiles.map(\.authors).removeDuplicates().sink { [weak posts, weak events, weak self] authors in
                    Task { @MainActor [weak posts, weak events, weak self] in
                        posts?.setFederated(authors)
                        await events?.setFederated(authors)
                        // (The cards' unverified warnings read the feeds' filter.)
                        self?.objectWillChange.send()
                    }
                }
            }
            let made = Models(posts: posts, events: events, federated: federated)
            created = made
            return made
        }
    }
}
