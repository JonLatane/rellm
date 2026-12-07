import Combine
import UIKit
import WebKit

/// Where the native navigation bar sits, in points from the screen's bottom and right edges. The page learns it
/// as CSS custom properties on `<html>` (see `frontends/elm-spa/public/style/shared/native_app.css`), which is how
/// its bottom padding and the Accounts panel know to stay clear of / come out of the bar.
struct NativeLayout: Equatable {
    /// The bar's whole height from the bottom of the screen: the page leaves this much room at its end.
    var bottom: CGFloat = 96
    /// Where the Accounts panel's bottom edge goes: the top of the Login/Profiles button.
    var panelBottom: CGFloat = 96
    /// Where its right edge goes: the button's right edge.
    var panelRight: CGFloat = 12

    /// JavaScript that sets the properties on the current document.
    var script: String {
        func px(_ value: CGFloat) -> Int { Int(max(value, 0).rounded()) }
        return """
            (function () {
              var s = document.documentElement.style;
              s.setProperty('--rellm-native-bottom', '\(px(bottom))px');
              s.setProperty('--rellm-native-panel-bottom', '\(px(panelBottom))px');
              s.setProperty('--rellm-native-panel-right', '\(px(panelRight))px');
            })();
            """
    }
}

/// One tab's side of the conversation with its page: what the page says about its Accounts panel (open? anyone
/// signed in?), and the native bar's presses and layout going the other way.
///
/// The page and the app agree on a small contract (documented in `native_app.css`): the `rellm-ios-app` /
/// `rellm-native-nav` classes, the `data-rellm-*` attributes the web app puts on its accounts menu, and the custom
/// properties above. Everything else about the page is left alone.
@MainActor
final class PageShell: ObservableObject {
    /// The page's Accounts panel is open.
    @Published private(set) var accountsOpen = false
    /// Someone is signed in (the Login button then reads "Profiles").
    @Published private(set) var signedIn = false
    /// The page has the Accounts button the native one presses. Assumed until the page says otherwise: a server
    /// running an older web app than this one has none (and keeps its own top navigation, so nothing is lost).
    @Published private(set) var supported = true

    private weak var webView: WKWebView?
    private var layout = NativeLayout()
    /// This tab is the one on screen. The others are loaded but hidden, and tell their page so (it then lets go of
    /// its inbox connection instead of every preloaded tab holding one).
    private(set) var active = true

    func attach(_ webView: WKWebView) {
        self.webView = webView
        runLayoutScript()
    }

    /// Tells the page where the bar is (only when that changed).
    func apply(_ newLayout: NativeLayout) {
        guard newLayout != layout else { return }
        layout = newLayout
        runLayoutScript()
    }

    /// A new document has replaced the old one: its `<html>` has none of the properties yet, and it starts out with
    /// whatever the tab was when the web view was made (inactive, for a tab preloaded off screen -- even if it has been
    /// selected since). It gets the current state either way.
    func reapplyDocumentState() {
        runLayoutScript()
        runActiveScript()
    }

    /// Whether this tab is the one on screen. Leaving a tab also drops the keyboard the page may be holding (it
    /// is covered, not gone, so its focused field would otherwise keep the keyboard up).
    func setActive(_ newValue: Bool) {
        guard newValue != active else { return }
        active = newValue
        runActiveScript()
    }

    /// Presses the page's own Login/Accounts button, which opens and closes the panel.
    func toggleAccounts() {
        webView?.evaluateJavaScript("window.rellmNative && window.rellmNative.toggleAccounts()", completionHandler: nil)
    }

    /// Asks the page to close its Accounts panel if it is open (when the person moves to another tab). The page
    /// knows better than the last message from it, which may not have arrived yet.
    func closeAccounts() {
        webView?.evaluateJavaScript("window.rellmNative && window.rellmNative.closeAccounts()", completionHandler: nil)
    }

    private func runLayoutScript() {
        webView?.evaluateJavaScript(layout.script, completionHandler: nil)
    }

    private func runActiveScript() {
        webView?.evaluateJavaScript(
            "window.rellmNative && window.rellmNative.setActive(\(active ? "true" : "false"))", completionHandler: nil)
    }

    /// A message from the page's injected script: `{ supported, accountsOpen, signedIn }`. Only the tab's own main
    /// frame is believed -- a popup (a Mastodon or Bluesky sign-in) shares the script and the handler.
    func receive(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.webView === webView,
            let body = message.body as? [String: Any],
            let supported = body["supported"] as? Bool,
            let open = body["accountsOpen"] as? Bool, let signedIn = body["signedIn"] as? Bool
        else { return }
        if self.supported != supported { self.supported = supported }
        if accountsOpen != open { accountsOpen = open }
        if self.signedIn != signedIn { self.signedIn = signedIn }
    }
}

/// Hands the page's messages to its `PageShell` without the web view's content controller keeping the shell
/// alive (or the other way round).
@MainActor
final class ShellMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var shell: PageShell?

    init(shell: PageShell) { self.shell = shell }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        shell?.receive(message)
    }
}

enum NativeShell {
    /// Name of the script message handler the injected script posts to.
    static let messageName = "rellmNative"

    /// Runs before the page's own scripts. Lets the web app know it is inside the native shell (a `rellm-ios-app`
    /// class on `<html>`, and `window.rellmNative`), so it can adapt without sniffing the `User-Agent`; reports the
    /// Accounts panel's state to the app; and lets the app press its button.
    ///
    /// `rellm-native-nav` -- the class `native_app.css` keys on to hide the web app's own top navigation -- is
    /// added only while the page really has the Accounts button the native bar presses, so a server running an
    /// older web app (or the page before it has rendered) keeps its navigation. (`rellm-ios-app` alone says no
    /// more than the earlier builds' shell did, which had no bar of its own.)
    ///
    /// - Parameter active: whether the tab starts out as the one on screen.
    static func script(active: Bool) -> String {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
        let escaped = version.filter { $0.isNumber || $0 == "." || $0.isLetter || $0 == "-" }
        return """
            (function () {
              var root = document.documentElement;
              root.classList.add('rellm-ios-app');

              var bridge = window.webkit && window.webkit.messageHandlers
                && window.webkit.messageHandlers.\(messageName);
              var inactive = \(active ? "false" : "true");
              function menu() { return document.querySelector('.accounts-menu'); }
              function attr(name) {
                var m = menu();
                return !!m && m.getAttribute(name) === 'true';
              }
              // Presses the web app's own (hidden) Login button. `wantOpen` undefined toggles.
              function press(wantOpen) {
                var toggle = document.querySelector('[data-rellm-accounts-toggle]');
                if (!toggle) { return; }
                if (wantOpen === undefined || attr('data-rellm-accounts-open') !== wantOpen) { toggle.click(); }
              }
              window.rellmNative = Object.freeze({
                platform: 'ios',
                appVersion: '\(escaped)',
                get inactive() { return inactive; },
                toggleAccounts: function () { press(); },
                closeAccounts: function () { press(false); },
                // The tab went on or off screen. A hidden page drops its keyboard and (see rellm-inbox-stream.js)
                // its inbox connection.
                setActive: function (active) {
                  inactive = !active;
                  if (inactive && document.activeElement && document.activeElement.blur) {
                    document.activeElement.blur();
                  }
                  document.dispatchEvent(new Event('rellm-native-active'));
                }
              });

              // Tell the app when the panel opens or closes, when someone signs in or out, and whether the page has
              // the button at all; and switch the page's native-navigation styles on and off to match.
              var last = '';
              function sync() {
                if (!menu()) { return; } // nothing to say until the app has rendered
                var state = {
                  supported: !!document.querySelector('[data-rellm-accounts-toggle]'),
                  accountsOpen: attr('data-rellm-accounts-open'),
                  signedIn: attr('data-rellm-signed-in')
                };
                root.classList.toggle('rellm-native-nav', state.supported);
                root.classList.toggle('rellm-native-mismatch', attr('data-rellm-host-mismatch'));
                var json = JSON.stringify(state);
                if (json === last) { return; }
                last = json;
                if (bridge) { bridge.postMessage(state); }
              }
              var attributes = ['data-rellm-accounts-open', 'data-rellm-signed-in', 'data-rellm-host-mismatch'];
              function watch() {
                var m = menu();
                if (!m) { return false; }
                new MutationObserver(sync).observe(m, { attributes: true, attributeFilter: attributes });
                sync();
                return true;
              }
              if (!watch()) {
                // The menu doesn't exist until the app has rendered; look for it only until it does.
                var finder = new MutationObserver(function () { if (watch()) { finder.disconnect(); } });
                finder.observe(root, { childList: true, subtree: true });
              }
              // A safety net for the menu being replaced wholesale.
              setInterval(sync, 2000);
            })();
            """
    }
}
