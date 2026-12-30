import Foundation

/// The app's one playback queue, audio and video together, as the Elm app's (`Shared.AudioPlayerPanel`) and Android's `PlaybackQueue.kt`.
/// Each item is in it once. Starting something makes it the current entry and puts what was queued after it; the players only play
/// whichever entry is current. Pure: `PlaybackCenter` does what it says.
struct PlaybackQueue: Equatable, Sendable {
    struct Entry: Equatable, Identifiable, Sendable {
        var item: MediaItem
        /// The account the item was listed with (one account's My Media): it is played with that account's tokens. Nil: the server's
        /// active account.
        var accountId: String?

        var id: String { item.id }
    }

    enum Placement: Sendable { case next, last }

    private(set) var entries: [Entry] = []
    private(set) var currentId: String?

    var currentIndex: Int? { currentId.flatMap { id in entries.firstIndex { $0.id == id } } }
    var current: Entry? { currentIndex.map { entries[$0] } }
    var next: Entry? { currentIndex.flatMap { $0 + 1 < entries.count ? entries[$0 + 1] : nil } }
    var previous: Entry? { currentIndex.flatMap { $0 > 0 ? entries[$0 - 1] : nil } }

    /// Audio, or a video that isn't a silent loop, with a file to play.
    static func accepts(_ item: MediaItem) -> Bool {
        (item.kind == .audio || (item.kind == .video && !item.isLoopingClip)) && item.fileURL != nil
    }

    /// `entry` becomes current; `following` (the rest of the list it was chosen from) and then the existing queue come after it, each
    /// item once.
    mutating func playNow(_ entry: Entry, following: [Entry] = []) {
        guard Self.accepts(entry.item) else { return }
        var seen = Set<String>()
        entries = (([entry] + following.filter { Self.accepts($0.item) }).map(bound) + entries).filter { seen.insert($0.id).inserted }
        currentId = entry.id
    }

    /// A copy from a list of everyone's media takes the account it is already queued with, so meeting it again there never undoes that.
    private func bound(_ entry: Entry) -> Entry {
        guard entry.accountId == nil, let queued = entries.first(where: { $0.id == entry.id }) else { return entry }
        return Entry(item: entry.item, accountId: queued.accountId)
    }

    /// Queues `entry` right after the current one, or at the end (moving it if it was already queued). True when nothing was current,
    /// so it became current instead and should start.
    @discardableResult
    mutating func enqueue(_ entry: Entry, _ placement: Placement) -> Bool {
        guard Self.accepts(entry.item), entry.id != currentId else { return false }
        guard current != nil else { playNow(entry); return true }
        let entry = bound(entry)
        entries.removeAll { $0.id == entry.id }
        switch placement {
        case .last: entries.append(entry)
        case .next: entries.insert(entry, at: currentIndex.map { $0 + 1 } ?? entries.count)
        }
        return false
    }

    /// Makes an entry already in the queue current. False if it isn't in it.
    mutating func select(_ id: String) -> Bool {
        guard entries.contains(where: { $0.id == id }) else { return false }
        currentId = id
        return true
    }

    /// As SwiftUI's `onMove` says it: the entries at `offsets` go before the one at `destination` (counted before the move).
    mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let valid = offsets.filter { entries.indices.contains($0) }
        let moved = valid.map { entries[$0] }
        let target = min(max(destination, 0), entries.count) - valid.filter { $0 < destination }.count
        for index in valid.sorted(by: >) { entries.remove(at: index) }
        entries.insert(contentsOf: moved, at: target)
    }

    /// Moves one entry `offset` places down (up when negative), as far as there is room.
    mutating func move(_ id: String, by offset: Int) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: min(max(index + offset, 0), entries.count))
    }

    /// Takes an entry out. Taking out the current one makes the one after it current (else the one before); true says that happened,
    /// so what is playing has to change.
    @discardableResult
    mutating func remove(_ id: String) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        entries.remove(at: index)
        guard id == currentId else { return false }
        currentId = entries.isEmpty ? nil : entries[min(index, entries.count - 1)].id
        return true
    }

    /// The reader closed the video that was current. Only audio has a bar to wait in, so the nearest track (after it, else before it)
    /// becomes current, to be played from there; with no track there is nothing left that shows the queue, and it empties.
    mutating func closeVideo(_ id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }), id == currentId else { return }
        let track = entries[(index + 1)...].first { $0.item.kind == .audio } ?? entries[..<index].last { $0.item.kind == .audio }
        entries.remove(at: index)
        currentId = track?.id
        if track == nil { entries = [] }
    }

    /// Takes out everything but what is playing.
    mutating func clearOthers() { entries.removeAll { $0.id != currentId } }

    /// An item was edited: the queue shows it as it is now.
    mutating func update(_ item: MediaItem) {
        for index in entries.indices where entries[index].id == item.id { entries[index].item = item }
    }
}
