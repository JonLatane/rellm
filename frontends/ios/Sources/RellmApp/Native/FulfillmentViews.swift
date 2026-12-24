import SwiftUI

/// One row of the Subscriptions / Fulfillment lists: what was bought, where it stands and the last thing said about it.
struct FulfillmentRow: View {
    let thread: FulfillmentThread
    let readerId: String
    let admin: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        let unread = thread.unreadCount(readerId: readerId, asAdmin: admin)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(thread.title).font(.headline).lineLimit(2)
                Spacer(minLength: 8)
                if unread > 0 {
                    Text("\(unread)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.red, in: Capsule())
                        .accessibilityLabel("\(unread) unread")
                }
            }
            if admin, let buyer = thread.buyer {
                Text(buyer.name).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                StatusPill(text: thread.stateText, tint: thread.state == .active ? .green : thread.state == .canceled ? .gray : .orange)
                if thread.isHosting {
                    StatusPill(text: thread.statusText, tint: thread.status == .fulfilled ? .green : thread.status == .inProgress ? .blue : .orange)
                }
            }
            if let last = thread.notes.last, !last.text.isEmpty {
                Text(last.text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct StatusPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tint.opacity(0.15), in: Capsule())
    }
}

/// A subscription's chat with the host admins. The buyer reads (only admins write); an admin on the Fulfillment tab also
/// writes notes and, for a Rellm hosting order, moves it along (opening one that is awaiting an admin marks it In Progress;
/// "Send and mark as Fulfilled" finishes it) -- the same rules as the web app's Fulfillment tab.
struct FulfillmentThreadPage: View {
    let account: RellmAccount
    let threadId: String
    let admin: Bool
    @EnvironmentObject private var session: NativeSession

    /// `session.inbox` is a reference the session holds, so reading it here wouldn't redraw when a poll lands a note from
    /// another admin: the content observes it itself.
    var body: some View {
        FulfillmentThreadContent(inbox: session.inbox, account: account, threadId: threadId, admin: admin)
    }
}

private struct FulfillmentThreadContent: View {
    @Environment(\.inGlassPanel) private var inGlassPanel
    @ObservedObject var inbox: InboxModel
    let account: RellmAccount
    let threadId: String
    let admin: Bool
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme
    @State private var draft = ""
    @State private var busy = false
    @State private var error: String?
    @State private var opened = false
    /// Opening or reading the chat failed: offer "Try Again".
    @State private var needsRetry = false
    /// A note landed while something else held `busy`: read once that is done.
    @State private var readPending = false
    /// The chat is on screen right now (as opposed to `opened`, which only records that it was opened once): only then is a
    /// note read, so one that arrives after the reader has left stays unread.
    @State private var visible = false
    /// Visited tabs stay mounted off to the side, and the app can go to the background, without `onDisappear` firing: so the
    /// chat counts as shown only while it has appeared, its tab is the selected one, and the app is active.
    @State private var tabShown = true
    @State private var appActive = true
    @Environment(\.tabIsFront) private var tabIsFront
    @Environment(\.scenePhase) private var scenePhase
    private var isShown: Bool { visible && tabShown && appActive }

    var body: some View {
        let thread = inbox.thread(threadId, accountId: account.id, admin: admin)
        VStack(spacing: 0) {
            if let thread {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            header(thread)
                            if needsRetry, let error {
                                HStack {
                                    ErrorLine(message: error)
                                    Button("Try Again") { Task { await retry() } }.buttonStyle(.bordered).disabled(busy)
                                }
                            }
                            ForEach(thread.notes) { note in
                                NoteBubble(note: note, thread: thread, mine: note.userId == account.userId, showStatus: thread.isHosting)
                                    .id(note.id)
                            }
                            if thread.notes.isEmpty { Text("No notes yet.").font(.subheadline).foregroundStyle(.secondary) }
                        }
                        .padding(12)
                    }
                    .reportsScroll()
                    .onChange(of: thread.notes.count) { _, _ in
                        if let last = thread.notes.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                        // A note that lands while the chat is open is read as it arrives, so the badge doesn't keep counting it.
                        Task { await readWhileOpen() }
                    }
                }
                if admin { composer(thread) } else { Color.clear.frame(height: 0).clearingBarAndKeyboard() }
            } else {
                ContentUnavailableView("This subscription is gone", systemImage: "tray")
            }
        }
        // (In the popover the glass shows through; the reply box is a blur of it.)
        .background(inGlassPanel ? Color.clear : theme.background)
        .barTitle(thread?.title ?? "Subscription")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMessagesButton()
        .onAppear {
            visible = true
            Task { await readWhileOpen() }  // what came in while the chat was out of view (or before it was shown)
        }
        .onDisappear {
            visible = false
            readPending = false
        }
        .onChange(of: tabIsFront, initial: true) { _, front in
            tabShown = front
            if front { Task { await readWhileOpen() } }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            appActive = phase == .active
            if phase == .active { Task { await readWhileOpen() } }
        }
        .panelMaximize(.fulfillmentThread(accountId: account.id, threadId: threadId, admin: admin))
        .task(id: threadId) { await open() }
    }

    private func header(_ thread: FulfillmentThread) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                StatusPill(text: thread.stateText, tint: thread.state == .active ? .green : thread.state == .canceled ? .gray : .orange)
                if thread.isHosting {
                    StatusPill(text: thread.statusText, tint: thread.status == .fulfilled ? .green : thread.status == .inProgress ? .blue : .orange)
                }
                Text(thread.price).font(.caption).foregroundStyle(.secondary)
            }
            if admin, let buyer = thread.buyer { Text("Bought by \(buyer.name)").font(.subheadline) }
            if let renews = thread.renewsAt, thread.state != .canceled {
                Text("\(thread.state == .endsAtRenewal ? "Ends" : "Renews") \(renews.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(thread.processHint(asAdmin: admin)).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.wash, in: RoundedRectangle(cornerRadius: 12))
    }

    private func composer(_ thread: FulfillmentThread) -> some View {
        VStack(spacing: 0) {
            Divider()
            VStack(spacing: 8) {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Write a note…", text: $draft, axis: .vertical)
                        .lineLimit(1...5)
                        .textFieldStyle(.roundedBorder)
                    Button { Task { await send(thread, status: thread.status) } } label: {
                        if busy { ProgressView() } else { Image(systemName: "paperplane.fill") }
                    }
                    .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send note")
                }
                if thread.isHosting {
                    Button { Task { await send(thread, status: .fulfilled) } } label: {
                        Text("Send and mark as Fulfilled").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy || (thread.status == .fulfilled && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
                if let error { ErrorLine(message: error) }
            }
            .padding(10)
        }
        .clearingBarAndKeyboard()
        .background(inGlassPanel ? AnyShapeStyle(Material.ultraThinMaterial) : AnyShapeStyle(theme.background))
    }

    /// Opening a chat reads it (the buyer's marker, or the admin's own), and a hosting order still awaiting an admin
    /// moves to In Progress -- once per time the page opens. Opening, retrying, reading and sending share the one `busy`
    /// guard, so two writes never start from the same copy of the chat (the server refuses the second one if they do).
    private func open() async {
        guard !busy, !opened, let thread = inbox.thread(threadId, accountId: account.id, admin: admin),
            let data = session.dataSource(host: account.host, account: account.id)
        else { return }
        busy = true
        error = nil
        needsRetry = false
        defer { release() }
        do {
            if admin, thread.isHosting, thread.status == .awaitingHostAdmin {
                let saved = try await data.appendFulfillmentNote(to: thread, userId: account.userId, text: "", status: .inProgress)
                inbox.replace(saved, accountId: account.id, admin: true)
            }
            opened = true
        } catch {
            // Not opened: the status didn't change (a dropped connection, or another admin adding a note first). Bring the
            // thread up to date and let the reader try again.
            fail("Couldn't open this order", error)
            await inbox.refresh()
            return
        }
        await markRead()
    }

    private func retry() async {
        if opened { await readWhileOpen() } else { await open() }
    }

    /// For notes that arrive while the page is open. One that lands while another write holds `busy` is read when that ends.
    private func readWhileOpen() async {
        guard opened, isShown else { return }
        guard !busy else {
            readPending = true
            return
        }
        busy = true
        defer { release() }
        await markRead()
    }

    /// Ends the exclusive section, and starts the read a note asked for while it was held.
    private func release() {
        busy = false
        if readPending {
            readPending = false
            Task { await readWhileOpen() }
        }
    }

    /// Moves the reader's marker past what's shown. A note that lands while that is in flight is caught by looking again.
    /// Call only while holding `busy`.
    private func markRead() async {
        guard let data = session.dataSource(host: account.host, account: account.id) else { return }
        for _ in 0..<3 {
            readPending = false
            guard isShown, let current = inbox.thread(threadId, accountId: account.id, admin: admin),
                current.unreadCount(readerId: account.userId, asAdmin: admin) > 0
            else { return }
            do {
                let saved = try await data.markFulfillmentNotesRead(current, asAdmin: admin)
                inbox.replace(saved, accountId: account.id, admin: admin)
                if needsRetry {
                    needsRetry = false
                    error = nil
                }
            } catch {
                fail("Couldn't mark this chat as read", error)
                return
            }
        }
    }

    private func fail(_ what: String, _ cause: Error) {
        error = "\(what): \(WriteFailure.message(for: cause))"
        needsRetry = true
    }

    private func send(_ thread: FulfillmentThread, status: Rellm_FulfillmentStatus) async {
        guard !busy, let data = session.dataSource(host: account.host, account: account.id) else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        error = nil
        defer { release() }
        do {
            let saved = try await data.appendFulfillmentNote(to: thread, userId: account.userId, text: text, status: status)
            inbox.replace(saved, accountId: account.id, admin: admin)
            draft = ""
            await inbox.refresh()
            // Whatever the refresh brought in (another admin's or the buyer's note) is read too.
            if opened, isShown { await markRead() }
        } catch {
            self.error = WriteFailure.message(for: error)
            // The note was refused because the chat moved on (another admin wrote first): show it as it is now, keeping the
            // draft, so the next send is against the current history instead of a stale copy.
            await inbox.refresh()
        }
    }
}

private struct NoteBubble: View {
    let note: FulfillmentNoteItem
    let thread: FulfillmentThread
    let mine: Bool
    let showStatus: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                Text(author).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    if !note.text.isEmpty { Text(note.text) }
                    if showStatus { Text(statusText).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                }
                .padding(10)
                .background(mine ? theme.anchor.opacity(0.18) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                if let created = note.createdAt {
                    Text(created, format: .dateTime.month(.abbreviated).day().hour().minute()).font(.caption2).foregroundStyle(.secondary)
                }
            }
            if !mine { Spacer(minLength: 40) }
        }
        .accessibilityElement(children: .combine)
    }

    private var author: String {
        if mine { return "You" }
        return note.userId == thread.buyerId ? (thread.buyer?.name ?? "Buyer") : "Host admin"
    }

    private var statusText: String {
        switch note.status {
        case .fulfilled: return "Marked Fulfilled"
        case .inProgress: return "In progress"
        default: return "Awaiting host admin"
        }
    }
}
