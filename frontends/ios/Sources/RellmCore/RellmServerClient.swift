import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The one thing the client needs from the network, so tests can stand in for it.
protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: HTTPTransport {
    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RellmClientError.notHTTP }
        return (data, http)
    }
}

enum RellmClientError: Error, Equatable {
    case notHTTP
    case httpStatus(Int)
    case grpcStatus(Int)
    case emptyResponse
}

/// Talks to a Rellm server the way every Rellm client does: ask the frontend host where the backend lives
/// (`GET /backend_host`, for servers behind an external CDN), then call gRPC-Web on it.
struct RellmServerClient: Sendable {
    let transport: any HTTPTransport
    var timeout: TimeInterval = 10

    init(transport: any HTTPTransport = URLSessionTransport(), timeout: TimeInterval = 10) {
        self.transport = transport
        self.timeout = timeout
    }

    /// The host gRPC should be sent to for `endpoint`. Any trouble resolving it -- a server too old to have the
    /// endpoint, an empty or nonsensical answer -- means "the server itself", as for the web clients.
    func backendHost(for endpoint: ServerEndpoint) async -> String {
        guard let url = endpoint.url(path: "/backend_host") else { return endpoint.host }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await transport.send(request), response.statusCode == 200,
            let text = String(data: data, encoding: .utf8), let resolved = ServerEndpoint(text)
        else { return endpoint.host }
        return resolved.host
    }

    /// `GetServerConfiguration`, reduced to what the app displays. Anonymous: the colors, name, logo and tabs
    /// are public (they're what a logged-out visitor's browser gets), and secrets are never serialized to clients.
    func fetchBranding(for endpoint: ServerEndpoint) async throws -> ServerBranding {
        try await fetchBranding(backendHost: await backendHost(for: endpoint))
    }

    /// `GetServerConfiguration` from an already-resolved `backendHost` (see `backendHost(for:)`).
    func fetchBranding(backendHost backend: String) async throws -> ServerBranding {
        guard let url = URL(string: "https://\(backend)/rellm.Rellm/GetServerConfiguration") else {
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
