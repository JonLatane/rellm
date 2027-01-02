import XCTest
@testable import RellmCore

final class VideoProcessingTests: XCTestCase {
    private let endpoint = ServerEndpoint("rellm.org")!

    private func sizes(_ type: String, _ conversions: [Rellm_MediaConversion]) -> [Rellm_MediaSize] {
        conversions.map { conversion in
            var size = Rellm_MediaSize()
            size.conversion = conversion
            size.contentType = type
            return size
        }
    }

    private func listed(_ sizes: [Rellm_MediaSize], processed: Bool, url: String? = nil) -> Bool {
        var media = Rellm_Media()
        media.id = "v"
        media.sizes = sizes
        media.processed = processed
        if let url { media.url = url }
        return MediaAdapter(endpoint: endpoint).item(media).isProcessing
    }

    private func posted(_ sizes: [Rellm_MediaSize], processed: Bool?) -> Bool? {
        var media = Rellm_MediaReference()
        media.id = "v"
        media.sizes = sizes
        if let processed { media.processed = processed }
        var post = Rellm_Post()
        post.id = "p"
        post.media = [media]
        guard let attached = RellmAdapter(endpoint: endpoint).post(post).media.first else { return nil }
        XCTAssertEqual(MediaItem(attachment: attached, source: FeedSource(kind: .rellm, host: "rellm.org")).isProcessing, attached.isProcessing)
        return attached.isProcessing
    }

    func testAVideoWithOnlyItsOriginalIsStillProcessing() {
        let original = sizes("video/mp4", [.original])
        XCTAssertTrue(listed(original, processed: false))
        XCTAssertEqual(posted(original, processed: false), true)
    }

    func testAVideoWhoseCopiesAreThereOrWereDeletedIsNot() {
        let original = sizes("video/mp4", [.original])
        XCTAssertFalse(listed(original, processed: true))
        XCTAssertEqual(posted(original, processed: true), false)
        // An edit: the copies are made again while the earlier ones are served.
        let converted = sizes("video/mp4", [.original, .videoPreviewThumbnailMedium])
        XCTAssertFalse(listed(converted, processed: false))
        XCTAssertEqual(posted(converted, processed: false), false)
    }

    func testWhatNoServerConvertsOrSaysNothingOfIsNot() {
        XCTAssertFalse(listed(sizes("video/x-matroska", [.original]), processed: false))
        XCTAssertFalse(listed(sizes("image/png", [.original]), processed: false))
        XCTAssertFalse(listed(sizes("video/mp4", [.original]), processed: false, url: "https://files.example/v.mp4"))
        XCTAssertEqual(posted(sizes("video/mp4", [.original]), processed: nil), false)
    }
}
