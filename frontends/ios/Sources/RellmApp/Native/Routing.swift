import SwiftUI

private struct OpenRouteKey: EnvironmentKey { static let defaultValue: (AppRoute) -> Void = { _ in } }

extension EnvironmentValues {
    /// Pushes a page onto the tab's navigation stack (a post's thread, an event, a profile, Messages...).
    var openRoute: (AppRoute) -> Void {
        get { self[OpenRouteKey.self] }
        set { self[OpenRouteKey.self] = newValue }
    }
}

/// The page a route leads to.
struct RouteDestination: View {
    let route: AppRoute

    var body: some View {
        page
            // A page pushed over another is its own place: a post playing in the feed below is not the one on this page.
            .mediaScope("route:\(String(describing: route))")
            // A person's followers (and the rest of that list) keep the system bar: their search field lives in it.
            .pageBar(!route.isUserList)
    }

    @ViewBuilder
    private var page: some View {
        switch route {
        case .profile(let ref): ProfilePage(ref: ref)
        case .post(let host, let id): PostDetailPage(host: host, postId: id)
        case .event(let host, let id): EventDetailPage(host: host, eventId: id)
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

/// An error line under a form or a section.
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

/// A conversation opened by its IDs (a popover's "maximize" from inside a thread): looked up in the inbox, which the page
/// observes, so it appears when the inbox has loaded.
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

        var body: some View {
            if let account = session.rellmAccounts.first(where: { $0.id == accountId }),
                let thread = inbox.snapshots[accountId]?.threads.first(where: { $0.id == threadId })
            {
                MessageThreadPage(account: account, thread: thread)
            } else {
                ContentUnavailableView("Conversation not found", systemImage: "envelope")
                    .task { await inbox.refresh() }
            }
        }
    }
}

private struct FulfillmentThreadRoute: View {
    let accountId: String
    let threadId: String
    let admin: Bool
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        if let account = session.rellmAccounts.first(where: { $0.id == accountId }) {
            FulfillmentThreadPage(account: account, threadId: threadId, admin: admin)
        } else {
            ContentUnavailableView("Subscription not found", systemImage: "shippingbox")
        }
    }
}
