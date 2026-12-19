import SwiftUI

/// Back, for the iPhone Duo's control strip. Pages pushed over a tab draw their own bar (`PushedTopBar`); in a layout with the
/// strip the back button is the strip's -- a round button at the top of the column, like the Claude and GitHub apps have on the
/// Duo -- and the bar keeps the tab's icon at its left, as the tab's first page does.
///
/// Each page pushed over a tab registers here while it is on screen (`PushedTopBar`: on appearing, off disappearing), with the
/// `dismiss` of the page it is in. The strip's button is shown while the selected tab has any and goes back with the newest, so
/// it works through however many levels were pushed (a profile, a post in it, a profile from that post...): going back shows the
/// page below, which registers again, and the button stays until the tab's first page is back.
///
/// Held in plain `@State` by `MainTabs` (not observed there: pushing or popping must not rebuild every page); the views that
/// read it observe it themselves.
final class StripBack: ObservableObject {
    private struct Entry {
        let id: UUID
        let dismiss: () -> Void
    }

    /// The strip is drawing the back button (so a pushed page's bar leaves its own out, and keeps the tab's icon instead).
    @Published var inStrip = false
    @Published private var entries: [String: [Entry]] = [:]

    func canGoBack(tab: String) -> Bool { !(entries[tab] ?? []).isEmpty }

    func register(tab: String, id: UUID, dismiss: @escaping () -> Void) {
        var list = entries[tab] ?? []
        list.removeAll { $0.id == id }
        list.append(Entry(id: id, dismiss: dismiss))
        entries[tab] = list
    }

    func unregister(tab: String, id: UUID) {
        guard var list = entries[tab] else { return }
        list.removeAll { $0.id == id }
        entries[tab] = list.isEmpty ? nil : list
    }

    /// Goes back one page in `tab`: the newest registered page's own `dismiss`.
    func goBack(tab: String) { entries[tab]?.last?.dismiss() }
}

private struct StripBackKey: EnvironmentKey { static let defaultValue = StripBack() }
private struct StripTabItemKey: EnvironmentKey { static let defaultValue: AppTabItem? = nil }

extension EnvironmentValues {
    /// The strip's back state (`StripBack`); an unconnected one outside the app's tabs, where `inStrip` is never set.
    var stripBack: StripBack {
        get { self[StripBackKey.self] }
        set { self[StripBackKey.self] = newValue }
    }

    /// The tab the views below are in, for registering with `StripBack` and for the icon a pushed page's bar shows.
    var stripTabItem: AppTabItem? {
        get { self[StripTabItemKey.self] }
        set { self[StripTabItemKey.self] = newValue }
    }
}
