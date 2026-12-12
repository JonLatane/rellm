import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The one thing the client needs from the network, so tests can stand in for it.
protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// A response whose body arrives over time (a gRPC server stream): the status and headers as soon as they come, then the
    /// body in pieces. The request's `timeoutInterval` is how long the body may go quiet before the stream fails.
    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<[UInt8], Error>)
}

extension HTTPTransport {
    /// For transports that can't stream (test fakes; Linux, whose `URLSession` has no `bytes(for:)`): the whole body, once.
    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<[UInt8], Error>) {
        let (data, response) = try await send(request)
        return (response, AsyncThrowingStream { continuation in
            continuation.yield([UInt8](data))
            continuation.finish()
        })
    }
}

struct URLSessionTransport: HTTPTransport {
    let session: URLSession

    init(session: URLSession = PublicRedirectsDelegate.shared) {
        self.session = session
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RellmClientError.notHTTP }
        return (data, http)
    }

    #if !canImport(FoundationNetworking)
        /// The body handed on a gRPC-Web frame at a time (a frame is only useful whole, and each is passed on the moment its last
        /// byte arrives, so a stream's events aren't held back waiting for more bytes). Cancelling the consumer cancels the request.
        func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<[UInt8], Error>) {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                bytes.task.cancel()
                throw RellmClientError.notHTTP
            }
            let stream = AsyncThrowingStream<[UInt8], Error>(bufferingPolicy: .bufferingOldest(RellmRPC.streamBacklog)) { continuation in
                let reader = Task {
                    var pending: [UInt8] = []
                    var needed = 5
                    do {
                        for try await byte in bytes {
                            pending.append(byte)
                            guard pending.count == needed else { continue }
                            if needed == 5 {
                                let length = (Int(pending[1]) << 24) | (Int(pending[2]) << 16) | (Int(pending[3]) << 8) | Int(pending[4])
                                // (A longer frame is refused before its bytes are collected.)
                                guard length <= GrpcWeb.FrameReader.maxFrame else {
                                    continuation.finish(throwing: GrpcWeb.WireError.truncated)
                                    return
                                }
                                needed = 5 + length
                                if length > 0 { continue }
                            }
                            // A consumer that can't keep up ends the stream instead of the frames piling up.
                            if case .dropped = continuation.yield(pending) {
                                continuation.finish(throwing: RellmClientError.streamBacklog)
                                return
                            }
                            pending = []
                            needed = 5
                        }
                        if !pending.isEmpty, case .dropped = continuation.yield(pending) {
                            continuation.finish(throwing: RellmClientError.streamBacklog)
                            return
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in
                    reader.cancel()
                    bytes.task.cancel()
                }
            }
            return (http, stream)
        }
    #endif
}

enum RellmClientError: Error, Equatable {
    case notHTTP
    case httpStatus(Int)
    case grpcStatus(Int)
    case emptyResponse
    /// A stream's consumer fell further behind than the backlog it may hold (`RellmRPC.streamBacklog`): the stream ends, so the
    /// caller reconnects from the last thing it applied rather than the app queueing a flood without limit (nothing is dropped
    /// silently).
    case streamBacklog
}

/// Talks to a Rellm server the way every Rellm client does: ask the frontend host where the backend lives
/// (`GET /backend_host`, for servers behind an external CDN), then call gRPC-Web on it.
struct RellmServerClient: Sendable {
    let transport: any HTTPTransport
    var timeout: TimeInterval = 10
    /// The private servers the reader approved: only they may name a private sibling backend or be probed on the gRPC ports.
    let trust: DestinationTrust

    init(transport: any HTTPTransport = URLSessionTransport(), timeout: TimeInterval = 10, trust: DestinationTrust = .shared) {
        self.transport = transport
        self.timeout = timeout
        self.trust = trust
    }

    /// The ports to try for `backend` (reached through `frontend`): both for a public server or an approved one; a private
    /// address that isn't approved is only ever asked at 443.
    static func ports(backend: String, frontend: String, trust: DestinationTrust) -> [Int] {
        DestinationPolicy.isPublic(backend) || trust.contains(frontend) || trust.contains(backend) ? grpcPorts : [443]
    }

    /// Whether the app may ask `backend` (reached through `frontend`) at all, by itself: a public name, an approved one, or a
    /// private address at HTTPS's own 443. A private address that isn't approved is never sent a request at some other
    /// explicit port (`192.168.1.5:8000`), whether it is the frontend being asked for its backend or the backend itself.
    static func permits(backend: String, frontend: String, trust: DestinationTrust) -> Bool {
        DestinationPolicy.isPublic(backend) || trust.contains(frontend) || trust.contains(backend)
            || DestinationPolicy.port(backend) == 443
    }

    /// The host gRPC should be sent to for `endpoint`. Any trouble resolving it -- a server too old to have the
    /// endpoint, an empty or nonsensical answer -- means "the server itself", as for the web clients.
    func backendHost(for endpoint: ServerEndpoint) async -> String {
        guard Self.permits(backend: endpoint.host, frontend: endpoint.host, trust: trust),
            let url = endpoint.url(path: "/backend_host") else { return endpoint.host }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await transport.send(request), response.statusCode == 200,
            let text = String(data: data, encoding: .utf8), let resolved = ServerEndpoint(text)
        else { return endpoint.host }
        // The server names its own backend, but a public server can't point the app at a private address (a private one is the
        // reader's own, configured server: it may name a sibling).
        let answeredFrom = response.url.flatMap { url in url.host.map { "\($0):\(url.port ?? 443)" } }
        guard DestinationPolicy.allowsBackend(frontend: endpoint.host, named: resolved.host, answeredFrom: answeredFrom, frontendTrusted: trust.contains(endpoint.host)) else { return endpoint.host }
        return resolved.host
    }

    /// `GetServerConfiguration`, reduced to what the app displays. Anonymous: the colors, name, logo and tabs
    /// are public (they're what a logged-out visitor's browser gets), and secrets are never serialized to clients.
    func fetchBranding(for endpoint: ServerEndpoint) async throws -> ServerBranding {
        let backend = await backendHost(for: endpoint)
        guard Self.permits(backend: backend, frontend: endpoint.host, trust: trust) else { throw RellmClientError.emptyResponse }
        return try await fetchBranding(backendHost: backend, ports: Self.ports(backend: backend, frontend: endpoint.host, trust: trust))
    }

    /// Where a Rellm backend serves gRPC-Web over TLS, in the order the web clients try them (Elm's `candidatePorts`):
    /// 27707 is the dedicated gRPC port production servers use; 443 is for a server whose HTTPS port speaks gRPC too.
    /// (A production server's 443 is its *web* server, which answers a gRPC path with a 404.)
    static let grpcPorts = [27707, 443]

    /// How long a port that isn't the last candidate gets: a wrong guess has to fail fast (a closed port may just
    /// hang), or every launch on a 443-only server would wait out the full timeout first.
    static let probeTimeout: TimeInterval = 4

    /// `GetServerConfiguration` from an already-resolved `backendHost`, on the first of `ports` that answers as a
    /// gRPC-Web server. A backend host that names its own port is used as given.
    func fetchBranding(backendHost backend: String, ports: [Int] = RellmServerClient.grpcPorts) async throws
        -> ServerBranding
    {
        let authorities = backend.contains(":") ? [backend] : ports.map { "\(backend):\($0)" }
        var lastError: Error = RellmClientError.emptyResponse
        for (index, authority) in authorities.enumerated() {
            let isLast = index == authorities.count - 1
            do {
                return try await fetchBranding(authority: authority, timeout: isLast ? timeout : min(timeout, Self.probeTimeout))
            } catch let error as RellmClientError {
                // The server *is* a gRPC server and said no: another port won't change its answer.
                if case .grpcStatus = error { throw error }
                lastError = error
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func fetchBranding(authority: String, timeout: TimeInterval) async throws -> ServerBranding {
        guard let url = URL(string: "https://\(authority)/rellm.Rellm/GetServerConfiguration") else {
            throw RellmClientError.emptyResponse
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(GrpcWeb.contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(GrpcWeb.contentType, forHTTPHeaderField: "Accept")
        request.setValue("1", forHTTPHeaderField: "X-Grpc-Web")
        // `google.protobuf.Empty` is a zero-length message.
        request.httpBody = GrpcWeb.requestBody(message: [])

        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else { throw RellmClientError.httpStatus(response.statusCode) }
        // A refusal can arrive "trailers-only": the status in the headers and no body at all.
        if let headerStatus = response.value(forHTTPHeaderField: "grpc-status").flatMap({ Int($0) }), headerStatus != 0 {
            throw RellmClientError.grpcStatus(headerStatus)
        }
        let parsed = try GrpcWeb.parseResponseBody(data)
        if let status = parsed.status, status != 0 { throw RellmClientError.grpcStatus(status) }
        guard let message = parsed.messages.first else { throw RellmClientError.emptyResponse }
        return try ServerBranding.decode(serverConfiguration: message)
    }

    /// Raw bytes of an image (logo, tab icon); `nil` on any failure -- images are never worth an error.
    func fetchImage(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        guard let (data, response) = try? await transport.send(request), response.statusCode == 200, !data.isEmpty
        else { return nil }
        return data
    }
}
