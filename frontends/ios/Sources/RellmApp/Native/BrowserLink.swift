import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

/// "Open in Browser": hands the address straight to the system browser. A plain `Link` goes through the app's `\.openURL` handler,
/// which opens the address of a post, event or profile of one of the reader's servers *inside the app* -- so on a page that is
/// already that post, the button pushed a second copy of it instead of leaving.
enum Browser {
    static func open(_ url: URL) {
        #if canImport(UIKit)
            UIApplication.shared.open(url)
        #elseif canImport(AppKit)
            NSWorkspace.shared.open(url)
        #endif
    }
}

/// A button that opens `url` in the browser (never in the app), with the Safari glyph by default.
struct BrowserLink<Label: View>: View {
    let url: URL
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button {
            // (Not while a tab swipe is under the finger: the same rule as every link.)
            guard !TabSwipeGuard.swallowsTap else { return }
            Browser.open(url)
        } label: {
            label()
        }
    }
}

extension BrowserLink where Label == SwiftUI.Label<Text, Image> {
    init(_ title: String, url: URL) {
        self.init(url: url) { SwiftUI.Label(title, systemImage: "safari") }
    }
}
