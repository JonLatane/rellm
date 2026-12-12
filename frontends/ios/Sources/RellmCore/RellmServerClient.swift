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
}

extension HTTPTransport {
    func send(_ request: URLRequest, privateApproved: Bool) async throws -> (Data, HTTPURLResponse) { try await send(request) }
}

struct URLSessionTransport: HTTPTransport {
    private let route: @Sendable (_ privateApproved: Bool) -> GuardedNetwork.Route
    private let addressGuard: PrivateAddressGuard

    /// The app's sessions (`GuardedNetwork.route`): through the address-checking relay where it runs; a request already approved for
    /// the reader's network goes direct (any address is fine for it, and redirects to another host are still checked).
    init() {
        route = { $0 ? GuardedNetwork.Route(session: GuardedNetwork.direct, relay: nil) : GuardedNetwork.route() }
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
        let host = request.url?.host
        // A public-looking name that resolves into the reader's network isn't asked (unless the reader approved that authority): the
        // relay refuses it where the connection is made; without one it is looked up first.
        if !privateApproved, route.relay == nil, let url = request.url, let host {
            switch await addressGuard.check(host: host, port: url.port ?? (url.scheme == "http" ? 80 : 443)) {
            case .connect: break
            case .refused: throw RellmClientError.destinationRefused
            case .unresolved: throw URLError(.cannotFindHost)
            }
        }
        do {
            let (data, response) = try await route.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw RellmClientError.notHTTP }
            return (data, http)
        } catch {
            if let relay = route.relay, let host, relay.refusedRecently(host) { throw RellmClientError.destinationRefused }
            throw error
        }
    }
}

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
    static func mayUsePrivateAddresses(backend: String, frontend: String, trust: DestinationTrust) -> Bool {
        if trust.contains(backend) { return true }
        guard trust.contains(frontend) else { return false }
        return DestinationPolicy.hostname(backend) == DestinationPolicy.hostname(frontend) || !DestinationPolicy.isPublic(frontend)
    }

    /// The host gRPC should be sent to for `endpoint`. Any trouble resolving it -- a server too old to have the
    /// endpoint, an empty or nonsensical answer -- means "the server itself", as for the web clients.
    func backendHost(for endpoint: ServerEndpoint) async -> String {
        guard Self.permits(backend: endpoint.host, frontend: endpoint.host, trust: trust),
            let url = endpoint.url(path: "/backend_host") else { return endpoint.host }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await transport.send(request, privateApproved: trust.contains(endpoint.host)), response.statusCode == 200,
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
        guard Self.permits(backend: backend, frontend: endpoint.host, trust: trust) else { throw RellmClientError.destinationRefused }
        return try await fetchBranding(
            backendHost: backend, ports: Self.ports(backend: backend, frontend: endpoint.host, trust: trust),
            privateApproved: Self.mayUsePrivateAddresses(backend: backend, frontend: endpoint.host, trust: trust))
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
