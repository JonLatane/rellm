import Foundation
import SwiftProtobuf

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A gRPC status the server answered a call with.
struct RPCError: Error, Equatable, Sendable {
    /// `grpc-status` (https://grpc.github.io/grpc/core/md_doc_statuscodes.html).
    var code: Int
    /// The server's `grpc-message`: Rellm's are short machine codes (`invalid_auth_token`, `not_authorized`,
    /// `too_many_attempts`), never prose with personal data.
    var message: String?

    static let unauthenticated = 16
    static let resourceExhausted = 8
    static let notFound = 5
    static let permissionDenied = 7
    static let unimplemented = 12

    /// The access token is missing, wrong or expired: ask `AccessToken` for a new one and retry.
    var isInvalidAuthToken: Bool { code == Self.unauthenticated && message == "invalid_auth_token" }
    /// `AccessToken` only: the refresh token is gone or expired -- the session is over, ask for the password again.
    var isSessionEnded: Bool { code == Self.unauthenticated && message == "not_authorized" }
}

/// Calls a Rellm server's unary RPCs over gRPC-Web, with SwiftProtobuf messages -- what every Rellm client does
/// (`GET /backend_host` to find where the backend lives, then `POST https://<backend>:<port>/rellm.Rellm/<Method>`).
/// Remembers which gRPC port answered for each backend, so only the first call to a server probes.
final class RellmRPC: Sendable {
    let transport: any HTTPTransport
    let timeout: TimeInterval
    let trust: DestinationTrust
    private let locator: AuthorityCache

    init(transport: any HTTPTransport = URLSessionTransport(), timeout: TimeInterval = 20, trust: DestinationTrust = .shared) {
        self.transport = transport
        self.timeout = timeout
        self.trust = trust
        self.locator = AuthorityCache()
    }

    /// A unary call. `accessToken` goes in the `authorization` header exactly as it is (no `Bearer`).
    func call<Request: SwiftProtobuf.Message, Response: SwiftProtobuf.Message>(
        _ method: String, _ request: Request, on endpoint: ServerEndpoint, accessToken: String? = nil, approving: Bool = false
    ) async throws -> Response {
        let payload: [UInt8] = try request.serializedBytes()
        let body = GrpcWeb.requestBody(message: payload)
        // `approving`: the reader themself is signing in to (or creating an account on) this server, which approves it for this
        // call -- before there is an account to approve it. That call uses and teaches the caches nothing.
        let trust = approving ? self.trust.including(endpoint.host) : self.trust
        let generation = approving ? nil : trust.generation
        let found: RellmServerClient.Discovery
        if let generation {
            found = await locator.backend(for: endpoint, generation: generation) {
                await RellmServerClient(transport: self.transport, trust: trust).discover(endpoint)
            }
        } else {
            found = await RellmServerClient(transport: transport, trust: trust).discover(endpoint)
        }
        let backend = found.backend
        guard RellmServerClient.permits(backend: backend, frontend: endpoint.host, trust: trust) else { throw RellmClientError.destinationRefused }
        // Approved for the reader's network by this call's own trust (a sign-in's one-call approval included), so the transport's
        // address check needn't refuse it.
        let privateApproved = RellmServerClient.mayUsePrivateAddresses(
            backend: backend, frontend: endpoint.host, trust: trust, delegated: found.delegated)
        // What this frontend may be asked at: a port the backend names, else the ports its approval allows. What was learned about
        // the backend -- possibly through another frontend with more approval -- is used only if it is among them.
        let ports = RellmServerClient.ports(backend: backend, frontend: endpoint.host, trust: trust)
        let allowed = backend.contains(":") ? [backend] : ports.map { "\(backend):\($0)" }
        // Learned per frontend as well as per backend, so what one frontend's approval taught never decides for another's.
        let cacheKey = "\(endpoint.host)|\(backend)"
        let known = generation == nil ? nil : await locator.authority(for: cacheKey, generation: generation!)
        let candidates = known.flatMap { allowed.contains($0) ? [$0] : nil } ?? allowed

        var lastError: Error = RellmClientError.emptyResponse
        for (index, authority) in candidates.enumerated() {
            let isLast = index == candidates.count - 1
            do {
                let response: Response = try await send(
                    method, body: body, authority: authority, accessToken: accessToken, privateApproved: privateApproved,
                    timeout: isLast ? timeout : min(timeout, RellmServerClient.probeTimeout))
                if let generation { await locator.remember(authority: authority, for: cacheKey, generation: generation) }
                return response
            } catch let error as RPCError {
                // The server *is* a gRPC server and said no: another port won't change its answer.
                if let generation { await locator.remember(authority: authority, for: cacheKey, generation: generation) }
                throw error
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func send<Response: SwiftProtobuf.Message>(
        _ method: String, body: Data, authority: String, accessToken: String?, privateApproved: Bool, timeout: TimeInterval
    ) async throws -> Response {
        guard let url = URL(string: "https://\(authority)/rellm.Rellm/\(method)") else { throw RellmClientError.emptyResponse }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(GrpcWeb.contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(GrpcWeb.contentType, forHTTPHeaderField: "Accept")
        request.setValue("1", forHTTPHeaderField: "X-Grpc-Web")
        if let accessToken, !accessToken.isEmpty { request.setValue(accessToken, forHTTPHeaderField: "Authorization") }
        request.httpBody = body

        let (data, response) = try await transport.send(request, privateApproved: privateApproved)
        guard response.statusCode == 200 else { throw RellmClientError.httpStatus(response.statusCode) }
        // A refusal can arrive "trailers-only": the status in the headers and no body at all.
        if let status = response.value(forHTTPHeaderField: "grpc-status").flatMap({ Int($0) }), status != 0 {
            throw RPCError(code: status, message: response.value(forHTTPHeaderField: "grpc-message"))
        }
        let parsed = try GrpcWeb.parseResponseBody(data)
        if let status = parsed.status, status != 0 { throw RPCError(code: status, message: parsed.statusMessage) }
        guard let message = parsed.messages.first else { throw RellmClientError.emptyResponse }
        return try Response(serializedBytes: message)
    }
}

/// What `RellmRPC` learned about where each server's gRPC lives -- under one state of the reader's approvals
/// (`DestinationTrust.generation`): when they change, everything learned under the old state is dropped, and a lookup that
/// began under an older state never writes into the newer one.
private actor AuthorityCache {
    private var generation = 0
    private var backends: [String: RellmServerClient.Discovery] = [:]
    private var authorities: [String: String] = [:]

    /// Moves to `generation` (clearing what was learned) if it is newer; false for a stale one.
    private func current(_ generation: Int) -> Bool {
        if generation > self.generation {
            self.generation = generation
            backends = [:]
            authorities = [:]
        }
        return generation == self.generation
    }

    func backend(
        for endpoint: ServerEndpoint, generation: Int, resolve: () async -> RellmServerClient.Discovery
    ) async -> RellmServerClient.Discovery {
        if current(generation), let known = backends[endpoint.host] { return known }
        let resolved = await resolve()
        if current(generation) { backends[endpoint.host] = resolved }
        return resolved
    }

    func authority(for backend: String, generation: Int) -> String? { current(generation) ? authorities[backend] : nil }

    func remember(authority: String, for backend: String, generation: Int) {
        if current(generation) { authorities[backend] = authority }
    }
}
