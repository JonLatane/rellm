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
        _ method: String, _ request: Request, on endpoint: ServerEndpoint, accessToken: String? = nil
    ) async throws -> Response {
        let payload: [UInt8] = try request.serializedBytes()
        let body = GrpcWeb.requestBody(message: payload)
        let backend = await locator.backend(for: endpoint) { await RellmServerClient(transport: self.transport, trust: self.trust).backendHost(for: endpoint) }
        let known = await locator.authority(for: backend)
        // A private address that isn't approved is only ever asked at 443: the usual gRPC port is probed on public servers and
        // approved ones alone.
        let ports = RellmServerClient.ports(backend: backend, frontend: endpoint.host, trust: trust)
        let candidates = known.map { [$0] } ?? (backend.contains(":") ? [backend] : ports.map { "\(backend):\($0)" })

        var lastError: Error = RellmClientError.emptyResponse
        for (index, authority) in candidates.enumerated() {
            let isLast = index == candidates.count - 1
            do {
                let response: Response = try await send(
                    method, body: body, authority: authority, accessToken: accessToken,
                    timeout: isLast ? timeout : min(timeout, RellmServerClient.probeTimeout))
                await locator.remember(authority: authority, for: backend)
                return response
            } catch let error as RPCError {
                // The server *is* a gRPC server and said no: another port won't change its answer.
                await locator.remember(authority: authority, for: backend)
                throw error
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func send<Response: SwiftProtobuf.Message>(
        _ method: String, body: Data, authority: String, accessToken: String?, timeout: TimeInterval
    ) async throws -> Response {
        guard let url = URL(string: "https://\(authority)/rellm.Rellm/\(method)") else { throw RellmClientError.emptyResponse }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(GrpcWeb.contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(GrpcWeb.contentType, forHTTPHeaderField: "Accept")
        request.setValue("1", forHTTPHeaderField: "X-Grpc-Web")
        if let accessToken, !accessToken.isEmpty { request.setValue(accessToken, forHTTPHeaderField: "Authorization") }
        request.httpBody = body

        let (data, response) = try await transport.send(request)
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

/// What `RellmRPC` learned about where each server's gRPC lives.
private actor AuthorityCache {
    private var backends: [String: String] = [:]
    private var authorities: [String: String] = [:]

    func backend(for endpoint: ServerEndpoint, resolve: () async -> String) async -> String {
        if let known = backends[endpoint.host] { return known }
        let resolved = await resolve()
        backends[endpoint.host] = resolved
        return resolved
    }

    func authority(for backend: String) -> String? { authorities[backend] }

    func remember(authority: String, for backend: String) { authorities[backend] = authority }
}
