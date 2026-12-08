import SwiftUI

/// The Home tab: the server's name and description over its posts and events -- the same views as the Posts and Events
/// tabs, embedded under a header.
struct HomePage: View {
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @StateObject private var holder = Holder()
    @State private var section: FeedSection = .posts
    @Environment(\.barInset) private var barInset
    @Environment(\.appTheme) private var theme

    var body: some View {
        let models = holder.models(session: session)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                Picker("Show", selection: $section) { ForEach(FeedSection.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 12)
                switch section {
                case .posts: PostsFeedContent(model: models.posts)
                case .events: EventsContent(model: models.events)
                }
            }
            .padding(.top, 8)
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable {
            if section == .posts { await models.posts.refresh() } else { await models.events.reload() }
        }
        .onChange(of: session.book.feedContext) { _, _ in
            models.posts.reload()
            Task { await models.events.reload() }
        }
    }

    @ViewBuilder
    private var header: some View {
        let blocks = MarkdownParser(base: session.endpoint.url(path: "/")).parse(app.branding.description ?? "")
        if !blocks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(app.displayName).font(.title2.weight(.bold))
                RichBlocksView(blocks: blocks)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12)
        }
    }

    @MainActor
    final class Holder: ObservableObject {
        struct Models { let posts: PostsModel; let events: EventsModel }
        private var created: Models?
        func models(session: NativeSession) -> Models {
            if let created { return created }
            let made = Models(posts: PostsModel(session: session), events: EventsModel(session: session))
            created = made
            return made
        }
    }
}

/// The About tab: the server's description, in full.
struct AboutPage: View {
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @Environment(\.barInset) private var barInset
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    if let logo = app.logo(dark: scheme == .dark) {
                        Image(uiImage: logo).resizable().scaledToFit().frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    Text(app.displayName).font(.title.weight(.bold))
                }
                let blocks = MarkdownParser(base: session.endpoint.url(path: "/")).parse(app.branding.description ?? "")
                if blocks.isEmpty {
                    Text("This server hasn't written a description yet.").foregroundStyle(.secondary)
                } else {
                    RichBlocksView(blocks: blocks)
                }
                if let url = session.endpoint.url(path: "/") {
                    Link(destination: url) { Label("Open \(session.mainHost) in browser", systemImage: "safari") }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
    }
}

/// One post a server pinned as a tab.
struct PostTabPage: View {
    let postId: String
    @EnvironmentObject private var session: NativeSession
    @State private var state: Load = .loading
    @Environment(\.barInset) private var barInset

    enum Load { case loading, loaded(FeedPost), failed }

    var body: some View {
        ScrollView {
            switch state {
            case .loading: ProgressView().padding(40)
            case .failed:
                ContentUnavailableView {
                    Label("Couldn't load this page", systemImage: "doc.text")
                } actions: {
                    Button("Try Again") { Task { await load() } }
                }
            case .loaded(let post): PostCard(post: post).padding(12)
            }
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .task { await load() }
    }

    private func load() async {
        state = .loading
        do {
            if let post = try await session.dataSource(host: nil)?.post(id: postId) { state = .loaded(post) } else { state = .failed }
        } catch { state = .failed }
        await session.reload()
    }
}

/// A page the web app has but the app doesn't (yet): says so, and offers the website.
struct UnavailablePage: View {
    let title: String
    let path: String
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "safari")
        } description: {
            Text("This page isn't in the app yet. You can open it on the web.")
        } actions: {
            if let url = session.endpoint.url(path: path) { Link("Open in browser", destination: url) }
        }
    }
}
