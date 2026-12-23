import Foundation

/// The overlays laid over the app that outlive a trip to a page opened from them (the Events calendar's event cards): one tapped
/// through is *covered* -- kept, but hidden and out of the way -- until the reader comes back to where it was. The newest is last.
public struct PageOverlays<Item: Identifiable> {
    public enum Cover: Equatable {
        /// Tapped through, and the page hasn't been pushed yet.
        case leaving
        /// Under a page: it returns when `tab`'s stack is `depth` pages deep again.
        case page(tab: String, depth: Int)
    }

    public struct Entry: Identifiable {
        public let item: Item
        public fileprivate(set) var cover: Cover?
        public var id: Item.ID { item.id }
        public var isCovered: Bool { cover != nil }
    }

    public private(set) var entries: [Entry] = []

    public init() {}

    /// Whether any overlay is in front of the pages.
    public var isShowing: Bool { entries.contains { !$0.isCovered } }

    /// Opens `item` over whatever is there. The covered ones stay to be come back to.
    public mutating func open(_ item: Item) {
        removeShown()
        entries.append(Entry(item: item, cover: nil))
    }

    public mutating func close(_ id: Item.ID) {
        entries.removeAll { $0.id == id }
    }

    /// Something in overlay `id` leads to a page: it gets out of the way.
    public mutating func leave(_ id: Item.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].cover == nil else { return }
        entries[index].cover = .leaving
    }

    /// The page it leads to is about to be pushed onto `tab`'s stack, now `depth` pages deep.
    public mutating func pushing(tab: String, depth: Int) {
        for index in entries.indices where entries[index].cover == .leaving {
            entries[index].cover = .page(tab: tab, depth: depth)
        }
    }

    /// There was no page to push after all (it is already the one underneath): the overlay comes straight back.
    public mutating func stayed() {
        for index in entries.indices where entries[index].cover == .leaving { entries[index].cover = nil }
    }

    /// `tab`'s stack is now `depth` pages deep: an overlay opened at that depth returns, and one opened deeper is gone with its page.
    public mutating func changed(tab: String, depth: Int) {
        entries.removeAll { entry in
            if case .page(tab, let opened)? = entry.cover { return depth < opened }
            return false
        }
        for index in entries.indices where entries[index].cover == .page(tab: tab, depth: depth) {
            entries[index].cover = nil
        }
    }

    /// `tab` went back to its first page to show it (a link to it): nothing returns over it.
    public mutating func reset(tab: String) {
        entries.removeAll { entry in
            if case .page(tab, _)? = entry.cover { return true }
            return false
        }
    }

    /// Dismisses what is in front of the pages, keeping what waits under one.
    public mutating func removeShown() {
        entries.removeAll { !$0.isCovered }
    }
}
