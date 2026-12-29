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
    static let invalidArgument = 3
    static let unimplemented = 12

    /// The access token is missing, wrong or expired: ask `AccessToken` for a new one and retry.
    var isInvalidAuthToken: Bool { code == Self.unauthenticated && message == "invalid_auth_token" }
    /// `AccessToken` only: the refresh token is gone or expired -- the session is over, ask for the password again.
    var isSessionEnded: Bool { code == Self.unauthenticated && message == "not_authorized" }
    /// The server refused for want of a permission: `PermissionDenied`, or -- how the backend's `validate_permission` says it --
    /// `InvalidArgument` with `permission_<NAME>_required` (or `group_permission_<NAME>_required`).
    var isPermissionDenial: Bool {
        if code == Self.permissionDenied { return true }
        guard code == Self.invalidArgument, let message else { return false }
        return (message.hasPrefix("permission_") || message.hasPrefix("group_permission_")) && message.hasSuffix("_required")
    }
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

    /// A unary call. `accessToken` goes in the `authorization` header exactly as it is (no `Bearer`). `patience` is for a call the
    /// server itself takes long over (it asks Apple something): it is waited for that long, and sent to one address only, since one
    /// that is merely slow would otherwise be given up on and the work started again at another port.
    func call<Request: SwiftProtobuf.Message, Response: SwiftProtobuf.Message>(
        _ method: String, _ request: Request, on endpoint: ServerEndpoint, accessToken: String? = nil, approving: Bool = false, patience: TimeInterval? = nil
    ) async throws -> Response {
        let payload: [UInt8] = try request.serializedBytes()
        let body = GrpcWeb.requestBody(message: payload)
        var route = try await route(to: endpoint, approving: approving)
        if patience != nil, route.candidates.count > 1 {
            // A small call finds the port first (a refusal teaches it too: it came from the gRPC server).
            do { let _: Rellm_GetServiceVersionResponse = try await call("GetServiceVersion", Google_Protobuf_Empty(), on: endpoint, approving: approving) } catch is RPCError {}
            route = try await self.route(to: endpoint, approving: approving)
        }
        let timeout = patience ?? timeout
        let candidates = patience == nil ? route.candidates : Array(route.candidates.prefix(1))

        var lastError: Error = RellmClientError.emptyResponse
        for (index, authority) in candidates.enumerated() {
            let isLast = index == candidates.count - 1
            do {
                let response: Response = try await send(
                    method, body: body, authority: authority, accessToken: accessToken, privateApproved: route.privateApproved,
                    timeout: isLast ? timeout : min(timeout, RellmServerClient.probeTimeout))
                await route.learned(authority, locator)
                return response
            } catch let error as RPCError {
                // The server *is* a gRPC server and said no: another port won't change its answer.
                await route.learned(authority, locator)
                throw error
            } catch {
                // A cancelled call stops here: it isn't a reason to probe the next port (or to start its address check).
                try Self.stopIfCancelled(error)
                await route.failed(authority, locator)
                lastError = error
            }
        }
        throw lastError
    }

    /// Rethrows `error` if the task running the call has been cancelled -- whatever it became on the way (a `URLError.cancelled`, a
    /// `CancellationError`, a timeout racing it) -- since another candidate would only be tried on behalf of a call nobody wants.
    private static func stopIfCancelled(_ error: Error) throws {
        if Task.isCancelled || error is CancellationError { throw error }
    }

    /// Where calls to a server go: the backend's addresses to try, in order, whether the caller's own policy approved them for the
    /// reader's network, and how to remember the one that answered.
    private struct Route {
        var candidates: [String]
        var cacheKey: String
        var generation: Int?
        var privateApproved: Bool

        func learned(_ authority: String, _ locator: AuthorityCache) async {
            if let generation { await locator.remember(authority: authority, for: cacheKey, generation: generation) }
        }

        /// The address didn't answer as a gRPC server: the next call tries every port again. (A server that was upgraded while
        /// the app was running has moved from 27707 to 443.)
        func failed(_ authority: String, _ locator: AuthorityCache) async {
            if let generation { await locator.forget(authority: authority, for: cacheKey, generation: generation) }
        }
    }

    private func route(to endpoint: ServerEndpoint, approving: Bool) async throws -> Route {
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
        // A lookup cut short by cancellation answers "the server itself" (`discover` treats any trouble that way): neither use that
        // for a call nobody waits for any more nor, above all, let it be remembered (`AuthorityCache.backend` skips it too).
        try Task.checkCancellation()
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
        return Route(candidates: candidates, cacheKey: cacheKey, generation: generation, privateApproved: privateApproved)
    }

    /// A server-streaming call (`StreamInbox`): the stream of its messages, which ends when the server ends it -- throwing the
    /// `RPCError` its trailers carry, if any -- or when the body goes quiet for `idleTimeout`. Opening it probes the backend's
    /// ports as a unary call does; a refusal before any message (trailers-only) is thrown here.
    func serverStream<Request: SwiftProtobuf.Message, Response: SwiftProtobuf.Message>(
        _ method: String, _ request: Request, on endpoint: ServerEndpoint, accessToken: String? = nil, idleTimeout: TimeInterval = 75
    ) async throws -> AsyncThrowingStream<Response, Error> {
        let payload: [UInt8] = try request.serializedBytes()
        let body = GrpcWeb.requestBody(message: payload)
        let approvals = self.trust, approvedAt = approvals.approvalGeneration  // read first: an approval withdrawn meanwhile ends the stream
        var route = try await route(to: endpoint, approving: false)
        if route.candidates.count > 1 {
            // The port isn't known yet. A stream's timeout is how long it may stay quiet, so it can't probe with a short one:
            // a small unary call finds the port first, and the stream goes straight there.
            // (A refusal still teaches the port: it came from the gRPC server.)
            do { let _: Rellm_GetServiceVersionResponse = try await call("GetServiceVersion", Google_Protobuf_Empty(), on: endpoint) } catch is RPCError {}
            route = try await self.route(to: endpoint, approving: false)
        }
        var lastError: Error = RellmClientError.emptyResponse
        for authority in route.candidates {
            guard let url = URL(string: "https://\(authority)/rellm.Rellm/\(method)") else { continue }
            var http = URLRequest(url: url, timeoutInterval: idleTimeout)
            Self.prepare(&http, body: body, accessToken: accessToken)
            do {
                let (response, chunks) = try await transport.stream(http, privateApproved: route.privateApproved)
                guard response.statusCode == 200 else { throw RellmClientError.httpStatus(response.statusCode) }
                await route.learned(authority, locator)
                if let status = response.value(forHTTPHeaderField: "grpc-status").flatMap({ Int($0) }), status != 0 {
                    throw RPCError(code: status, message: response.value(forHTTPHeaderField: "grpc-message"))
                }
                // A stream approved for a private address lasts as long as that approval: when the reader's approved servers change
                // (`generation`) it ends, and the reconnect asks the question again under the new set -- refused if withdrawn.
                                var stillApproved: (@Sendable () -> Bool)?
                if route.privateApproved { stillApproved = { @Sendable in approvals.approvalGeneration == approvedAt } }
                return Self.messages(of: chunks, as: Response.self, stillApproved: stillApproved)
            } catch let error as RPCError {
                throw error
            } catch RellmClientError.httpStatus(let status) where [404, 405, 501].contains(status) {
                // The server answered, but has no such method: another port won't have it either.
                throw RellmClientError.httpStatus(status)
            } catch {
                try Self.stopIfCancelled(error)
                await route.failed(authority, locator)
                lastError = error
            }
        }
        throw lastError
    }

    /// The decoded messages of a streamed body, ending with its trailers' status (an error unless it is 0). Pull-based end to end
    /// (`AsyncThrowingStream(unfolding:)` over the transport's own pull-based chunks): a message is read and decoded only when
    /// the consumer asks for it, so a slow consumer never lets frames pile up in memory -- the rest waits in the connection.
    private static func messages<Response: SwiftProtobuf.Message>(
        of chunks: AsyncThrowingStream<[UInt8], Error>, as _: Response.Type, stillApproved: (@Sendable () -> Bool)? = nil
    ) -> AsyncThrowingStream<Response, Error> {
        let decoder = MessageDecoder(chunks)
        guard let stillApproved else { return AsyncThrowingStream(unfolding: { try await decoder.next() as Response? }) }
        return AsyncThrowingStream(unfolding: {
            // An approval withdrawn ends the read at once, even one suspended on the connection: a watcher races it and cancels it
            // (which cancels the request), and a frame that completed after the withdrawal is dropped, never delivered.
            if !stillApproved() { throw RellmClientError.destinationRefused }
            let message: Response? = try await withThrowingTaskGroup(of: Response??.self) { group in
                group.addTask { .some(try await decoder.next() as Response?) }
                group.addTask {
                    while !Task.isCancelled {
                        try await Task.sleep(for: .milliseconds(250))
                        if !stillApproved() { throw RellmClientError.destinationRefused }
                    }
                    return nil
                }
                defer { group.cancelAll() }
                while let finished = try await group.next() {
                    if let read = finished { return read }
                }
                return nil
            }
            if !stillApproved() { throw RellmClientError.destinationRefused }
            return message
        })
    }

    /// One body's frames, decoded as they are asked for (calls are sequential: one consumer pulls).
    private final class MessageDecoder: @unchecked Sendable {
        private var iterator: AsyncThrowingStream<[UInt8], Error>.AsyncIterator
        private var reader = GrpcWeb.FrameReader()
        private var ready: [GrpcWeb.Frame] = []
        private var finished = false

        init(_ chunks: AsyncThrowingStream<[UInt8], Error>) { iterator = chunks.makeAsyncIterator() }

        func next<Response: SwiftProtobuf.Message>() async throws -> Response? {
            while true {
                if !ready.isEmpty {
                    switch ready.removeFirst() {
                    case .message(let bytes):
                        return try Response(serializedBytes: bytes)
                    case .trailers(let trailers):
                        finished = true
                        if let status = trailers["grpc-status"].flatMap({ Int($0) }), status != 0 {
                            throw RPCError(code: status, message: trailers["grpc-message"])
                        }
                        return nil
                    }
                }
                if finished { return nil }
                guard let chunk = try await iterator.next() else {
                    // Ended with no trailers: the connection closed under it.
                    finished = true
                    throw RellmClientError.emptyResponse
                }
                ready = try reader.feed(chunk)
            }
        }
    }

    /// The headers and body of a gRPC-Web call.
    private static func prepare(_ request: inout URLRequest, body: Data, accessToken: String?) {
        request.httpMethod = "POST"
        request.setValue(GrpcWeb.contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(GrpcWeb.contentType, forHTTPHeaderField: "Accept")
        request.setValue("1", forHTTPHeaderField: "X-Grpc-Web")
        if let accessToken, !accessToken.isEmpty { request.setValue(accessToken, forHTTPHeaderField: "Authorization") }
        request.httpBody = body
    }

    private func send<Response: SwiftProtobuf.Message>(
        _ method: String, body: Data, authority: String, accessToken: String?, privateApproved: Bool, timeout: TimeInterval
    ) async throws -> Response {
        guard let url = URL(string: "https://\(authority)/rellm.Rellm/\(method)") else { throw RellmClientError.emptyResponse }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        Self.prepare(&request, body: body, accessToken: accessToken)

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
        // A lookup that was cancelled didn't find the backend, it gave up: "the server itself" must not be remembered as the answer.
        if !Task.isCancelled, current(generation) { backends[endpoint.host] = resolved }
        return resolved
    }

    func authority(for backend: String, generation: Int) -> String? { current(generation) ? authorities[backend] : nil }

    func remember(authority: String, for backend: String, generation: Int) {
        if current(generation) { authorities[backend] = authority }
    }

    func forget(authority: String, for backend: String, generation: Int) {
        if current(generation), authorities[backend] == authority { authorities[backend] = nil }
    }
}
