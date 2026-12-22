import SwiftUI
import UIKit
import WebKit

/// The in-app browser: the tabs and history (`BrowserSession`, saved on the device) and a web view per tab, made the first time a
/// tab is shown and kept until it is closed.
@MainActor
final class BrowserModel: ObservableObject {
    private static let key = "rellm.browser.session.v1"

    /// What the toolbar shows about the selected tab's web view.
    struct PageState: Equatable {
        var canGoBack = false
        var canGoForward = false
        var isLoading = false
        /// Why the last load failed, until another one starts.
        var error: String?
    }

    @Published private(set) var session: BrowserSession
    /// By tab id.
    @Published private(set) var states: [String: PageState] = [:]
    private var pages: [String: BrowserWebPage] = [:]
    /// Whether closed tabs' history is kept, for a tab a page closes itself (`window.close()`).
    var keepsHistory: () -> Bool = { false }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        session = BrowserSession.decode(defaults.data(forKey: Self.key))
    }

    var selectedState: PageState { states[session.selectedId] ?? PageState() }

    private func change(_ body: (inout BrowserSession) -> Void) {
        var next = session
        body(&next)
        guard next != session else { return }
        session = next
        defaults.set(next.encoded(), forKey: Self.key)
    }

    // MARK: Tabs

    func newTab() { change { $0.open() } }

    func select(_ id: String) { change { $0.select(id) } }

    func move(_ id: String, onto target: String) { change { $0.move(id, onto: target) } }

    func move(_ id: String, by offset: Int) { change { $0.move(id, by: offset) } }

    func close(_ id: String, keepsHistory: Bool) {
        drop(id)
        change { $0.close(id, keepsHistory: keepsHistory) }
    }

    /// A link from somewhere in the app: in a new tab (or the selected one, while nothing has been opened in it).
    func open(_ url: URL) {
        let address = url.absoluteString
        var id = ""
        change { id = $0.open(url: address) }
        // (An empty tab that was reused may already have a web view.)
        pages[id]?.load(address)
    }

    /// Loads an address in the selected tab (the address field, the History list).
    func load(_ address: String) {
        let id = session.selectedId
        if let page = pages[id] {
            page.load(address)
        } else {
            change { $0.visit(tab: id, url: address, title: "") }
        }
    }

    // MARK: History

    func forgetClosedHistory() { change { $0.forgetClosedHistory() } }

    func clearHistory() { change { $0.clearHistory() } }

    // MARK: Web views

    /// The web view of a tab, made (and its page loaded, or its back and forward lists restored) the first time it is asked for.
    func webView(for id: String) -> WKWebView {
        if let page = pages[id] { return page.webView }
        let page = BrowserWebPage(tabId: id, model: self)
        pages[id] = page
        if let tab = session.tabs.first(where: { $0.id == id }) {
            if let state = tab.state {
                page.webView.interactionState = state
            } else if let url = tab.url {
                page.load(url)
            }
        }
        return page.webView
    }

    /// Whether a tab has a web view: a page's new window has one before it has an address.
    func hasPage(_ id: String) -> Bool { pages[id] != nil }

    func goBack() { pages[session.selectedId]?.webView.goBack() }

    func goForward() { pages[session.selectedId]?.webView.goForward() }

    func go(to item: WKBackForwardListItem) { pages[session.selectedId]?.webView.go(to: item) }

    /// The pages behind (nearest first) or ahead of the selected tab's, for the back and forward buttons' menus.
    func backForwardItems(forward: Bool) -> [WKBackForwardListItem] {
        guard let list = pages[session.selectedId]?.webView.backForwardList else { return [] }
        return forward ? list.forwardList : Array(list.backList.reversed())
    }

    /// Whether the selected tab's failed load can be asked for again: WebKit usually keeps a form's data to itself, and then all
    /// there is to do is go back to the page and send it from there.
    var canResend: Bool {
        guard let request = pages[session.selectedId]?.requested else { return true }
        return request.httpMethod == "GET" || request.httpBody != nil
    }

    func reloadOrStop() {
        guard let page = pages[session.selectedId] else { return }
        if page.webView.isLoading {
            page.webView.stopLoading()
        } else if states[session.selectedId]?.error != nil, let request = page.requested {
            // The load that failed, which the web view (still on the page before it) would not reload.
            if canResend {
                page.webView.load(request)
            } else {
                // A form whose data WebKit doesn't hand over: back to the page it is on, to be sent again.
                update(session.selectedId) { $0.error = nil }
            }
        } else if page.webView.url == nil, let url = session.selected.url {
            page.load(url)
        } else {
            page.webView.reload()
        }
    }

    /// The browser was switched off: its web views (and anything playing in them) go; the tabs are kept for next time.
    func unload() {
        for id in Array(pages.keys) { drop(id) }
    }

    private func drop(_ id: String) {
        pages.removeValue(forKey: id)?.tearDown()
        states[id] = nil
    }

    // MARK: From the web views

    fileprivate func update(_ id: String, _ body: (inout PageState) -> Void) {
        var state = states[id] ?? PageState()
        body(&state)
        if states[id] != state { states[id] = state }
    }

    fileprivate func visited(_ id: String, url: String, title: String, state: Data?) {
        change {
            $0.visit(tab: id, url: url, title: title)
            if let state { $0.saveState(tab: id, state) }
        }
    }

    /// `target="_blank"` / `window.open`: a new tab whose view is made with WebKit's configuration, so the window keeps its
    /// request (a form's data) and its tie to the page that opened it.
    fileprivate func openPopup(_ configuration: WKWebViewConfiguration) -> WKWebView {
        var id = ""
        change { id = $0.openWindow() }
        let page = BrowserWebPage(tabId: id, model: self, configuration: configuration)
        pages[id] = page
        return page.webView
    }

    fileprivate func closedByPage(_ id: String) { close(id, keepsHistory: keepsHistory()) }
}

/// One tab's web view and what listens to it.
@MainActor
private final class BrowserWebPage: NSObject, WKNavigationDelegate, WKUIDelegate {
    let tabId: String
    let webView: WKWebView
    private weak var model: BrowserModel?
    private var observations: [NSKeyValueObservation] = []
    /// What the main frame last asked for, loaded or not.
    private(set) var requested: URLRequest?
    /// The secure load that stands in for an `http` one.
    private var upgrade: WKNavigation?
    /// `http` addresses already asked for securely since the last page finished, so a server that sends them back can't loop.
    private var upgraded: Set<URL> = []
    /// A download is being asked about.
    private var askingDownload = false

    init(tabId: String, model: BrowserModel, configuration supplied: WKWebViewConfiguration? = nil) {
        self.tabId = tabId
        self.model = model
        let configuration = supplied ?? WKWebViewConfiguration()
        if supplied == nil { configuration.allowsInlineMediaPlayback = true }
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observations = [
            webView.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.report() } },
            webView.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.report() } },
            webView.observe(\.isLoading) { [weak self] _, _ in MainActor.assumeIsolated { self?.report() } },
            // (Pages that change their address without loading -- a single-page app -- and titles set late.)
            webView.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.record() } },
            webView.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.record() } },
        ]
    }

    func load(_ address: String) {
        guard let url = URL(string: address) else { return }
        webView.load(URLRequest(url: url))
    }

    func tearDown() {
        observations = []
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    private func report() {
        model?.update(tabId) {
            $0.canGoBack = webView.canGoBack
            $0.canGoForward = webView.canGoForward
            $0.isLoading = webView.isLoading
        }
    }

    /// Remembers where the tab is. While a page is loading its address isn't settled (redirects, a load that fails), so this
    /// waits for `didFinish`.
    private func record(finished: Bool = false) {
        guard finished || !webView.isLoading, let url = webView.url?.absoluteString else { return }
        model?.visited(tabId, url: url, title: webView.title ?? "", state: webView.interactionState as? Data)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        model?.update(tabId) { $0.error = nil }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        upgraded = []
        report()
        record(finished: true)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        ended(navigation)
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        ended(navigation)
        failed(error)
    }

    /// A secure attempt that failed or was stopped is over: the same link tapped again is tried securely again.
    private func ended(_ navigation: WKNavigation!) {
        if let upgrade, navigation === upgrade { upgraded = [] }
    }

    private func failed(_ error: Error) {
        let error = error as NSError
        // Not failures: a load replaced by another (-999), and one handed to something else (102).
        if error.code == NSURLErrorCancelled || (error.domain == "WebKitErrorDomain" && error.code == 102) { return }
        model?.update(tabId) { $0.error = error.localizedDescription }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let mainFrame = action.targetFrame?.isMainFrame == true
        if let url = action.request.url, let scheme = url.scheme?.lowercased(), mainFrame, scheme == "http" || scheme == "https" {
            requested = action.request
            // A tapped or redirected `http` page is asked for securely (cleartext is blocked); forms are left alone.
            if scheme == "http", action.request.httpMethod == "GET", upgraded.insert(url).inserted,
                var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            {
                parts.scheme = "https"
                if let secure = parts.url {
                    decisionHandler(.cancel)
                    upgrade = webView.load(URLRequest(url: secure))
                    return
                }
            }
        }
        guard let url = action.request.url, let scheme = url.scheme?.lowercased(),
            !["http", "https", "about", "blob", "data"].contains(scheme)
        else { return decisionHandler(.allow) }
        // `mailto:`, `tel:` and other apps' addresses go to the system, but only when the reader tapped them.
        if action.navigationType == .linkActivated { UIApplication.shared.open(url) }
        decisionHandler(.cancel)
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        // Something the web view can't show (a download, a calendar file) is the system browser's.
        guard response.isForMainFrame, !response.canShowMIMEType, let url = response.response.url else {
            return decisionHandler(.allow)
        }
        decisionHandler(.cancel)
        guard !askingDownload else { return }
        askingDownload = true
        // A page can start a download by itself, so the reader is asked before it leaves the app.
        let alert = UIAlertController(
            title: "Download this file?", message: "It opens in your system browser, from \(url.host ?? "this page").",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.askingDownload = false })
        alert.addAction(UIAlertAction(title: "Open", style: .default) { [weak self] _ in
            self?.askingDownload = false
            Browser.open(url)
        })
        present(alert) { [weak self] in self?.askingDownload = false }
    }

    // MARK: WKUIDelegate

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Another app's address (`mailto:` in a new window) is the system's, not a tab.
        if let url = action.request.url, let scheme = url.scheme?.lowercased(), !["", "http", "https", "about", "blob"].contains(scheme) {
            if action.navigationType == .linkActivated { UIApplication.shared.open(url) }
            return nil
        }
        return model?.openPopup(configuration)
    }

    func webViewDidClose(_ webView: WKWebView) {
        model?.closedByPage(tabId)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let alert = UIAlertController(title: frame.securityOrigin.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, otherwise: completionHandler)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(title: frame.securityOrigin.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert) { completionHandler(false) }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void
    ) {
        let alert = UIAlertController(title: frame.securityOrigin.host, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in completionHandler(alert?.textFields?.first?.text) })
        present(alert) { completionHandler(nil) }
    }

    private func present(_ alert: UIAlertController, otherwise: () -> Void) {
        var top = webView.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let top else { return otherwise() }
        top.present(alert, animated: true)
    }
}
