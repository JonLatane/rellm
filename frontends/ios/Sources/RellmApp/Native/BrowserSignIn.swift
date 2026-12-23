import SwiftUI
import WebKit

/// Signing in through the server's own web page (`/auth/to`, the web app's "Sign in from <server>"; see `AccountService.beginBrowserSignIn`).
/// The ordinary way is the system browser, in `AccountsModel.signInFromBrowser`: the password is typed into the reader's own browser at
/// the server's real address and never reaches the app. This file is the other way, behind the admin Debug tab's "Sign in Via
/// Webview": the same page in a small web view in the Accounts panel's web tab.
extension NativeSession {
    /// Finishes a browser sign-in from the payload of the `/auth/app/<payload>` link the server's page returned -- through the app's
    /// own link handling (the system browser's answer) or the web tab's. Success adds the account; a failure is shown in the panel.
    func completeBrowserSignIn(payload: String) async {
        do {
            let account = try await accounts.finishBrowserSignIn(payload: payload)
            await accounts.rememberServer(account.host)
            accountsNotice = nil
            withAnimation(Motion.smooth) { webSignIn = nil }
            await reload()
            // The new account is in the list: the form that started the sign-in is done with.
            browserSignIns += 1
        } catch {
            accountsNotice = AccountsModel.describe(error)
            withAnimation(Motion.smooth) { webSignIn = nil }
            await reload()
        }
        // The Accounts card shows the new account (or why there isn't one).
        withAnimation(Motion.panel) { accountsOpen = true }
    }

    /// The web tab was closed, or the sign-in cancelled.
    func cancelWebSignIn() async {
        await accounts.cancelBrowserSignIn()
        withAnimation(Motion.smooth) { webSignIn = nil }
    }
}

/// The Accounts panel's web tab: the server's sign-in page, small, with the warning that goes with a web view.
struct WebSignInTab: View {
    let request: BrowserSignInRequest
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme

    static let warning = "Entering important passwords in WebViews is always a bad idea, in any app."

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(Self.warning, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
            Text("Signing in to \(request.server). Your browser is the safer place: close this tab and use \"Sign in from \(request.server)…\" instead.")
                .font(.caption).foregroundStyle(.secondary)
            WebSignInView(request: request, appHost: session.mainHost) { payload in
                Task { await session.completeBrowserSignIn(payload: payload) }
            }
            .frame(minHeight: 340, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.3)))
            Button("Cancel") { Task { await session.cancelWebSignIn() } }
                .font(.subheadline.weight(.medium))
        }
        .padding(16)
    }
}

/// A `WKWebView` that shows only the server's own https pages, keeps nothing (a non-persistent data store: no cookies, no cache, no
/// saved logins left behind when the tab closes) and hands the returning `/auth/app/<payload>` link to the app instead of loading it.
private struct WebSignInView: UIViewRepresentable {
    let request: BrowserSignInRequest
    let appHost: String
    let onReturn: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(server: request.server, appHost: appHost, onReturn: onReturn) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = false
        view.load(URLRequest(url: request.url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.navigationDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let server: String
        let appHost: String
        let onReturn: (String) -> Void

        init(server: String, appHost: String, onReturn: @escaping (String) -> Void) {
            self.server = server
            self.appHost = appHost
            self.onReturn = onReturn
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            if let payload = BrowserSignInLink.payload(of: url, host: appHost) {
                decisionHandler(.cancel)
                onReturn(payload)
                return
            }
            // Only the server's own https pages: nothing else is shown next to a password field.
            let authority = url.port.map { "\(url.host?.lowercased() ?? ""):\($0)" } ?? url.host?.lowercased()
            decisionHandler(url.scheme?.lowercased() == "https" && authority == server ? .allow : .cancel)
        }
    }
}
