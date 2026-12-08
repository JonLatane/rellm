import Foundation

/// The last branding a server gave us, kept on disk so the next launch can paint the right colors, name and tabs
/// immediately -- before (and even without) a network round trip.
struct BrandingCache: Sendable {
    /// Bump when `ServerBranding`'s stored shape changes incompatibly; older entries are then ignored.
    static let schemaVersion = 2

    private struct Entry: Codable {
        var version: Int
        var host: String
        var savedAt: Date
        var branding: ServerBranding
    }

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    private func file(for endpoint: ServerEndpoint) -> URL {
        // One file per server; the host is a validated `[a-z0-9.:-]` string, with ":" swapped for a filename-safe "_".
        directory.appendingPathComponent("branding-\(endpoint.host.replacingOccurrences(of: ":", with: "_")).json")
    }

    func load(for endpoint: ServerEndpoint) -> ServerBranding? {
        guard let data = try? Data(contentsOf: file(for: endpoint)),
            let entry = try? JSONDecoder.cache.decode(Entry.self, from: data),
            entry.version == Self.schemaVersion, entry.host == endpoint.host
        else { return nil }
        return entry.branding
    }

    func save(_ branding: ServerBranding, for endpoint: ServerEndpoint, now: Date = Date()) {
        let entry = Entry(version: Self.schemaVersion, host: endpoint.host, savedAt: now, branding: branding)
        guard let data = try? JSONEncoder.cache.encode(entry) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(for: endpoint), options: .atomic)
    }

    // MARK: Images

    /// Cached image bytes (logos, tab icons) by an arbitrary key.
    func loadImageData(key: String) -> Data? {
        try? Data(contentsOf: imageFile(key: key))
    }

    func saveImageData(_ data: Data, key: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: imageFile(key: key), options: .atomic)
    }

    private func imageFile(key: String) -> URL {
        let safe = String(key.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." ? $0 : "_" })
        return directory.appendingPathComponent("image-\(safe)")
    }
}

extension JSONEncoder {
    fileprivate static var cache: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    fileprivate static var cache: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
