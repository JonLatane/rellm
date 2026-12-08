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
        switch route {
        case .profile(let ref): ProfilePage(ref: ref)
        case .post(let host, let id): PostDetailPage(host: host, postId: id)
        case .event(let host, let id): EventDetailPage(host: host, eventId: id)
        case .userList(let host, let userId, let kind): UserListPage(host: host, userId: userId, kind: kind)
        case .messages: MessagesPage()
        case .starred: StarredPage()
        case .editProfile(let accountId): EditProfilePage(accountId: accountId)
        case .serverSettings(let host): ServerSettingsPage(host: host)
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
