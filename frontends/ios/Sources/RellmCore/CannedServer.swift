// A made-up world, answered inside the app, for the UI tests (`-RellmCannedServer 1`, `UITests/CannedUITests.swift`). Debug builds
// only: nothing here is compiled into a release build.
//
// While it is installed every request `URLSessionTransport` and `URLSession.shared` would send is answered here -- Rellm's
// gRPC-Web calls, Mastodon's and Bluesky's REST calls, pictures -- and nothing reaches the network: the hosts end in `.invalid`,
// which never resolves. Writes are answered as if they had worked and forgotten. Videos and sounds are served from this process
// too (`CannedMediaServer`), since a media player loads them by itself.

#if DEBUG
import Foundation
import SwiftProtobuf
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Network)
import Network
#endif

final class CannedServer: @unchecked Sendable {
    static let host = "canned.rellm.invalid"
    /// A second Rellm server, which the first recommends and where the reader has a linked profile.
    static let otherHost = "oak.rellm.invalid"
    static let mastodonHost = "mastodon.rellm.invalid"
    static let mediaPort: UInt16 = 48917
    static let mediaOrigin = "http://127.0.0.1:\(mediaPort)"

    /// The one in use, if any. Set once, before anything is requested.
    nonisolated(unsafe) static var active: CannedServer?

    /// Whether the signed-in account has a changed policy to accept.
    let pendingPolicy: Bool
    /// Whether the signed-in account is an admin.
    let isAdmin: Bool
    let now: Date

    private let lock = NSLock()
    private var recorded: [String] = []
    private var policyAccepted = false

    init(pendingPolicy: Bool = false, isAdmin: Bool = true, now: Date = Date()) {
        self.pendingPolicy = pendingPolicy
        self.isAdmin = isAdmin
        self.now = now
    }

    /// Every RPC name and REST path asked for, in order.
    var requests: [String] { lock.withLock { recorded } }

    /// Puts this server in front of the network.
    func install() {
        Self.active = self
        _ = URLProtocol.registerClass(CannedURLProtocol.self)
        CannedMediaServer.start()
    }

    static func uninstall() {
        active = nil
        URLProtocol.unregisterClass(CannedURLProtocol.self)
    }

    /// The signed-in accounts the reader starts with.
    func accountStore() -> InMemorySecretStore {
        var book = AccountBook()
        book.extraServers = [Self.otherHost]
        book.autoAddedServers = []
        book.rellm = [
            RellmAccount(host: Self.host, userId: "u1", username: "casey", displayName: "Casey Canned", avatarMediaId: "avatar", refreshToken: "canned-refresh"),
            RellmAccount(host: Self.otherHost, userId: "o1", username: "casey", displayName: "Casey Canned", refreshToken: "canned-refresh"),
        ]
        book.mastodon = [
            MastodonAccount(instanceHost: Self.mastodonHost, accountId: "m1", username: "casey", displayName: "Casey Canned", accessToken: "canned", clientId: "canned")
        ]
        book.bluesky = [
            BlueskyAccount(did: "did:plc:cannedcasey", handle: "casey.bsky.social", displayName: "Casey Canned", pdsHost: "bsky.social", accessJwt: "canned", refreshJwt: "canned")
        ]
        book.importedDefaults = ["server:\(Self.otherHost)", "mastodon:\(Self.mastodonHost)"]
        return InMemorySecretStore(try? JSONEncoder().encode(book))
    }

    // MARK: Routing

    func respond(to request: URLRequest) -> (Data, HTTPURLResponse) {
        guard let url = request.url else { return (Data(), Self.response(URL(string: "https://\(Self.host)")!, 404, "text/plain")) }
        let path = url.path
        if path.hasPrefix("/rellm.Rellm/") {
            let method = url.lastPathComponent
            record(method)
            let body = request.httpBody ?? Data()
            let message = body.count >= 5 ? Data(body.dropFirst(5)) : Data()
            let answer = (try? rpc(method, message, host: url.host ?? Self.host)) ?? nil
            var bytes = Data()
            var headers = ["Content-Type": "application/grpc-web+proto"]
            if let answer {
                bytes = Self.frame(answer) + Self.frame(Data("grpc-status: 0\r\n".utf8), flag: 0x80)
            } else {
                headers["grpc-status"] = "12"
                headers["grpc-message"] = "unimplemented"
            }
            return (bytes, HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        }
        record(path)
        if let json = rest(url) {
            let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
            return (data, Self.response(url, 200, "application/json"))
        }
        if path.hasPrefix("/media/") || path.hasPrefix("/images/") {
            return (CannedMedia.image, Self.response(url, 200, "image/png"))
        }
        return (Data(), Self.response(url, 404, "text/plain"))
    }

    /// `StreamInbox`: one snapshot, then a stream that stays open and quiet.
    func stream(_ request: URLRequest) -> (HTTPURLResponse, AsyncThrowingStream<[UInt8], Error>) {
        let url = request.url ?? URL(string: "https://\(Self.host)")!
        record(url.lastPathComponent)
        var frame = Rellm_InboxFrame()
        frame.cursor = stamp(0)
        frame.snapshot = inbox()
        let bytes = [UInt8](Self.frame((try? frame.serializedData()) ?? Data()))
        let body = AsyncThrowingStream<[UInt8], Error> { continuation in
            continuation.yield(bytes)
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/grpc-web+proto"])!
        return (response, body)
    }

    private func record(_ name: String) { lock.withLock { recorded.append(name) } }

    private static func response(_ url: URL, _ status: Int, _ type: String) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])!
    }

    private static func frame(_ payload: Data, flag: UInt8 = 0) -> Data {
        let n = UInt32(payload.count)
        var data = Data([flag, UInt8(truncatingIfNeeded: n >> 24), UInt8(truncatingIfNeeded: n >> 16), UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)])
        data.append(payload)
        return data
    }

    // MARK: Time

    func date(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }
    func stamp(_ hours: Double) -> Google_Protobuf_Timestamp { Google_Protobuf_Timestamp(date: date(hours)) }

    func acceptPolicy() { lock.withLock { policyAccepted = true } }
    var owesPolicy: Bool { pendingPolicy && !lock.withLock { policyAccepted } }
}

/// Answers `URLSession.shared` (pictures, downloads) while a `CannedServer` is installed.
final class CannedURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        guard CannedServer.active != nil, let url = request.url, let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "https" || scheme == "http") && url.host != "127.0.0.1"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let server = CannedServer.active else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let (data, response) = server.respond(to: request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// The few files a media player asks for, over HTTP on this device only, with byte ranges (which it needs).
enum CannedMediaServer {
    static func file(_ path: String) -> (Data, String) {
        if path.hasSuffix(".mp4") { return (CannedMedia.video, "video/mp4") }
        if path.hasSuffix(".wav") { return (wave(seconds: 60), "audio/wav") }
        return (CannedMedia.image, "image/png")
    }

    /// A quiet tone as a WAV file: 8 kHz, 8 bit, mono.
    static func wave(seconds: Int) -> Data {
        let rate = 8000
        let count = rate * seconds
        func le(_ value: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        var data = Data("RIFF".utf8)
        data.append(contentsOf: le(36 + count, 4))
        data.append(Data("WAVEfmt ".utf8))
        data.append(contentsOf: le(16, 4) + le(1, 2) + le(1, 2) + le(rate, 4) + le(rate, 4) + le(1, 2) + le(8, 2))
        data.append(Data("data".utf8))
        data.append(contentsOf: le(count, 4))
        data.append(contentsOf: (0..<count).map { ($0 / 20) % 2 == 0 ? UInt8(130) : UInt8(126) })
        return data
    }

    /// The answer to one HTTP request (its head as text).
    static func answer(_ head: String) -> Data {
        let lines = head.components(separatedBy: "\r\n")
        let words = (lines.first ?? "").split(separator: " ")
        let (body, type) = file(words.count > 1 ? String(words[1]).components(separatedBy: "?")[0] : "")
        var lower = 0
        var upper = body.count - 1
        var partial = false
        if let range = lines.first(where: { $0.lowercased().hasPrefix("range:") }), let spec = range.split(separator: "=").last {
            let ends = spec.split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            if let first = ends.first ?? nil {
                lower = min(first, upper)
                if ends.count > 1, let last = ends[1] { upper = max(lower, min(last, upper)) }
                partial = true
            }
        }
        var response = "HTTP/1.1 \(partial ? "206 Partial Content" : "200 OK")\r\nContent-Type: \(type)\r\nAccept-Ranges: bytes\r\n"
        if partial { response += "Content-Range: bytes \(lower)-\(upper)/\(body.count)\r\n" }
        response += "Content-Length: \(upper - lower + 1)\r\nConnection: close\r\n\r\n"
        var data = Data(response.utf8)
        if words.first != "HEAD" { data.append(body.subdata(in: lower..<(upper + 1))) }
        return data
    }

    #if canImport(Network)
    private static let queue = DispatchQueue(label: "rellm.canned.media")
    nonisolated(unsafe) private static var listener: NWListener?

    static func start() {
        queue.sync {
            guard listener == nil, let port = NWEndpoint.Port(rawValue: CannedServer.mediaPort) else { return }
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredInterfaceType = .loopback
            guard let made = try? NWListener(using: parameters, on: port) else { return }
            made.newConnectionHandler = { connection in
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                    let reply = answer(String(decoding: data ?? Data(), as: UTF8.self))
                    connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
            made.start(queue: queue)
            listener = made
        }
    }
    #else
    static func start() {}
    #endif
}
#endif
