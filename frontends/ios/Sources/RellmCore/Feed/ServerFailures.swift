import Foundation
import SwiftProtobuf

// The panics and errors a server recorded (`GetServerFailures`), for its admins: the web app's Server Information page's Status
// tab (`ServerStatusTab.elm`, whose words these are) and Android's `ServerFailures`.

struct ServerFailureItem: Identifiable, Equatable, Sendable {
    var id: String
    var isPanic: Bool
    /// Where it failed: "Website: GET /posts", "Background Job: sync_sources".
    var title: String
    var message: String
    var occurrences: UInt64
    var firstAt: Date?
    var lastAt: Date?
    /// In the server's code, as `file:line`; may be empty.
    var location: String
    var serverVersion: String

    init(_ failure: Rellm_ServerFailure) {
        id = failure.id
        isPanic = failure.kind == .serverFailurePanic
        let source = Self.label(failure.source)
        title = failure.component.isEmpty ? source : "\(source): \(failure.component)"
        message = failure.message
        occurrences = failure.occurrences
        firstAt = failure.hasFirstAt ? failure.firstAt.date : nil
        lastAt = failure.hasLastAt ? failure.lastAt.date : nil
        location = failure.location
        serverVersion = failure.serverVersion
    }

    var kindLabel: String { isPanic ? "Panic" : "Error" }
    var occurrencesLabel: String { occurrences == 1 ? "Once" : "\(occurrences) times" }

    private static func label(_ source: Rellm_ServerFailureSource) -> String {
        switch source {
        case .serverFailureRpc: "API"
        case .serverFailureWeb: "Website"
        case .serverFailureBackgroundJob: "Background Job"
        case .serverFailureServerTask: "Server Task"
        default: "Server"
        }
    }
}

struct ServerFailuresListing: Equatable, Sendable {
    /// The most recently seen first.
    var failures: [ServerFailureItem]
    /// The server has more than it sent.
    var hasMore: Bool
}

extension RellmDataSource {
    /// Admins only.
    func serverFailures() async throws -> ServerFailuresListing {
        let response: Rellm_GetServerFailuresResponse = try await call("GetServerFailures", Rellm_GetServerFailuresRequest())
        return ServerFailuresListing(failures: response.failures.map(ServerFailureItem.init), hasMore: response.hasMore_p)
    }
}
