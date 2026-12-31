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

    /// Bluesky takes a write a moment before it shows it, so it is read again.
    func reloadAfterWrite() async {
        await load(force: true)
        guard source.kind == .bluesky else { return }
        for wait in [1.5, 4] {
            try? await Task.sleep(for: .seconds(wait))
            await load(force: true)
        }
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
        @State private var writing: NetworkWriteRequest?

        var body: some View {
            content
                .sheet(item: $writing) { request in
                    NetworkWriteSheet(request: request) { Task { await model.reloadAfterWrite() } }
                }
        }

        /// Reply and Edit, as far as the connected accounts and the network allow.
        @ViewBuilder private func writeActions(_ post: FeedPost) -> some View {
            let canReply = session.book.serverStarAccountId(for: post.source) != nil
            let editor = session.book.networkEditAccountId(for: post)
            if canReply || editor != nil {
                HStack(spacing: 16) {
                    if canReply { Button { writing = NetworkWriteRequest(post: post, editAccountId: nil) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") } }
                    if let editor { Button { writing = NetworkWriteRequest(post: post, editAccountId: editor) } label: { Label("Edit", systemImage: "pencil") } }
                    Spacer()
                }
                .font(.subheadline)
            }
        }

        @ViewBuilder private var content: some View {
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
                    writeActions(thread.post)
                    StarredByList(item: thread.post.markable)
                    if let link = session.webLink(for: thread.post) {
                        HStack(spacing: 16) {
                            ShareLink(item: link) { Label("Share", systemImage: "square.and.arrow.up") }
                            BrowserLink("Open in browser", url: link)
                            Spacer()
                        }
                        .font(.subheadline)
                    }
                    Text(thread.replyTotal == 1 ? "1 reply" : "\(thread.replyTotal) replies").font(.headline)
                    if thread.repliesTruncated {
                        Text("This conversation is long: only its first replies are shown here.").font(.footnote).foregroundStyle(.secondary)
                        if let link = session.webLink(for: thread.post) { BrowserLink(url: link) { Text("See the rest in the browser") }.font(.footnote) }
                    }
                    ForEach(ReplyRow.flatten(thread.replies)) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            PostCard(post: row.post)
                            writeActions(row.post)
                        }
                        .padding(.leading, CGFloat(min(row.depth - 1, 4)) * 14)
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

/// What the reply/edit sheet is open for: a reply to `post`, or (with `editAccountId`) a change to it.
struct NetworkWriteRequest: Identifiable {
    let post: FeedPost
    let editAccountId: String?
    var id: String { "\(editAccountId == nil ? "reply" : "edit")/\(post.id)" }
}

private struct NetworkWriteSheet: View {
    let request: NetworkWriteRequest
    let done: () -> Void
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var accountId = ""
    /// An edit starts from the post's own source, which has to be read first.
    @State private var ready = false
    @State private var busy = false
    @State private var error: String?

    private var editing: Bool { request.editAccountId != nil }

    /// Which accounts can reply: any connected Mastodon one, or the one Bluesky account that is on.
    private var repliers: [NetworkTarget] {
        let prefix = request.post.source.kind == .mastodon ? "mastodon:" : "bluesky:"
        return NetworkTarget.all(session.book).filter { $0.id.hasPrefix(prefix) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !editing, repliers.count > 1 {
                    Section { Picker("Replying as", selection: $accountId) { ForEach(repliers) { Text($0.label).tag($0.id) } } }
                }
                Section {
                    TextField(editing ? "Post" : "Write a reply", text: $text, axis: .vertical).lineLimit(4...14).disabled(!ready)
                } footer: {
                    if request.post.source.kind == .bluesky {
                        Text(editing ? "Bluesky allows one edit, within five minutes of posting. Only the text changes." : "Up to \(BlueskyRules.maxLength) characters.")
                    }
                }
            }
            .errorPopover(error)
            .navigationTitle(editing ? "Edit Post" : "Reply")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing ? "Save" : "Reply") { Task { await submit() } }
                        .disabled(!ready || busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .task { await prepare() }
    }

    private func prepare() async {
        guard !ready else { return }
        if let editor = request.editAccountId {
            accountId = editor
            do {
                text = try await session.accounts.networkEditSource(of: request.post, accountId: editor)
                ready = true
            } catch {
                self.error = WriteFailure.message(for: error)
            }
        } else {
            accountId = session.book.serverStarAccountId(for: request.post.source) ?? ""
            text = session.book.replyPrefill(for: request.post)
            ready = true
        }
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if editing {
                try await session.accounts.editNetworkPost(request.post, text: body, accountId: accountId)
            } else {
                try await session.accounts.reply(to: request.post, text: body, accountId: accountId)
            }
            done()
            dismiss()
        } catch {
            self.error = WriteFailure.message(for: error)
        }
    }
}
