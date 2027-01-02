import Foundation

/// How a file reaches a server's media: in one request (`POST /media`) if it is small, else in chunks (`protos/rellm.proto`,
/// *HTTP-based media endpoints*), since a CDN refuses large requests. What is sent, in which order, and what follows from each answer;
/// the app does the sending. Twins: the web app's `Shared.Uploads.Chunks` and Android's `ChunkedUpload`. Keep the three, and their
/// tests, in step.
enum ChunkedUpload {
    /// What the server said about an upload it started.
    struct Started: Decodable, Equatable, Sendable {
        var uploadId: String
        var chunkBytes: Int64
        var chunkCount: Int

        enum CodingKeys: String, CodingKey {
            case uploadId = "upload_id", chunkBytes = "chunk_bytes", chunkCount = "chunk_count"
        }
    }

    enum Step: Equatable, Sendable {
        /// The file in one request.
        case whole
        case start
        /// Chunk `number`, from 1.
        case chunk(Started, number: Int)
        case finish(Started)
    }

    enum Answer: Equatable, Sendable {
        case answered(status: Int, body: String)
        /// No answer: the connection failed.
        case unanswered
    }

    enum Next: Equatable, Sendable {
        case go(Step)
        /// The same step again, after so many seconds. `counts`: whether it was a failure (as opposed to "still working on it").
        case again(after: Double, counts: Bool)
        case done(mediaId: String)
        case failed(String)
    }

    struct Refused: Error, Equatable { var message: String }

    /// Files up to this size go in one request, as they always have. Larger ones may not get through a CDN that way.
    static let wholeFileBytes: Int64 = 32 * 1024 * 1024
    /// The most a server takes in one request.
    static let singleRequestBytes: Int64 = 250 * 1024 * 1024
    /// How many failures in a row end an upload: with the pauses between them, about two minutes without a connection.
    static let maxFailures = 8

    static func firstStep(fileBytes: Int64) -> Step { fileBytes > wholeFileBytes ? .start : .whole }

    /// Where chunk `number` starts and ends in the file.
    static func range(_ started: Started, fileBytes: Int64, number: Int) -> Range<Int64> {
        let from = Int64(number - 1) * started.chunkBytes
        return from..<max(from, min(fileBytes, from + started.chunkBytes))
    }

    static func path(_ step: Step) -> String {
        switch step {
        case .whole: return "/media"
        case .start: return "/media/uploads"
        case .chunk(let started, let number): return "/media/uploads/\(started.uploadId)/chunks/\(number)"
        case .finish(let started): return "/media/uploads/\(started.uploadId)/finish"
        }
    }

    static func cancelPath(_ started: Started) -> String { "/media/uploads/\(started.uploadId)/cancel" }

    /// How many of the file's bytes are there when `sent` bytes of the current step are.
    static func bytesSent(_ step: Step, fileBytes: Int64, sent: Int64) -> Int64 {
        switch step {
        case .whole: return min(fileBytes, sent)
        case .start: return 0
        case .chunk(let started, let number):
            let range = range(started, fileBytes: fileBytes, number: number)
            return min(range.upperBound, range.lowerBound + sent)
        case .finish: return fileBytes
        }
    }

    /// What to do about the answer to `step`, after `failures` failures of it in a row.
    static func next(fileBytes: Int64, step: Step, failures: Int, answer: Answer) -> Next {
        guard case .answered(let status, let body) = answer else {
            // A whole file may have arrived: sending it again could make a second copy.
            return step == .whole ? .failed(reason(status: 0, body: "")) : retry(failures: failures, status: 0, body: "")
        }
        let isOK = (200..<300).contains(status)
        switch step {
        case .whole:
            return isOK ? .done(mediaId: mediaId(body)) : .failed(reason(status: status, body: body))
        case .start:
            if isOK {
                guard let started = try? JSONDecoder().decode(Started.self, from: Data(body.utf8)), started.chunkBytes > 0, started.chunkCount > 0 else {
                    return withoutChunks(fileBytes: fileBytes)
                }
                return .go(.chunk(started, number: 1))
            }
            if status == 404 || status == 405 { return withoutChunks(fileBytes: fileBytes) }
            if status == 429 { return .failed(reason(status: status, body: body)) }
            return retry(failures: failures, status: status, body: body)
        case .chunk(let started, let number):
            guard isOK else { return retry(failures: failures, status: status, body: body) }
            return .go(number < started.chunkCount ? .chunk(started, number: number + 1) : .finish(started))
        case .finish:
            if isOK { return .done(mediaId: mediaId(body)) }
            // An earlier request, cut off on its way back, is still at it.
            if status == 409 { return .again(after: 5, counts: false) }
            return retry(failures: failures, status: status, body: body)
        }
    }

    /// Takes a file through every step and answers its media ID. `send` makes one request (with a fresh access token each time: a
    /// large upload outlives one); what it throws ends the upload. `started` hears of the upload once the server has one.
    static func run(
        fileBytes: Int64,
        started: (Started) -> Void = { _ in },
        pause: (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
        send: (Step) async throws -> Answer
    ) async throws -> String {
        var step = firstStep(fileBytes: fileBytes)
        var failures = 0
        while true {
            try Task.checkCancellation()
            switch next(fileBytes: fileBytes, step: step, failures: failures, answer: try await send(step)) {
            case .go(let following):
                if step == .start, case .chunk(let upload, _) = following { started(upload) }
                step = following
                failures = 0
            case .again(let after, let counts):
                if counts { failures += 1 }
                try await pause(after)
            case .done(let mediaId): return mediaId
            case .failed(let message): throw Refused(message: message)
            }
        }
    }

    private static func mediaId(_ body: String) -> String { body.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A server from before it took chunks.
    private static func withoutChunks(fileBytes: Int64) -> Next {
        fileBytes <= singleRequestBytes ? .go(.whole) : .failed("This server can't take files over 250 MB until it is updated.")
    }

    /// 401: the next try gets a fresh access token.
    private static func retry(failures: Int, status: Int, body: String) -> Next {
        guard status == 0 || status >= 500 || [401, 408, 409, 429].contains(status), failures + 1 < maxFailures else {
            return .failed(reason(status: status, body: body))
        }
        return .again(after: min(30, pow(2, Double(failures))), counts: true)
    }

    /// The server's own words if it gave any (a CDN's error page isn't), else what the status means.
    static func reason(status: Int, body: String) -> String {
        let words = body.trimmingCharacters(in: .whitespacesAndNewlines)
        switch status {
        case 0: return "Couldn't reach the server. Check your connection, then try again."
        case _ where !words.isEmpty && words.count <= 300 && !words.hasPrefix("<") && !words.hasPrefix("{"): return words
        case 413: return "That file is too large for this server."
        case 401, 403: return "You're not allowed to upload here."
        case ..<500: return "The server refused that file."
        default: return "The upload failed. Try again."
        }
    }
}
