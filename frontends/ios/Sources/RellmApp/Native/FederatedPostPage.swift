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
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(thread.ancestors) { PostCard(post: $0) }
                    PostCard(post: thread.post, opens: false)
                    if let link = thread.post.permalink {
                        HStack(spacing: 16) {
                            ShareLink(item: link) { Label("Share", systemImage: "square.and.arrow.up") }
                            Link(destination: link) { Label("Open in browser", systemImage: "safari") }
                            Spacer()
                        }
                        .font(.subheadline)
                    }
                    Text(thread.replyTotal == 1 ? "1 reply" : "\(thread.replyTotal) replies").font(.headline)
                    ForEach(thread.replies) { ReplyBranch(reply: $0, depth: 1) }
                }
                .padding(12)
            }
            .refreshable { await model.load(force: true) }
        }
    }
}

/// A reply and, indented under it, its own replies.
private struct ReplyBranch: View {
    let reply: FeedReply
    let depth: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PostCard(post: reply.post)
            ForEach(reply.replies) { ReplyBranch(reply: $0, depth: depth + 1) }
                .padding(.leading, depth < 5 ? 14 : 0)
        }
    }
}
