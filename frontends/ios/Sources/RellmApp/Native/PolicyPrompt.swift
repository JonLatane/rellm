import SwiftUI

/// Puts up the policies a signed-in account has yet to accept (`NativeSession.policyUpdate`), in the colors of the server
/// that asks. It can't be swiped away: the reader accepts, or turns the account off.
struct PolicyPrompt: ViewModifier {
    @ObservedObject var session: NativeSession
    let dark: Bool

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { session.policyUpdate }, set: { _ in })) { update in
            PolicySheet(session: session, update: update, look: look(update.host))
                .interactiveDismissDisabled()
                .id(update)
        }
    }

    private func look(_ host: String) -> ServerLook {
        let branding = host == session.mainHost ? session.mainBranding : (session.serverBrandings.branding(for: host) ?? .fallback)
        return ServerLook(branding: branding, host: host, dark: dark, logoURL: nil)
    }
}

/// Observes the session itself, so a failed acceptance shows on the sheet already up.
private struct PolicySheet: View {
    @ObservedObject var session: NativeSession
    let update: PolicyUpdate
    let look: ServerLook

    var body: some View {
        TermsSheet(
            title: update.serverName, subtitle: "The policies changed. Accept them to keep using @\(update.username).",
            sections: update.sections, host: update.host, look: look,
            cancelTitle: "Turn Off Account", cancel: { Task { await session.declinePolicies(update) } },
            error: session.policyError, isBusy: session.isAcceptingPolicies
        ) {
            Task { await session.acceptPolicies(update) }
        }
    }
}
