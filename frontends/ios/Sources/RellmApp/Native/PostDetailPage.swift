import SwiftUI

/// One post's page: the post, what the reader can do with it (star, reply, share, and -- for its author or an admin --
/// edit, change who can see it, tag people, delete), and its replies as a thread.
@MainActor
final class PostDetailModel: ObservableObject {
    enum State { case loading, loaded, failed(String), gone }

    @Published private(set) var state: State = .loading
    @Published private(set) var thread: PostThread?
    @Published private(set) var viewer: Viewer?
    /// The post is an event's and its event page can be read: the page shows that instead (the web app's redirect). When the event
    /// can't be read (no visible dates, moderated), the post itself is shown.
    @Published private(set) var opensAsEvent = false
    /// What the event page is opened on once the post resolved to an event: the series' own ID (the page's identity from then on,
    /// so a date deleted from it leaves the series open), the event as read, and the account that read it.
    private(set) var resolvedEvent: (id: String, detail: EventDetail, accountId: String?)?
    @Published private(set) var busy = false
    @Published var actionError: String?
    let host: String
    let postId: String
    private let session: NativeSession
    private var started = false

    init(session: NativeSession, host: String, postId: String) {
        self.session = session
        self.host = host
        self.postId = postId
    }

    var account: RellmAccount? { session.book.activeRellmAccount(on: host) }

    /// `publicOnly`: read as a guest. Only the repeat of a load that found its account's session over asks for it (a post or event
    /// anyone may read mustn't wait on a sign-in that is gone); every later load is the account's again.
    func load(force: Bool = false, publicOnly: Bool = false) async {
        if started && !force { return }
        started = true
        if thread == nil { state = .loading }
        // Every read below is pinned to the account in use now (anonymous when none is): a switch away and back while they run
        // can't leave one answer read as another account, and the check after them sees the switch.
        let loadingFor = account?.id
        // Who the reads are made as (never an account with `anonymous`: a pinned account that can't act is an error, not a guest).
        let pin = publicOnly ? nil : loadingFor
        guard let data = session.dataSource(host: host, account: pin, anonymous: pin == nil) else {
            state = .failed("That server's address isn't valid.")
            return
        }
        async let who = session.viewer(host: host)
        do {
            if let resolved = resolvedEvent {
                // Already the event's page: it stays so while the series can be read, whatever became of the date the link named.
                if let event = try? await data.eventDetail(eventId: resolved.id) {
                    guard loadingFor == account?.id else { await load(force: true); return }
                    resolvedEvent = (resolved.id, event, pin)
                } else {
                    resolvedEvent = nil
                    opensAsEvent = false
                    thread = nil
                    state = .loading
                    await load(force: true)
                    return
                }
            } else if let loaded = try await data.thread(postId: postId) {
                var event: EventDetail?
                if loaded.isEvent {
                    do { event = try await data.eventDetail(eventId: postId) } catch AccountError.sessionEnded { throw AccountError.sessionEnded } catch { event = nil }
                }
                // The reader switched accounts while this was loading: the answer is the old account's (what it could read decides
                // between the post and the event), and one for the account now in use is asked for again.
                guard loadingFor == account?.id else { await load(force: true); return }
                if let event { resolvedEvent = (event.id, event, pin) }
                opensAsEvent = event != nil
                thread = loaded
                state = .loaded
            } else {
                thread = nil
                state = .gone
            }
        } catch AccountError.sessionEnded where pin != nil {
            // The pinned account's session is over (found out by this read): bring the book up to date, and read as whoever is in
            // use now -- or, if the book still names the account, as a guest, this once -- rather than failing on something anyone
            // may read.
            await session.reload()
            await load(force: true, publicOnly: account?.id == loadingFor)
            return
        } catch {
            // (An account that went away mid-read fails its pinned reads: ask again as whoever is in use now.)
            guard loadingFor == account?.id else { await load(force: true); return }
            if thread == nil { state = .failed(FeedFailure.message(for: error)) }
        }
        viewer = await who
        await session.reload()
    }

    func canEdit(_ editable: EditablePost) -> Bool { viewer?.canEdit(authorId: editable.authorId) ?? false }

    private func run(_ work: (RellmDataSource) async throws -> Void) async -> Bool {
        guard let account, let data = session.dataSource(host: host, account: account.id) else {
            actionError = "Sign in to do that."
            return false
        }
        busy = true
        actionError = nil
        defer { busy = false }
        do {
            try await work(data)
            return true
        } catch {
            actionError = WriteFailure.message(for: error)
            return false
        }
    }

    func save(_ edited: EditablePost) async -> Bool {
        let done = await run { _ = try await $0.updatePost(edited) }
        if done {
            session.contentChanged()
            await load(force: true)
        }
        return done
    }

    func delete(_ id: String) async -> Bool {
        let done = await run { try await $0.deletePost(id: id) }
        if done { session.contentChanged() }
        return done
    }

    func setTags(on postId: String, userIds: [String]) async -> Bool {
        let done = await run { _ = try await $0.setTags(postId: postId, userIds: userIds) }
        if done { await load(force: true) }
        return done
    }

    func moderate(_ postId: String, to status: Rellm_Moderation) async {
        if await run({ try await $0.moderate(postId: postId, to: status) }) {
            session.contentChanged()
            await load(force: true)
        }
    }
}

struct PostDetailPage: View {
    let host: String
    let postId: String
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @Environment(\.barInset) private var barInset

    var body: some View {
        let model = holder.model(session: session, host: host, postId: postId)
        PostDetailContent(model: model)
            .sourceThemed(host: host)
            .contentMargins(.bottom, barInset, for: .scrollContent)
            .contentMargins(.bottom, barInset, for: .scrollIndicators)
            .barTitle("Post")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: "\(host)/\(postId)") { await model.load() }
            .onChange(of: session.contentRevision) { _, _ in Task { await model.load(force: true) } }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: PostDetailModel?
        func model(session: NativeSession, host: String, postId: String) -> PostDetailModel {
            if let created, created.host == host, created.postId == postId { return created }
            let model = PostDetailModel(session: session, host: host, postId: postId)
            created = model
            return model
        }
    }
}

private struct PostDetailContent: View {
    @ObservedObject var model: PostDetailModel
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var editing: EditablePost?
    @State private var confirmsDelete = false
    @State private var tagging: PostThread?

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
            ContentUnavailableView("This post isn't available", systemImage: "questionmark.folder", description: Text("It may have been deleted, or you may not be allowed to see it."))
        case .loaded:
            if let thread = model.thread {
                if model.opensAsEvent {
                    // As the web app's `/post/<id>` does for an event's post: its own page, in this stack entry.
                    EventDetailPage(host: model.host, eventId: model.resolvedEvent?.id ?? model.postId, linkedOccasionId: model.postId,
                                    preloaded: model.resolvedEvent.map { ($0.detail, $0.accountId) })
                } else {
                    loaded(thread)
                }
            }
        }
    }

    private func loaded(_ thread: PostThread) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PostCard(post: thread.post, opens: false)
                actions(thread)
                StarredByList(item: thread.post.markable)
                HStack {
                    Text(thread.replyTotal == 1 ? "1 reply" : "\(thread.replyTotal) replies").font(.headline)
                    Spacer()
                    Button { reply(to: thread) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                        .buttonStyle(.bordered)
                }
                ForEach(thread.replies) { ReplyNode(thread: $0, model: model, depth: 1, edit: { editing = $0 }, remove: delete) }
            }
            .padding(12)
        }
        .reportsScroll()
        .refreshable { await model.load(force: true) }
        .reportsError(model.actionError)
        // (What a sheet was refused is said in the sheet, and goes with it.)
        .sheet(item: $editing, onDismiss: { model.actionError = nil }) { edited in
            EditPostSheet(post: edited, error: model.actionError) { await model.save($0) }
        }
        .sheet(item: $tagging, onDismiss: { model.actionError = nil }) { thread in
            TagEditorSheet(thread: thread, model: model)
        }
    }

    private func actions(_ thread: PostThread) -> some View {
        HStack(spacing: 10) {
            if let link = session.webLink(for: thread.post) {
                ShareLink(item: link) { Label("Share", systemImage: "square.and.arrow.up") }
                BrowserLink("Open in Browser", url: link)
            }
            if model.canEdit(thread.editable) {
                Menu {
                    Button { editing = thread.editable } label: { Label("Edit", systemImage: "pencil") }
                    Button { tagging = thread } label: { Label("Edit Tags", systemImage: "tag") }
                    if let moderate = model.viewer, moderate.can(.moderatePosts) {
                        Menu("Moderation") {
                            ForEach([Rellm_Moderation.unmoderated, .pending, .approved, .rejected], id: \.rawValue) { status in
                                Button(status.label) { Task { await model.moderate(thread.editable.id, to: status) } }
                            }
                        }
                    }
                    Button(role: .destructive) { confirmsDelete = true } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Label("Manage", systemImage: "ellipsis.circle")
                }
                .deleteConfirmation(isPresented: $confirmsDelete) { delete(thread.editable.id) }
            }
            Spacer()
            if model.busy { ProgressView() }
        }
        .font(.subheadline)
        .buttonStyle(.bordered)
    }

    private func delete(_ id: String) {
        Task {
            if await model.delete(id) {
                if id == model.postId { dismiss() } else { await model.load(force: true) }
            }
        }
    }

    private func reply(to thread: PostThread) {
        session.composer = .post(host: model.host, replyTo: thread.editable.id)
    }
}

private extension View {
    /// Asks before a post or reply is deleted. For the button (or menu) that asks, not the page: the system points the
    /// confirmation at the view it is attached to.
    func deleteConfirmation(isPresented: Binding<Bool>, delete: @escaping () -> Void) -> some View {
        confirmationDialog("Delete this?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone.")
        }
    }
}

/// A reply and the replies to it, each level indented a little (up to a point, so deep threads stay readable).
private struct ReplyNode: View {
    let thread: PostThread
    @ObservedObject var model: PostDetailModel
    let depth: Int
    let edit: (EditablePost) -> Void
    /// Deletes a reply (its own button has asked first).
    let remove: (String) -> Void
    @State private var confirmsDelete = false
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                AuthorRow(author: thread.post.author, date: thread.post.createdAt)
                if !thread.post.content.isEmpty { RichBlocksView(blocks: thread.post.content) }
                if !thread.post.media.isEmpty { MediaGrid(media: thread.post.media, sensitive: false, source: thread.post.source, post: thread.post, scope: "postPage/\(thread.post.id)") }
                HStack(spacing: 16) {
                    MarkButtons(post: thread.post)
                    Button { session.composer = .post(host: model.host, replyTo: thread.editable.id) } label: {
                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                    }
                    if model.canEdit(thread.editable) {
                        Button { edit(thread.editable) } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { confirmsDelete = true } label: { Label("Delete", systemImage: "trash") }
                            .deleteConfirmation(isPresented: $confirmsDelete) { remove(thread.editable.id) }
                    }
                    Spacer()
                }
                .font(.footnote)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            ForEach(thread.replies) { ReplyNode(thread: $0, model: model, depth: depth + 1, edit: edit, remove: remove) }
                .padding(.leading, depth < 5 ? 14 : 0)
        }
    }
}

/// Edits a post's title, text, link and who can see it.
struct EditPostSheet: View {
    @State var post: EditablePost
    var title = "Edit"
    var error: String?
    /// Saves the edited post; true when it went through (the sheet closes).
    let save: (EditablePost) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var visibility: VisibilityChoice = .serverPublic
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if post.replyToPostId == nil { TextField("Title", text: $post.title) }
                    TextField("Text", text: $post.content, axis: .vertical).lineLimit(4...16)
                    TextField("Link", text: $post.link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                VisibilitySection(visibility: $visibility)
            }
            .errorPopover(error)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            var edited = post
                            edited.visibility = visibility
                            if await save(edited) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(saving)
                }
            }
            .onAppear { visibility = post.visibility ?? .serverPublic }
        }
    }
}

/// Picks who a post tags (the server decides which tags wait for the tagged person's approval).
private struct TagEditorSheet: View {
    let thread: PostThread
    @ObservedObject var model: PostDetailModel
    @Environment(\.dismiss) private var dismiss
    @State private var tagged: [FeedAuthor] = []
    @State private var saving = false

    var body: some View {
        if let account = model.account {
            NavigationStack {
                UserPickerList(account: account, excluding: [thread.editable.authorId], selected: $tagged)
                    .errorPopover(model.actionError)
                    .navigationTitle("Edit Tags")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                saving = true
                                Task {
                                    if await model.setTags(on: thread.editable.id, userIds: tagged.map(\.id)) { dismiss() }
                                    saving = false
                                }
                            }
                            .disabled(saving)
                        }
                    }
                    .onAppear { tagged = thread.post.tags.filter { $0.status != .rejected }.map(\.user) }
            }
        }
    }
}
