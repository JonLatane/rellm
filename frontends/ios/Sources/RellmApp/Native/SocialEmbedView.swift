import SwiftUI
import UIKit
import WebKit

/// A post on Facebook, Instagram, LinkedIn, Pinterest, TikTok, X or YouTube, shown as the web app does: the network's own embed
/// page in a sandboxed `<iframe>` inside a bordered, rounded box (`SocialMediaEmbed.Common.frame`), with a spinner until the post has loaded and a
/// "View post on ..." link under it that is always there (the site may be blocked, the post gone, the frame refused). The page frames the embed in a small document of its own, so the embeds that report their height (Instagram's
/// `MEASURE`, X's `twttr.private.resize`) can resize the box through a `message` listener, as `index.html` does.
struct SocialEmbedView: View {
    let embed: SocialEmbed
    @EnvironmentObject private var session: NativeSession
    @Environment(\.appTheme) private var theme
    @State private var reported: CGFloat?
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            framed
            // Always there: the wrapper page finishing doesn't mean the network drew the post (it may refuse to be framed, or answer
            // with an error page inside it), so the way to the original never depends on the embed having worked.
            Link(destination: embed.link) {
                Text(embed.linkText).font(.footnote).foregroundStyle(theme.anchor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var framed: some View {
        let frameHeight = max(60, min(reported ?? CGFloat(embed.height), 2400))
        return ZStack {
            EmbedWebView(embed: embed, origin: session.mainHost, height: $reported, loaded: $loaded)
                .opacity(loaded ? 1 : 0.01)
            if !loaded { placeholder }
        }
        .frame(maxWidth: CGFloat(embed.maxWidth))
        .modifier(EmbedSize(ratio: embed.ratio, height: frameHeight))
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.3)))
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.smooth, value: frameHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(embed.title)
    }

    /// Under the post until it has loaded (the "View post on ..." link under the box is the permanent one).
    private var placeholder: some View {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A video keeps its shape at any width; a post is as tall as its embed says.
private struct EmbedSize: ViewModifier {
    let ratio: (width: Double, height: Double)?
    let height: CGFloat

    func body(content: Content) -> some View {
        if let ratio {
            content.aspectRatio(CGFloat(ratio.width / ratio.height), contentMode: .fit)
        } else {
            content.frame(height: height)
        }
    }
}

private struct EmbedWebView: UIViewRepresentable {
    let embed: SocialEmbed
    /// The app's own server: the page the embed believes it is on.
    let origin: String
    @Binding var height: CGFloat?
    @Binding var loaded: Bool
    /// As any link in a post: in the app, the in-app browser or the system's.
    @Environment(\.openURL) var openURL

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Nothing the embed sets outlives it: no cookies or storage shared between posts or with the app.
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.add(WeakScriptHandler(context.coordinator), name: "embedHeight")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        // The page scrolls, not the embed: a drag on it must reach the list (and the tab swipe) as on any other card.
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        context.coordinator.load(embed, origin: origin, in: view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.loadedEmbed != embed { context.coordinator.load(embed, origin: origin, in: view) }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "embedHeight")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: EmbedWebView
        var loadedEmbed: SocialEmbed?
        private var allowsFirstLoad = true

        init(_ parent: EmbedWebView) { self.parent = parent }

        func load(_ embed: SocialEmbed, origin: String, in view: WKWebView) {
            loadedEmbed = embed
            allowsFirstLoad = true
            DispatchQueue.main.async { [weak self] in self?.parent.loaded = false }
            view.loadHTMLString(Self.document(for: embed), baseURL: URL(string: "https://\(origin)/"))
        }

        /// What the web app's `Common.frame` builds, plus the `message` listener that `index.html` has for the resizing embeds.
        static func document(for embed: SocialEmbed) -> String {
            let allow: String
            switch embed.network {
            case .youtube: allow = "accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
            case .instagram: allow = "encrypted-media; fullscreen; picture-in-picture"
            case .facebook: allow = "autoplay; clipboard-write; encrypted-media; picture-in-picture; web-share"
            case .tiktok: allow = "autoplay; encrypted-media; fullscreen; picture-in-picture"
            case .linkedin: allow = "fullscreen; picture-in-picture"
            case .x, .pinterest: allow = "fullscreen"
            }
            let fixed = embed.ratio == nil ? "height:\(Int(embed.height))px;" : "height:100%;"
            return """
                <!doctype html><html><head><meta charset="utf-8">
                <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
                <style>html,body{margin:0;padding:0;height:100%;background:transparent;overflow:hidden}
                iframe{display:block;width:100%;border:0;\(fixed)}</style></head><body>
                <iframe id="f" src="\(escape(embed.src.absoluteString))" title="\(escape(embed.title))" frameborder="0"
                  referrerpolicy="strict-origin-when-cross-origin"
                  sandbox="allow-scripts allow-same-origin allow-popups allow-popups-to-escape-sandbox allow-presentation allow-forms"
                  allow="\(allow)" allowfullscreen></iframe>
                <script>
                window.addEventListener('message', function (event) {
                  var data = event.data;
                  if (typeof data === 'string') { try { data = JSON.parse(data); } catch (e) { return; } }
                  if (!data || typeof data !== 'object') return;
                  var height = null;
                  if (data.type === 'MEASURE' && data.details) { height = data.details.height; }
                  else if (data['twttr.embed'] && data['twttr.embed'].method === 'twttr.private.resize') {
                    var params = data['twttr.embed'].params; height = params && params[0] && params[0].height;
                  }
                  if (typeof height !== 'number' || !isFinite(height) || height <= 0) return;
                  var frame = document.getElementById('f');
                  if (frame.contentWindow !== event.source) return;
                  height = Math.ceil(height);
                  \(embed.ratio == nil ? "frame.style.height = height + 'px';" : "")
                  window.webkit.messageHandlers.embedHeight.postMessage(height);
                });
                </script></body></html>
                """
        }

        private static func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "embedHeight", let value = message.body as? Double, value.isFinite, value > 0 else { return }
            DispatchQueue.main.async { [weak self] in self?.parent.height = CGFloat(value) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // The wrapper document has loaded; the network's page inside it shows when it is ready, over the placeholder.
            DispatchQueue.main.async { [weak self] in self?.parent.loaded = true }
        }

        /// Only the wrapper document loads in the web view itself; a link the embed sends the whole page to opens in the browser.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.targetFrame?.isMainFrame ?? true {
                if allowsFirstLoad {
                    allowsFirstLoad = false
                    decisionHandler(.allow)
                } else {
                    open(action.request.url)
                    decisionHandler(.cancel)
                }
            } else {
                decisionHandler(.allow)
            }
        }

        /// `target="_blank"` / `window.open` from inside the embed: the browser, not a second web view.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            open(action.request.url)
            return nil
        }

        private func open(_ url: URL?) {
            guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
            parent.openURL(url)
        }
    }
}

/// `WKUserContentController` retains its handlers; this keeps the web view from retaining its own coordinator in a cycle.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// Under a post's content: the embed its link (or, for Bluesky, its text) asks for -- nothing when the reader switched that
/// network's embeds off in Settings, or when the post has none.
struct PostEmbedSlot: View {
    let post: FeedPost
    @EnvironmentObject private var session: NativeSession

    var body: some View { Inner(post: post, preferences: session.preferences) }

    private struct Inner: View {
        let post: FeedPost
        @ObservedObject var preferences: UserPreferences

        var body: some View {
            if let embed = post.socialEmbed(disabled: preferences.disabledEmbeds) { SocialEmbedView(embed: embed) }
        }
    }
}
