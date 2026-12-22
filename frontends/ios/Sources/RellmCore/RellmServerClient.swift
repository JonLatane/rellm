import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The one thing the client needs from the network, so tests can stand in for it.
protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// `privateApproved`: the caller's own policy already approved this request's authority for the reader's network -- an approved
    /// server, the backend it names, a server the reader is signing in to this once -- so it may be on a private address and the
    /// address check is skipped for it (never for a redirect to another authority).
    func send(_ request: URLRequest, privateApproved: Bool) async throws -> (Data, HTTPURLResponse)
    /// A response whose body arrives over time (a gRPC server stream): the status and headers as soon as they come, then the
    /// body in pieces. The request's `timeoutInterval` is how long the body may go quiet before the stream fails.
    /// `privateApproved` is as for `send`.
    func stream(_ request: URLRequest, privateApproved: Bool) async throws -> (HTTPURLResponse, AsyncThrowingStream<[UInt8], Error>)
}

extension HTTPTransport {
    func send(_ request: URLRequest, privateApproved: Bool) async throws -> (Data, HTTPURLResponse) { try await send(request) }

    /// For transports that can't stream (test fakes; Linux, whose `URLSession` has no `bytes(for:)`): the whole body, once.
    func stream(_ request: URLRequest, privateApproved: Bool) async throws -> (HTTPURLResponse, AsyncThrowingStream<[UInt8], Error>) {
        let (data, response) = try await send(request, privateApproved: privateApproved)
        return (response, AsyncThrowingStream { continuation in
            continuation.yield([UInt8](data))
            continuation.finish()
        })
    }
}

struct URLSessionTransport: HTTPTransport {
    private let route: @Sendable (_ privateApproved: Bool) -> GuardedNetwork.Route
    private let addressGuard: PrivateAddressGuard

    /// The app's sessions (`GuardedNetwork.route`): through the address-checking relay where it runs; a request already approved for
    /// the reader's network goes direct (any address is fine for that authority) and follows no redirect to another one.
    init() {
        route = { $0 ? GuardedNetwork.Route(session: GuardedNetwork.approved, relay: nil) : GuardedNetwork.route() }
        addressGuard = .shared
    }

    /// One fixed session (tests): `relay` is the relay it goes through, if any.
    init(session: URLSession, relay: AddressCheckingRelay? = nil, guard addressGuard: PrivateAddressGuard = .shared) {
        route = { GuardedNetwork.Route(session: session, relay: $0 ? nil : relay) }
        self.addressGuard = addressGuard
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await send(request, privateApproved: false)
    }

    func send(_ request: URLRequest, privateApproved: Bool) async throws -> (Data, HTTPURLResponse) {
        let route = route(privateApproved)
        try await checkAddress(of: request, route: route, privateApproved: privateApproved)
        do {
            let (data, response) = try await route.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw RellmClientError.notHTTP }
            // An approved request follows no redirect to another authority itself (its approval is for that one authority, and its direct
            // session can't judge where another would connect). An anonymous read is asked again there as an ordinary request -- through
            // the relay, or checked -- so discovery and branding of a server that moved to a new public name still answer, and a hop
            // into the reader's network is still refused; anything carrying credentials gets the redirect (`crossAuthorityRedirect`).
            if privateApproved, let next = Self.crossAuthorityRedirect(request, http) {
                return try await send(next, privateApproved: false)
            }
            return (data, http)
        } catch {
            throw Self.reported(error, route: route, request: request)
        }
    }

    /// A public-looking name that resolves into the reader's network isn't asked (unless the reader approved that authority): the
    /// relay refuses it where the connection is made; without one it is looked up first -- behind a system proxy too, which may not
    /// carry this request (an exclusion, a PAC file's DIRECT), though a name only the proxy can resolve is let through (`proxiedCheck`).
    private func checkAddress(of request: URLRequest, route: GuardedNetwork.Route, privateApproved: Bool) async throws {
        guard !privateApproved, route.relay == nil, let url = request.url, let host = url.host else { return }
        let port = url.port ?? (url.scheme == "http" ? 80 : 443)
        let (addressGuard, proxied) = (addressGuard, route.proxied)
        let decision = try await Self.abandonable(after: request.timeoutInterval) {
            proxied ? await addressGuard.proxiedCheck(host: host, port: port) : await addressGuard.check(host: host, port: port)
        }
        switch decision {
        case .connect: break
        case .refused: throw RellmClientError.destinationRefused
        case .unresolved: throw URLError(.cannotFindHost)
        }
    }

    private static let lookupDeadlines = DispatchQueue(label: "rellm.lookup-deadlines")

    /// Waits for a lookup no longer than the request would wait for its server, and not once the caller has cancelled: this runs
    /// before there is a URL session task to time out or cancel, and `getaddrinfo` itself can't be interrupted (it is left to finish).
    private static func abandonable(
        after seconds: TimeInterval, _ lookup: @escaping @Sendable () async -> PrivateAddressGuard.Decision
    ) async throws -> PrivateAddressGuard.Decision {
        let (answers, answer) = AsyncThrowingStream<PrivateAddressGuard.Decision, Error>.makeStream()
        Task.detached {
            answer.yield(await lookup())
            answer.finish()
        }
        // A queue of its own, so lookups can't hold the deadline up. Finishing an answered stream does nothing.
        lookupDeadlines.asyncAfter(deadline: .now() + max(0, seconds)) { answer.finish(throwing: URLError(.timedOut)) }
        for try await decision in answers { return decision }
        throw URLError(.cancelled)  // a cancelled caller ends the iteration with no answer
    }

    /// The relay's refusal reaches the session as a generic proxy failure: it is reported as one only for the connection that
    /// failed (`failingURL`: after a redirect, the hop that was refused), never for a cancellation or a timeout.
    private static func reported(_ error: Error, route: GuardedNetwork.Route, request: URLRequest) -> Error {
        if let relay = route.relay, let urlError = error as? URLError, urlError.code != .cancelled, urlError.code != .timedOut,
            let failing = (urlError.failingURL ?? request.url)?.host, relay.refusedRecently(failing)
        {
            return RellmClientError.destinationRefused
        }
        return error
    }
}

extension URLSessionTransport {
    /// The request to send where `response` redirects `request` to another authority, or nil if it isn't one or mustn't be followed.
    /// Only an anonymous read is asked again: a GET or HEAD with no `Authorization` header and no body -- or, for a 307/308 (which keep
    /// the method and body), the anonymous `GetServerConfiguration` call, a POST whose whole body is the empty gRPC-Web message (it holds
    /// nothing to protect, and a server that moved should still answer branding). A sign-in, a token
    /// exchange or a signed-in call carries credentials meant for the server it was addressed to, so its redirect is the answer
    /// (passing the address checks doesn't make another server the right one to hand credentials to). The hop has to pass
    /// `DestinationPolicy.allowsRedirect` from the URL that issued it (`response.url`, after any same-authority hops), so
    /// another authority's private name is refused even if that authority has an approval of its own. An `https` request
    /// isn't followed to `http`.
    static func crossAuthorityRedirect(_ request: URLRequest, _ response: HTTPURLResponse) -> URLRequest? {
        let method = request.httpMethod?.uppercased() ?? "GET"
        let plainRead = (method == "GET" || method == "HEAD") && request.httpBody == nil
        // Only that call, and only when this redirect came straight from the URL it was sent to: an earlier same-authority hop (a 303)
        // may already have turned it into a GET without a body, which the original POST must not be put back over. Another RPC whose
        // request is also an empty message (an unfiltered first page of posts) is not it.
        let emptyCall = method == "POST" && [307, 308].contains(response.statusCode) && request.httpBody == GrpcWeb.requestBody(message: [])
            && request.url?.path == "/rellm.Rellm/GetServerConfiguration" && response.url == request.url
        guard [301, 302, 303, 307, 308].contains(response.statusCode), plainRead || emptyCall,
            request.value(forHTTPHeaderField: "Authorization") == nil, request.httpBodyStream == nil,
            let from = response.url ?? request.url, let fromScheme = from.scheme?.lowercased(),
            let location = response.value(forHTTPHeaderField: "Location"), let to = URL(string: location, relativeTo: from)?.absoluteURL,
            let scheme = to.scheme?.lowercased(), scheme == "https" || (scheme == "http" && fromScheme == "http"),
            let fromHost = from.host, let toHost = to.host
        else { return nil }
        func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "http" ? 80 : 443) }
        let fromAddress = "\(fromHost):\(port(from))", toAddress = "\(toHost):\(port(to))"
        guard PrivateAddressGuard.authority(fromHost, port(from)) != PrivateAddressGuard.authority(toHost, port(to)),
            DestinationPolicy.allowsRedirect(from: fromAddress, to: toAddress)
        else { return nil }
        var next = request
        next.url = to
        return next
    }

    #if !canImport(FoundationNetworking)
        /// The body handed on a gRPC-Web frame at a time (a frame is only useful whole, and each is passed on the moment its last
        /// byte arrives, so a stream's events aren't held back waiting for more bytes). Cancelling the consumer cancels the request.
        /// A stream follows no redirect to another authority (it carries credentials), and is judged by the same address rules as
        /// a unary request.
        func stream(_ request: URLRequest, privateApproved: Bool) async throws -> (HTTPURLResponse, AsyncThrowingStream<[UInt8], Error>) {
            let route = route(privateApproved)
            try await checkAddress(of: request, route: route, privateApproved: privateApproved)
            do {
                let (bytes, response) = try await route.session.bytes(for: request, delegate: SameAuthorityRedirects())
                guard let http = response as? HTTPURLResponse else {
                    bytes.task.cancel()
                    throw RellmClientError.notHTTP
                }
                // Pull-based: a frame is read from the connection only when the consumer asks for one.
                let task = bytes.task
                let chunks = GrpcWeb.FrameChunks(bytes) { task.cancel() }
                let stream = AsyncThrowingStream<[UInt8], Error>(unfolding: { try await chunks.next() })
                return (http, stream)
            } catch {
                throw Self.reported(error, route: route, request: request)
            }
        }
    #endif
}

#if !canImport(FoundationNetworking)
    /// A stream carries the account's token and its reconnect policy reads the answer as the *server's*, so it follows a redirect
    /// only within its own authority (host and port); any other is handed back as the response (a 3xx, which is no stream).
    private final class SameAuthorityRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(Self.staysWithin(from: task.originalRequest?.url, to: request.url) ? request : nil)
        }

        static func staysWithin(from: URL?, to: URL?) -> Bool {
            guard let from, let to, to.scheme?.lowercased() == "https", from.scheme?.lowercased() == "https",
                let a = from.host?.lowercased(), let b = to.host?.lowercased() else { return false }
            return a == b && (from.port ?? 443) == (to.port ?? 443)
        }
    }
#endif

enum RellmClientError: Error, Equatable {
    case notHTTP
    case httpStatus(Int)
    case grpcStatus(Int)
    case emptyResponse
    /// The request would have gone to a private address the reader hasn't added or signed in to (`DestinationPolicy`): nothing was sent.
    case destinationRefused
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
    /// address that isn't approved is never probed on the gRPC port (`permits` refuses it outright; this is the second line).
    static func ports(backend: String, frontend: String, trust: DestinationTrust) -> [Int] {
        DestinationPolicy.isPublic(backend) || trust.contains(frontend) || trust.contains(backend) ? grpcPorts : [443]
    }

    /// Whether the app may ask `backend` (reached through `frontend`) at all, by itself: a public name or an approved one. A private
    /// address that isn't approved -- one only the server's recommendations added, say -- is sent nothing, at any port, whether it is
    /// the frontend being asked for its backend or the backend itself; the reader's own sign-in there approves it for that call
    /// (`approving`).
    static func permits(backend: String, frontend: String, trust: DestinationTrust) -> Bool {
        DestinationPolicy.isPublic(backend) || trust.contains(frontend) || trust.contains(backend)
    }

    /// Whether a request to `backend` (reached through `frontend`) is approved for the reader's network by the reader's own choice, so
    /// the transport needn't check its addresses (`HTTPTransport.send(_:privateApproved:)`): an approved backend; an approved frontend's
    /// own machine on another port (its gRPC port); or whatever an approved *private* frontend -- the reader's own LAN server -- names
    /// as its backend (`DestinationPolicy.allowsBackend` only lets it name one). A backend a public frontend names is checked like any
    /// other name.
    ///
    /// `delegated`: the frontend itself named this backend (`Discovery.delegated`). A sibling on another machine is approved only
    /// then: a frontend whose `/backend_host` was redirected to someone else gives that someone no say over the reader's network.
    static func mayUsePrivateAddresses(backend: String, frontend: String, trust: DestinationTrust, delegated: Bool) -> Bool {
        if trust.contains(backend) { return true }
        guard trust.contains(frontend) else { return false }
        if DestinationPolicy.hostname(backend) == DestinationPolicy.hostname(frontend) { return true }
        return delegated && !DestinationPolicy.isPublic(frontend)
    }

    /// Where a frontend's gRPC lives, and whether the frontend itself said so (`/backend_host` answered by that very authority, not
    /// by a server it redirected to).
    struct Discovery: Equatable, Sendable {
        let backend: String
        let delegated: Bool
    }

    /// The host gRPC should be sent to for `endpoint`. Any trouble resolving it -- a server too old to have the
    /// endpoint, an empty or nonsensical answer -- means "the server itself", as for the web clients.
    func backendHost(for endpoint: ServerEndpoint) async -> String {
        await discover(endpoint).backend
    }

    /// `backendHost(for:)`, with where the answer came from.
    func discover(_ endpoint: ServerEndpoint) async -> Discovery {
        let itself = Discovery(backend: endpoint.host, delegated: false)
        guard Self.permits(backend: endpoint.host, frontend: endpoint.host, trust: trust),
            let url = endpoint.url(path: "/backend_host") else { return itself }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await transport.send(request, privateApproved: trust.contains(endpoint.host)), response.statusCode == 200,
            let text = String(data: data, encoding: .utf8), let resolved = ServerEndpoint(text)
        else { return itself }
        // The server names its own backend, but a public server can't point the app at a private address (a private one is the
        // reader's own, configured server: it may name a sibling).
        let answeredFrom = response.url.flatMap { url in url.host.map { "\($0):\(url.port ?? 443)" } }
        guard DestinationPolicy.allowsBackend(frontend: endpoint.host, named: resolved.host, answeredFrom: answeredFrom, frontendTrusted: trust.contains(endpoint.host)) else { return itself }
        let delegated = answeredFrom.map { DestinationPolicy.authority($0) == DestinationPolicy.authority(endpoint.host) } ?? false
        return Discovery(backend: resolved.host, delegated: delegated)
    }

    /// `GetServerConfiguration`, reduced to what the app displays. Anonymous: the colors, name, logo and tabs
    /// are public (they're what a logged-out visitor's browser gets), and secrets are never serialized to clients.
    func fetchBranding(for endpoint: ServerEndpoint) async throws -> ServerBranding {
        let found = await discover(endpoint)
        let backend = found.backend
        guard Self.permits(backend: backend, frontend: endpoint.host, trust: trust) else { throw RellmClientError.destinationRefused }
        return try await fetchBranding(
            backendHost: backend, ports: Self.ports(backend: backend, frontend: endpoint.host, trust: trust),
            privateApproved: Self.mayUsePrivateAddresses(backend: backend, frontend: endpoint.host, trust: trust, delegated: found.delegated))
    }

    /// Where a Rellm backend serves gRPC-Web over TLS, in the order the web clients try them (Elm's `candidatePorts`):
    /// 27707 is the dedicated gRPC port production servers use; 443 is for a server whose HTTPS port speaks gRPC too.
    /// (A production server's 443 is its *web* server, which answers a gRPC path with a 404.)
    static let grpcPorts = [27707, 443]

    /// How long a port that isn't the last candidate gets: a wrong guess has to fail fast (a closed port may just
    /// hang), or every launch on a 443-only server would wait out the full timeout first.
    static let probeTimeout: TimeInterval = 4

    /// `GetServerConfiguration` from an already-resolved `backendHost`, on the first of `ports` that answers as a
    /// gRPC-Web server. A backend host that names its own port is used as given. `privateApproved`: see `HTTPTransport`.
    func fetchBranding(backendHost backend: String, ports: [Int] = RellmServerClient.grpcPorts, privateApproved: Bool = false) async throws
        -> ServerBranding
    {
        let authorities = backend.contains(":") ? [backend] : ports.map { "\(backend):\($0)" }
        var lastError: Error = RellmClientError.emptyResponse
        for (index, authority) in authorities.enumerated() {
            let isLast = index == authorities.count - 1
            do {
                return try await fetchBranding(
                    authority: authority, timeout: isLast ? timeout : min(timeout, Self.probeTimeout), privateApproved: privateApproved)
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

    private func fetchBranding(authority: String, timeout: TimeInterval, privateApproved: Bool) async throws -> ServerBranding {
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

        let (data, response) = try await transport.send(request, privateApproved: privateApproved)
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
