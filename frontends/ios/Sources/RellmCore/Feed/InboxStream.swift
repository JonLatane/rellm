import Foundation
import SwiftProtobuf

// The live inbox: one `StreamInbox` stream per signed-in account (see `inbox.proto`), as the web app's
// `Shared.InboxStreams`/`Shared.Inbox` hold it. A stream starts with a snapshot -- or, resuming from the last
// frame's `cursor` while the server still has what was missed, just those changes -- then sends one event per
// change and a bare frame (a heartbeat) about every 25 s. `InboxState` is the reduction (pure, ported from
// `Shared.Inbox`), `InboxStreamPolicy` the reconnect rules, `InboxStreamConnection` one connection.

/// One account's inbox as its stream last told it.
struct InboxState: Equatable, Sendable {
    /// Newest first: messages, tags, the account's own subscriptions. The admin queue (`fulfillmentSubscriptions`) is oldest
    /// first, as the server sends it.
    var inbox: Rellm_Inbox

    /// The most messages kept: the snapshot is one page (200) and events only add, so a long-open app is capped rather than
    /// growing for ever (older ones are still read on demand by the conversation pages). The web app's `maxMessages`.
    static let maxMessages = 1000

    init(_ snapshot: Rellm_Inbox) { inbox = snapshot }

    /// One change: the entity replaced where it is, added in its place if new, or removed when the event carries none (deleted,
    /// or no longer visible to the account). Applying an event twice, or one the snapshot already has, changes nothing.
    mutating func apply(_ event: Rellm_InboxEvent) {
        switch event.kind {
        case .message:
            inbox.messages = Self.upsert(
                inbox.messages, id: event.entityID, with: event.hasMessage ? event.message : nil, idOf: \.id,
                dateOf: { $0.createdAt.date })
            if inbox.messages.count > Self.maxMessages { inbox.messages = Array(inbox.messages.prefix(Self.maxMessages)) }
        case .tag:
            inbox.tags = Self.upsert(inbox.tags, id: event.entityID, with: event.hasTag ? event.tag : nil, idOf: \.postID, dateOf: { $0.createdAt.date })
        case .subscription:
            inbox.subscriptions = Self.upsert(
                inbox.subscriptions, id: event.entityID, with: event.hasSubscription ? event.subscription : nil, idOf: \.id,
                dateOf: { $0.createdAt.date })
        case .fulfillment:
            inbox.fulfillmentSubscriptions = Self.upsert(
                inbox.fulfillmentSubscriptions, id: event.entityID, with: event.hasFulfillmentSubscription ? event.fulfillmentSubscription : nil,
                idOf: \.id, dateOf: { $0.createdAt.date }, newestFirst: false)
        case .unspecified, .UNRECOGNIZED:
            break
        }
    }

    static func upsert<Item>(
        _ items: [Item], id: String, with replacement: Item?, idOf: (Item) -> String, dateOf: (Item) -> Date, newestFirst: Bool = true
    ) -> [Item] {
        guard let replacement else { return items.filter { idOf($0) != id } }
        if let index = items.firstIndex(where: { idOf($0) == id }) {
            var items = items
            items[index] = replacement
            return items
        }
        let date = dateOf(replacement)
        // After every item that belongs before it (newer, or -- oldest first -- older or the same age).
        let position = items.firstIndex { newestFirst ? dateOf($0) < date : dateOf($0) > date } ?? items.count
        var items = items
        items.insert(replacement, at: position)
        return items
    }
}

/// How one connection ended, for `InboxStreamPolicy`.
struct InboxStreamEnd: Sendable {
    /// Whether it delivered at least one frame.
    var delivered: Bool
    /// Why it ended; nil for a clean end (the server closed it, e.g. at a restart or when the token it was opened with expired).
    var error: Error?
}

/// The web app's reconnect rules (`Shared.InboxStreams`).
enum InboxStreamPolicy {
    enum Next: Equatable {
        /// Open another at once, resuming (a stream that got somewhere: a clean end, a lost network and an expired token are all
        /// just "open another").
        case reconnect
        /// Wait before trying again.
        case wait(TimeInterval)
        /// The server has no `StreamInbox` (an older one): don't try again; the inbox is read the old way.
        case unsupported
        /// The account's session is over: nothing to stream until it signs in again.
        case sessionEnded
    }

    /// 1 s, 2 s, 4 s ... up to 30 s for consecutive connections that delivered nothing.
    static func backoff(failures: Int) -> TimeInterval {
        min(30, pow(2, Double(max(0, failures - 1))))
    }

    /// What follows a connection's end. `failures` counts the consecutive ones that delivered nothing, this one included.
    static func next(after end: InboxStreamEnd, failures: Int) -> Next {
        if let error = end.error {
            if case AccountError.sessionEnded = error { return .sessionEnded }
            if case AccountError.unknownAccount = error { return .sessionEnded }
            if let rpc = error as? RPCError {
                if rpc.code == RPCError.unimplemented { return .unsupported }
                if rpc.isSessionEnded { return .sessionEnded }
                // Too many streams for the user (another device, or a stream not yet noticed as closed): a minute.
                if rpc.code == RPCError.resourceExhausted { return .wait(60) }
            }
            if case RellmClientError.httpStatus(let status) = error, [404, 405, 501].contains(status) { return .unsupported }
        }
        return end.delivered ? .reconnect : .wait(backoff(failures: failures))
    }
}

/// One connection of one account's stream.
struct InboxStreamConnection: Sendable {
    let accounts: AccountService
    let rpc: RellmRPC
    let accountId: String
    let endpoint: ServerEndpoint
    /// How long the stream may go quiet (the server sends a frame at least every 25 s): a dead connection is given up after it.
    var idleTimeout: TimeInterval = 75

    /// Opens a stream -- from `cursor` when there is a state to resume -- and hands each frame to `handle` until it ends.
    /// Opening it gets a fresh access token (refreshed and retried once if the server finds it expired).
    func run(resumeFrom cursor: Date?, handle: @Sendable (Rellm_InboxFrame) async -> Void) async -> InboxStreamEnd {
        let request: Rellm_StreamInboxRequest = {
            var request = Rellm_StreamInboxRequest()
            if let cursor { request.resumeFrom = Google_Protobuf_Timestamp(date: cursor) }
            return request
        }()
        let frames: AsyncThrowingStream<Rellm_InboxFrame, Error>
        do {
            frames = try await accounts.perform(as: accountId) { token in
                try await rpc.serverStream("StreamInbox", request, on: endpoint, accessToken: token, idleTimeout: idleTimeout)
            }
        } catch {
            return InboxStreamEnd(delivered: false, error: error)
        }
        var delivered = false
        do {
            for try await frame in frames {
                delivered = true
                await handle(frame)
            }
            return InboxStreamEnd(delivered: delivered, error: nil)
        } catch {
            // A token the server turned down while the stream ran (its trailers said so) isn't sent again by the next attempt.
            if let rpc = error as? RPCError, rpc.isInvalidAuthToken { await accounts.refreshAfterRejection(accountId) }
            return InboxStreamEnd(delivered: delivered, error: error)
        }
    }
}
