import SwiftUI

/// What loads a Mastodon or Bluesky post's page: the post, what it replies to, and the replies under it.
@MainActor
final class FederatedPostModel: ObservableObject {
    enum State { case loading, loaded(FeedThread), failed(String), gone }

    @Published private(set) var state: State = .loading
    let source: FeedSource
    let postId: String
    private let session: NativeSession
    private var started = false

    init(session: NativeSession, source: FeedSource, postId: String) {
        self.session = session
        self.source = source
        self.postId = postId
    }

    func load(force: Bool = false) async {
        if started && !force { return }
        started = true
        if case .loaded = state {} else { state = .loading }
        do {
            if let thread = try await FederatedPostLoader(accounts: session.accounts).load(source: source, id: postId) {
                state = .loaded(thread)
            } else {
                state = .gone
            }
        } catch {
            // A refresh that fails keeps the page that is already showing.
            if case .loaded = state { return }
            state = .failed(FeedFailure.message(for: error))
        }
    }
}

/// A Mastodon or Bluesky post's own page. Each network is loaded its own way (`FederatedPostLoader`), as in the web app; the
/// page reads the same for both: what the post replies to above it, the post, then the replies under it.
struct FederatedPostPage: View {
    let source: FeedSource
    let postId: String
    @EnvironmentObject private var session: NativeSession
    @Environment(\.barInset) private var barInset
    @StateObject private var holder = Holder()

    var body: some View {
        let model = holder.model(session: session, source: source, postId: postId)
        Content(model: model)
            .sourceThemed(source)
            .contentMargins(.bottom, barInset, for: .scrollContent)
            .contentMargins(.bottom, barInset, for: .scrollIndicators)
            .barTitle(source.kind == .bluesky ? "Bluesky Post" : "Mastodon Post")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: "\(source.id)/\(postId)") { await model.load() }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: FederatedPostModel?
        func model(session: NativeSession, source: FeedSource, postId: String) -> FederatedPostModel {
            if let created, created.source == source, created.postId == postId { return created }
            let model = FederatedPostModel(session: session, source: source, postId: postId)
            created = model
            return model
        }
    }

    private struct Content: View {
        @ObservedObject var model: FederatedPostModel
        @EnvironmentObject private var session: NativeSession

        var body: some View {
            switch model.state {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView {
                    Label("Can't open post", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { Task { await model.load(force: true) } }
                }
            case .gone:
                ContentUnavailableView("This post isn't available", systemImage: "questionmark.folder", description: Text("It may have been deleted, or it may not be public."))
            case .loaded(let thread):
                loaded(thread)
            }
        }

        private func loaded(_ thread: FeedThread) -> some View {
            ScrollView {
                // Lazy, with the reply tree flattened into indented rows: a long conversation builds only the cards on screen.
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(thread.ancestors) { PostCard(post: $0) }
                    PostCard(post: thread.post, opens: false)
                    if let link = session.webLink(for: thread.post) {
                        HStack(spacing: 16) {
                            ShareLink(item: link) { Label("Share", systemImage: "square.and.arrow.up") }
                            Link(destination: link) { Label("Open in browser", systemImage: "safari") }
                            Spacer()
                        }
                        .font(.subheadline)
                    }
                    Text(thread.replyTotal == 1 ? "1 reply" : "\(thread.replyTotal) replies").font(.headline)
                    if thread.repliesTruncated {
                        Text("This conversation is long: only its first replies are shown here.").font(.footnote).foregroundStyle(.secondary)
                        if let link = session.webLink(for: thread.post) { Link("See the rest in the browser", destination: link).font(.footnote) }
                    }
                    ForEach(ReplyRow.flatten(thread.replies)) { row in
                        PostCard(post: row.post).padding(.leading, CGFloat(min(row.depth - 1, 4)) * 14)
                    }
                }
                .padding(12)
            }
            .reportsScroll()
            .refreshable { await model.load(force: true) }
        }
    }
}

/// One reply of the tree in reading order (each reply, then its own replies), with how deep it is.
private struct ReplyRow: Identifiable {
    let post: FeedPost
    let depth: Int
    var id: String { post.id }

    static func flatten(_ replies: [FeedReply], depth: Int = 1) -> [ReplyRow] {
        replies.flatMap { [ReplyRow(post: $0.post, depth: depth)] + flatten($0.replies, depth: depth + 1) }
    }
}
