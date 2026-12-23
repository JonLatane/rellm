import Foundation

/// The in-app browser's tabs and history: everything about them that isn't a web view. The Android twin is
/// `core/.../browser/BrowserSession.kt`; keep the two in step.
public struct BrowserTab: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    /// The page it is on; nil for a tab nothing has been opened in yet.
    public var url: String?
    public var title: String
    /// The web view's own saved state (its back and forward lists), where the platform has one that can be kept.
    public var state: Data?

    public init(id: String = UUID().uuidString, url: String? = nil, title: String = "", state: Data? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.state = state
    }

    /// What the tab is called in the row at the top.
    public var label: String {
        if !title.isEmpty { return title }
        guard let url else { return "New Tab" }
        return URL(string: url)?.host ?? url
    }
}

/// A page some tab has been to.
public struct BrowserVisit: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let tabId: String
    public var url: String
    public var title: String
    public var visitedAt: Date

    public var label: String { title.isEmpty ? url : title }
}

public struct BrowserSession: Codable, Equatable, Sendable {
    /// The oldest visits are dropped past this many.
    public static let maxVisits = 500

    /// In the order shown; never empty.
    public private(set) var tabs: [BrowserTab]
    public private(set) var selectedId: String
    /// Oldest first.
    public private(set) var history: [BrowserVisit] = []

    public init() {
        let tab = BrowserTab()
        tabs = [tab]
        selectedId = tab.id
    }

    public var selected: BrowserTab { tabs.first { $0.id == selectedId } ?? tabs[0] }

    /// Newest first, for the History list.
    public var recentHistory: [BrowserVisit] { history.reversed() }

    public func isOpen(_ id: String) -> Bool { tabs.contains { $0.id == id } }

    /// A new tab at the end of the row, selected. An untouched empty tab that is selected is used instead of a second one.
    @discardableResult
    public mutating func open(url: String? = nil) -> String {
        if let index = tabs.firstIndex(where: { $0.id == selectedId }), tabs[index].url == nil, history.allSatisfy({ $0.tabId != selectedId }) {
            tabs[index].url = url
            return selectedId
        }
        let tab = BrowserTab(url: url)
        tabs.append(tab)
        selectedId = tab.id
        return tab.id
    }

    /// A tab for a page's new window: always a fresh one, so the page that opened it keeps its own.
    @discardableResult
    public mutating func openWindow() -> String {
        // (Its address until it loads one: it is a page of its own, so never reused as an empty tab.)
        let tab = BrowserTab(url: "about:blank")
        tabs.append(tab)
        selectedId = tab.id
        return tab.id
    }

    public mutating func select(_ id: String) {
        if isOpen(id) { selectedId = id }
    }

    /// Closes a tab, selecting its neighbor (the one to the right, else the left); closing the last one leaves an empty tab. Its
    /// history goes with it unless closed tabs' history is kept.
    public mutating func close(_ id: String, keepsHistory: Bool) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty { tabs = [BrowserTab()] }
        if selectedId == id { selectedId = tabs[min(index, tabs.count - 1)].id }
        if !keepsHistory { history.removeAll { $0.tabId == id } }
    }

    /// Moves a tab to where `target` is (dragged onto it).
    public mutating func move(_ id: String, onto target: String) {
        guard id != target, let from = tabs.firstIndex(where: { $0.id == id }),
            let to = tabs.firstIndex(where: { $0.id == target })
        else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: to)
    }

    /// Moves a tab `by` places along the row (the menu's Move Left / Move Right).
    public mutating func move(_ id: String, by offset: Int) {
        guard let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        let to = min(max(from + offset, 0), tabs.count - 1)
        guard to != from else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: to)
    }

    /// The tab's web view is on `url` now. Only web pages are remembered; staying on a page (a reload, a title arriving late)
    /// updates its visit rather than adding one.
    public mutating func visit(tab id: String, url: String, title: String, at date: Date = Date()) {
        guard BrowserAddress.isWeb(url), let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let samePage = tabs[index].url == url
        tabs[index].url = url
        tabs[index].title = title
        if let last = history.lastIndex(where: { $0.tabId == id }), history[last].url == url {
            if !title.isEmpty || !samePage { history[last].title = title }
            return
        }
        history.append(BrowserVisit(id: UUID().uuidString, tabId: id, url: url, title: title, visitedAt: date))
        if history.count > Self.maxVisits { history.removeFirst(history.count - Self.maxVisits) }
    }

    public mutating func saveState(tab id: String, _ state: Data?) {
        if let index = tabs.firstIndex(where: { $0.id == id }) { tabs[index].state = state }
    }

    /// Closed tabs' history is no longer wanted (the setting was switched off).
    public mutating func forgetClosedHistory() {
        // (A copy first: `isOpen` inside `removeAll` would read `self` while `history` is being changed.)
        let open = Set(tabs.map(\.id))
        history.removeAll { !open.contains($0.tabId) }
    }

    public mutating func clearHistory() { history.removeAll() }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    /// A saved session, or a fresh one when there is none or it can't be read.
    public static func decode(_ data: Data?) -> BrowserSession {
        guard let data, var session = try? JSONDecoder().decode(BrowserSession.self, from: data), !session.tabs.isEmpty
        else { return BrowserSession() }
        if !session.isOpen(session.selectedId) { session.selectedId = session.tabs[0].id }
        return session
    }
}

/// What the address field makes of what was typed.
public enum BrowserAddress {
    public static func isWeb(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://")
    }

    /// The address to load for `input`: itself if it is a web address, `https://` added to what looks like a host (with or without
    /// a path), else a search. Nil for blank input. Nothing typed ever becomes a `javascript:`, `file:` or `data:` address.
    public static func url(for input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if isWeb(text), URL(string: text)?.host != nil { return text }
        if looksLikeHost(text) { return "https://\(text)" }
        return search(text)
    }

    static func search(_ query: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return "https://duckduckgo.com/?q=" + (query.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
    }

    private static func looksLikeHost(_ text: String) -> Bool {
        if text.contains(where: \.isWhitespace) || text.contains("://") || text.contains("@") { return false }
        let authority = text.prefix { !"/?#".contains($0) }
        let parts = authority.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, let host = parts.first, !host.isEmpty else { return false }
        if parts.count == 2, UInt16(parts[1]) == nil { return false }
        if host.lowercased() == "localhost" { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } })
        else { return false }
        // "3.14" is a number; an IPv4 address has four parts.
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) { return labels.count == 4 }
        return true
    }
}
