import SwiftUI
import UIKit
import WebKit

enum WebLoadState: Equatable {
    case loading
    case loaded
    case failed
}

/// A tab's page: the server's web app, in a `WKWebView` that shares cookies (so one sign-in covers every tab).
struct SiteWebView: UIViewRepresentable {
    let url: URL
    let policy: WebNavigationPolicy
    /// What shows through behind the page while it loads and when it's over-scrolled: the server's primary color.
    let underPageColor: UIColor
    /// Bumped to ask for a reload (the error screen's Retry).
    let reloadToken: Int
    /// This tab's conversation with its page: Accounts panel state in, layout and button presses out.
    let shell: PageShell
    /// Where the native navigation bar is (the page keeps clear of it).
    let layout: NativeLayout
    /// This tab is the one on screen (the others are loaded but hidden).
    let active: Bool
    @Binding var loadState: WebLoadState

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.applicationNameForUserAgent = AppConfiguration.userAgentSuffix
        let controller = WKUserContentController()
        // A tab that starts out hidden (every one but the first, which are all loaded at launch) says so from its
        // first line, so it never opens the connections only a visible page needs.
        shell.setActive(active)
        controller.addUserScript(
            WKUserScript(
                source: NativeShell.script(active: active), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.add(ShellMessageHandler(shell: shell), name: NativeShell.messageName)
        configuration.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        // The server's primary color behind the page: it shows until the page paints (no white flash) and, being
        // the scroll view's own background too, in the gap an overscroll (a pull down at the top) opens up --
        // which would otherwise be black.
        webView.isOpaque = false
        webView.backgroundColor = underPageColor
        webView.scrollView.backgroundColor = underPageColor
        webView.underPageBackgroundColor = underPageColor
        shell.attach(webView)
        shell.apply(layout)
        #if DEBUG
            webView.isInspectable = true
        #endif
        context.coordinator.load(url, in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        webView.backgroundColor = underPageColor
        webView.scrollView.backgroundColor = underPageColor
        webView.underPageBackgroundColor = underPageColor
        shell.apply(layout)
        shell.setActive(active)
        if coordinator.requestedURL != url {
            coordinator.load(url, in: webView)
        } else if coordinator.handledReloadToken != reloadToken {
            coordinator.handledReloadToken = reloadToken
            if webView.url == nil { coordinator.load(url, in: webView) } else { webView.reload() }
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: SiteWebView
        private(set) var requestedURL: URL?
        var handledReloadToken: Int
        private let downloads: DownloadController

        init(_ parent: SiteWebView) {
            self.parent = parent
            self.handledReloadToken = parent.reloadToken
            self.downloads = DownloadController()
        }

        func load(_ url: URL, in webView: WKWebView) {
            requestedURL = url
            webView.load(URLRequest(url: url))
        }

        // MARK: Navigation

        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url else { return .allow }
            // Only top-level navigations (and new-window requests) are policed: embeds in iframes load as they like.
            if let frame = navigationAction.targetFrame, !frame.isMainFrame { return .allow }
            // A script's `window.open` (no target frame yet) is decided in `createWebViewWith` below.
            if navigationAction.targetFrame == nil, navigationAction.navigationType == .other { return .allow }
            switch parent.policy.decision(for: url) {
            case .inApp:
                // `<a download>` to our own site: save it (a download link to another site goes to Safari, below).
                return navigationAction.shouldPerformDownload ? .download : .allow
            case .external:
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                return .cancel
            case .block:
                return .cancel
            }
        }

        /// A page that turns out to be a file to save (`Content-Disposition: attachment`, as `?download=true` is
        /// served) or that WebKit can't show is downloaded instead of replacing the page.
        func webView(
            _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse
        ) async -> WKNavigationResponsePolicy {
            guard navigationResponse.isForMainFrame else { return .allow }
            let disposition = (navigationResponse.response as? HTTPURLResponse)?
                .value(forHTTPHeaderField: "Content-Disposition")
            if Downloads.isAttachment(contentDisposition: disposition) || !navigationResponse.canShowMIMEType {
                return .download
            }
            return .allow
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            downloads.adopt(download)
        }

        func webView(
            _ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload
        ) {
            downloads.adopt(download)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.loadState = .loading
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            // The new document needs the bar's layout (and whether it is the tab on screen) again.
            parent.shell.reapplyDocumentState()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.loadState = .loaded
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleFailure(error, in: webView)
        }

        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
        ) {
            handleFailure(error, in: webView)
        }

        private func handleFailure(_ error: Error, in webView: WKWebView) {
            let nsError = error as NSError
            // Superseded by another navigation: that one reports how it went.
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
            // "Frame load interrupted": the navigation became a download. The page it started from is still there.
            if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
                if webView.url != nil, !webView.isLoading { parent.loadState = .loaded }
                return
            }
            parent.loadState = .failed
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            // iOS reclaimed the page's process (memory pressure); bring the page back.
            webView.reload()
        }

        // MARK: New windows

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            guard let url = navigationAction.request.url else { return nil }
            let decision = parent.policy.decision(for: url)
            // A *script* opening a window (`window.open`) needs a real window, linked back to its opener so the page
            // can keep talking to it -- the web app's Mastodon and Bluesky sign-in does exactly that, and starts with
            // `about:blank` before it knows the authorization URL. So this is decided before the same-site shortcut
            // below, which would otherwise navigate the *current* page to the blank one.
            if navigationAction.navigationType == .other, decision != .block,
                ["https", "about"].contains(url.scheme?.lowercased() ?? ""),
                let presenter = webView.window?.rootViewController
            {
                return PopupWindow.present(configuration: configuration, from: presenter)
            }
            switch decision {
            case .inApp:
                if navigationAction.shouldPerformDownload {
                    // `<a download target="_blank">` (the web app's Download links): save it, don't open it.
                    webView.startDownload(using: navigationAction.request) { [downloads] in downloads.adopt($0) }
                } else {
                    // `target="_blank"` to our own site: just navigate here. (If it turns out to be an attachment,
                    // the navigation response policy above downloads it.)
                    webView.load(navigationAction.request)
                }
            case .external:
                // A tapped link to another site opens in Safari.
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            case .block:
                break
            }
            return nil
        }
    }
}

/// A sheet hosting a page's `window.open` popup (e.g. a sign-in with another Rellm, Mastodon or Bluesky server).
final class PopupWindow: UIViewController, WKUIDelegate, WKNavigationDelegate {
    private let webView: WKWebView

    private init(configuration: WKWebViewConfiguration) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        webView.uiDelegate = self
        webView.navigationDelegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows a popup window and returns its web view for WebKit to load into.
    @MainActor
    static func present(configuration: WKWebViewConfiguration, from presenter: UIViewController) -> WKWebView {
        let popup = PopupWindow(configuration: configuration)
        let navigation = UINavigationController(rootViewController: popup)
        popup.navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .close, primaryAction: UIAction { [weak popup] _ in popup?.dismiss(animated: true) })
        var top = presenter
        while let presented = top.presentedViewController { top = presented }
        top.present(navigation, animated: true)
        return popup.webView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    /// A popup is for web sign-in pages: nothing else (`tel:`, app deep links, ...) may be launched from it.
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        ["https", "about"].contains(navigationAction.request.url?.scheme?.lowercased() ?? "") ? .allow : .cancel
    }

    /// The page called `window.close()` (a finished sign-in does).
    func webViewDidClose(_ webView: WKWebView) {
        dismiss(animated: true)
    }
}
