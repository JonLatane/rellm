import SwiftUI

private struct OpenRouteKey: EnvironmentKey { static let defaultValue: (AppRoute) -> Void = { _ in } }
private struct LeaveRouteKey: EnvironmentKey { static let defaultValue: (AppRoute) -> Bool = { _ in false } }

extension EnvironmentValues {
    /// Pushes a page onto the tab's navigation stack (a post's thread, an event, a profile, Messages...).
    var openRoute: (AppRoute) -> Void {
        get { self[OpenRouteKey.self] }
        set { self[OpenRouteKey.self] = newValue }
    }

    /// Goes back from a page of the tab's stack by taking it off the stack's path; `false` when it isn't the one on top.
    var leaveRoute: (AppRoute) -> Bool {
        get { self[LeaveRouteKey.self] }
        set { self[LeaveRouteKey.self] = newValue }
    }
}

/// The page a route leads to.
struct RouteDestination: View {
    let route: AppRoute

    var body: some View {
        page
            // A page pushed over another is its own place: a post playing in the feed below is not the one on this page.
            .mediaScope("route:\(String(describing: route))")
            .pageBar(route: route)
    }

    @ViewBuilder
    private var page: some View {
        switch route {
        case .profile(let ref): ProfilePage(ref: ref)
        case .post(let host, let id): PostDetailPage(host: host, postId: id)
        case .event(let host, let id): EventDetailPage(host: host, eventId: id)
        case .media(let host, let id): MediaItemPage(host: host, mediaId: id)
        case .federatedPost(let source, let id): FederatedPostPage(source: source, postId: id)
        case .userList(let host, let userId, let kind): UserListPage(host: host, userId: userId, kind: kind)
        case .messages: MessagesPage()
        case .starred: StarredPage()
        case .messageThread(let accountId, let threadId): MessageThreadRoute(accountId: accountId, threadId: threadId)
        case .fulfillmentThread(let accountId, let threadId, let admin): FulfillmentThreadRoute(accountId: accountId, threadId: threadId, admin: admin)
        case .editProfile(let accountId): EditProfilePage(accountId: accountId)
        case .serverSettings(let host): ServerSettingsPage(host: host)
        case .sessions: AllSessionsPage()
        }
    }
}

/// A button's label that says what is being done, with a spinner while it is.
struct BusyLabel: View {
    let title: String
    let systemImage: String
    var busy = false

    var body: some View {
        if busy {
            HStack(spacing: 6) {
                ProgressView()
                Text(title)
            }
        } else {
            Label(title, systemImage: systemImage)
        }
    }
}

/// An error that belongs where it is: a list or page that couldn't be loaded, or what is wrong with a field. What a server refused is
/// shown in the page's error card instead (`reportsError`, `ErrorPopover.swift`).
struct ErrorLine: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(.red)
            .accessibilityElement(children: .combine)
    }
}

extension Rellm_Moderation {
    var label: String {
        switch self {
        case .unmoderated: return "Unmoderated"
        case .pending: return "Pending"
        case .approved: return "Approved"
        case .rejected: return "Rejected"
        default: return "Unknown"
        }
    }
}

/// A conversation opened by its IDs (a popover's "maximize" from inside a thread, a tapped notification): looked up in the
/// inbox, which the page observes, so it appears when the inbox has it -- which a notification may arrive ahead of.
private struct MessageThreadRoute: View {
    let accountId: String
    let threadId: String
    @EnvironmentObject private var session: NativeSession

    var body: some View { Content(inbox: session.inbox, accountId: accountId, threadId: threadId) }

    private struct Content: View {
        @ObservedObject var inbox: InboxModel
        let accountId: String
        let threadId: String
        @EnvironmentObject private var session: NativeSession
        /// Read from the conversation's own history: the inbox holds only the newest messages.
        @State private var fetched: MessageThread?

        var body: some View {
            if let account = session.rellmAccounts.first(where: { $0.id == accountId }),
                let thread = inbox.snapshots[accountId]?.threads.first(where: { $0.id == threadId }) ?? fetched
            {
                MessageThreadPage(account: account, thread: thread)
            } else {
                AwaitedConversation(inbox: inbox, title: "Conversation not found", systemImage: "envelope")
                    .task {
                        guard let account = session.rellmAccounts.first(where: { $0.id == accountId }),
                            let data = session.dataSource(host: account.host, account: account.id),
                            let history = try? await data.messageHistory(groupId: threadId)
                        else { return }
                        fetched = MessageThread.group(history.messages).first { $0.id == threadId }
                    }
            }
        }
    }
}

private struct FulfillmentThreadRoute: View {
    let accountId: String
    let threadId: String
    let admin: Bool
    @EnvironmentObject private var session: NativeSession

    var body: some View { Content(inbox: session.inbox, accountId: accountId, threadId: threadId, admin: admin) }

    private struct Content: View {
        @ObservedObject var inbox: InboxModel
        let accountId: String
        let threadId: String
        let admin: Bool
        @EnvironmentObject private var session: NativeSession
        /// Once the chat has been shown it stays built: the page itself says when the subscription has gone.
        @State private var found = false

        var body: some View {
            // (The page is built only once the chat is loaded: it reads it as it opens.)
            if let account = session.rellmAccounts.first(where: { $0.id == accountId }),
                found || inbox.thread(threadId, accountId: accountId, admin: admin) != nil
            {
                FulfillmentThreadPage(account: account, threadId: threadId, admin: admin)
                    .onAppear { found = true }
            } else {
                AwaitedConversation(inbox: inbox, title: "Subscription not found", systemImage: "shippingbox")
            }
        }
    }
}

/// A spinner while the inbox may still bring the conversation (a cold launch from a notification, a stream a moment behind
/// it), then that it isn't there.
private struct AwaitedConversation: View {
    let inbox: InboxModel
    let title: String
    let systemImage: String
    @State private var gaveUp = false

    var body: some View {
        Group {
            if gaveUp {
                ContentUnavailableView(title, systemImage: systemImage)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            await inbox.refresh()
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { gaveUp = true }
        }
    }
}
