import XCTest
@testable import RellmCore

/// The web app's `UploadChunksTests` and Android's `ChunkedUploadTests` hold the same rules: change them in all three or in none.
final class ChunkedUploadTests: XCTestCase {
    private let mb: Int64 = 1024 * 1024
    private let started = ChunkedUpload.Started(uploadId: "u", chunkBytes: 16 * 1024 * 1024, chunkCount: 3)
    private let startedJSON = #"{"upload_id":"u","chunk_bytes":16777216,"chunk_count":3}"#

    private func next(_ step: ChunkedUpload.Step, _ status: Int, _ body: String = "", failures: Int = 0, size: Int64? = nil) -> ChunkedUpload.Next {
        ChunkedUpload.next(fileBytes: size ?? 40 * mb, step: step, failures: failures, answer: status == 0 ? .unanswered : .answered(status: status, body: body))
    }

    func testOnlyLargeFilesGoInChunks() {
        XCTAssertEqual(ChunkedUpload.firstStep(fileBytes: 32 * mb), .whole)
        XCTAssertEqual(ChunkedUpload.firstStep(fileBytes: 32 * mb + 1), .start)
    }

    func testStepsFollowEachOther() {
        XCTAssertEqual(next(.start, 200, startedJSON), .go(.chunk(started, number: 1)))
        XCTAssertEqual(next(.chunk(started, number: 1), 200), .go(.chunk(started, number: 2)))
        XCTAssertEqual(next(.chunk(started, number: 3), 200), .go(.finish(started)))
        XCTAssertEqual(next(.finish(started), 200, "5Kx\n"), .done(mediaId: "5Kx"))
        XCTAssertEqual(next(.whole, 200, "5Kx"), .done(mediaId: "5Kx"))
    }

    func testChunksCoverTheFile() {
        XCTAssertEqual(ChunkedUpload.range(started, fileBytes: 40 * mb, number: 1), 0..<(16 * mb))
        XCTAssertEqual(ChunkedUpload.range(started, fileBytes: 40 * mb, number: 3), (32 * mb)..<(40 * mb))
        XCTAssertEqual(ChunkedUpload.bytesSent(.chunk(started, number: 3), fileBytes: 40 * mb, sent: 4 * mb), 36 * mb)
        XCTAssertEqual(ChunkedUpload.path(.chunk(started, number: 3)), "/media/uploads/u/chunks/3")
        XCTAssertEqual(ChunkedUpload.path(.finish(started)), "/media/uploads/u/finish")
    }

    func testWhatMayPassIsTriedAgain() {
        for status in [0, 401, 408, 409, 429, 500, 503, 524] {
            XCTAssertEqual(next(.chunk(started, number: 2), status), .again(after: 1, counts: true), "\(status)")
        }
        XCTAssertEqual(next(.chunk(started, number: 2), 0, failures: 3), .again(after: 8, counts: true))
        XCTAssertEqual(next(.chunk(started, number: 2), 0, failures: 6), .again(after: 30, counts: true))
        XCTAssertEqual(next(.chunk(started, number: 2), 0, failures: 7), .failed("Couldn't reach the server. Check your connection, then try again."))
        XCTAssertEqual(next(.finish(started), 409, failures: 7), .again(after: 5, counts: false))
        XCTAssertEqual(next(.whole, 0), .failed("Couldn't reach the server. Check your connection, then try again."), "it may have arrived")
    }

    func testRefusalsAreToldInTheServersWords() {
        let full = "This upload (750 MB) would exceed your storage limit (512 MB of 1 GB used)."
        XCTAssertEqual(next(.start, 413, full), .failed(full))
        XCTAssertEqual(next(.start, 429, "Too many uploads at once."), .failed("Too many uploads at once."))
        XCTAssertEqual(next(.chunk(started, number: 1), 404, "This upload was canceled or has expired."), .failed("This upload was canceled or has expired."))
        XCTAssertEqual(next(.whole, 413, "<html>cloudflare</html>"), .failed("That file is too large for this server."))
        XCTAssertEqual(next(.whole, 403), .failed("You're not allowed to upload here."))
        XCTAssertEqual(next(.whole, 422), .failed("The server refused that file."))
        XCTAssertEqual(next(.whole, 502), .failed("The upload failed. Try again."))
    }

    func testAServerFromBeforeChunksGetsTheWholeFile() {
        XCTAssertEqual(next(.start, 404), .go(.whole))
        XCTAssertEqual(next(.start, 405), .go(.whole))
        XCTAssertEqual(next(.start, 200, "<!DOCTYPE html>"), .go(.whole))
        XCTAssertEqual(next(.start, 404, size: 251 * mb), .failed("This server can't take files over 250 MB until it is updated."))
    }

    func testARunSendsEveryChunkAndRepeatsALostOne() async throws {
        var sent: [ChunkedUpload.Step] = [], pauses: [Double] = [], upload: ChunkedUpload.Started?
        let id = try await ChunkedUpload.run(fileBytes: 40 * mb, started: { upload = $0 }, pause: { pauses.append($0) }) { step in
            sent.append(step)
            switch step {
            case .start: return .answered(status: 200, body: self.startedJSON)
            case .chunk(_, 2) where sent.count == 3: return .unanswered
            case .finish: return .answered(status: 200, body: "5Kx")
            default: return .answered(status: 200, body: "")
            }
        }
        XCTAssertEqual(id, "5Kx")
        XCTAssertEqual(upload, started)
        XCTAssertEqual(pauses, [1])
        XCTAssertEqual(sent, [.start] + [1, 2, 2, 3].map { .chunk(started, number: $0) } + [.finish(started)])
    }

    func testTheRequestsSayWhatTheServerNeeds() throws {
        let endpoint = try XCTUnwrap(ServerEndpoint("rellm.org"))
        let start = try XCTUnwrap(MediaUpload.request(.start, endpoint: endpoint, token: "tok", filename: "Trip.mov", contentType: "video/quicktime", fileBytes: 40 * mb, key: "k"))
        XCTAssertEqual(start.url?.absoluteString, "https://rellm.org/media/uploads")
        XCTAssertEqual(start.value(forHTTPHeaderField: "Upload-Length"), "41943040")
        XCTAssertEqual(start.value(forHTTPHeaderField: "Upload-Key"), "k")
        XCTAssertEqual(start.value(forHTTPHeaderField: "Content-Type"), "video/quicktime")
        XCTAssertEqual(MediaUpload.cancelRequest(started, endpoint: endpoint, token: "tok")?.url?.absoluteString, "https://rellm.org/media/uploads/u/cancel")
    }
}
