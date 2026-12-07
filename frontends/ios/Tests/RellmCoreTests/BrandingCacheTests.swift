import XCTest

@testable import RellmCore

final class BrandingCacheTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("rellm-cache-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testRoundTripsPerServer() throws {
        let cache = BrandingCache(directory: directory)
        let a = try XCTUnwrap(ServerEndpoint("a.example.com"))
        let b = try XCTUnwrap(ServerEndpoint("localhost:8443"))
        XCTAssertNil(cache.load(for: a))

        var branding = ServerBranding()
        branding.name = "A"
        branding.primaryColor = 0x123456
        cache.save(branding, for: a)
        XCTAssertEqual(cache.load(for: a), branding)
        XCTAssertNil(cache.load(for: b), "another server never sees it")

        branding.name = "B"
        cache.save(branding, for: b)
        XCTAssertEqual(cache.load(for: b)?.name, "B")
        XCTAssertEqual(cache.load(for: a)?.name, "A")
    }

    func testCorruptOrStaleEntriesAreIgnored() throws {
        let cache = BrandingCache(directory: directory)
        let endpoint = try XCTUnwrap(ServerEndpoint("a.example.com"))
        cache.save(ServerBranding(), for: endpoint)
        let file = directory.appendingPathComponent("branding-a.example.com.json")
        try Data("{ not json".utf8).write(to: file)
        XCTAssertNil(cache.load(for: endpoint))

        let stale = #"{"version":0,"host":"a.example.com","savedAt":"2020-01-01T00:00:00Z","branding":{"tabs":{"tabs":[]},"logo":{}}}"#
        try Data(stale.utf8).write(to: file)
        XCTAssertNil(cache.load(for: endpoint))
    }

    func testImageDataKeysCannotEscapeTheDirectory() throws {
        let cache = BrandingCache(directory: directory)
        cache.saveImageData(Data([9]), key: "../../evil/x")
        XCTAssertEqual(cache.loadImageData(key: "../../evil/x"), Data([9]))
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(names.count, 1)
        XCTAssertTrue(names[0].hasPrefix("image-"))
        XCTAssertFalse(names[0].contains("/"))
    }
}
