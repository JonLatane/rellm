import XCTest
@testable import RellmCore

/// The same cases as Android's `VideoStreamTests`.
final class VideoStreamTests: XCTestCase {
    private func item(_ url: String, host: String = "a.example", kind: FeedMediaKind = .video, network: SourceKind = .rellm, loops: Bool = false) -> MediaItem {
        MediaItem(
            attachment: FeedMedia(kind: kind, url: URL(string: url)!, previewURL: nil, alt: "", isLooping: loops), source: FeedSource(kind: network, host: host))
    }

    func testAServersOwnVideoHasAStream() {
        XCTAssertEqual(VideoStream.playlist(of: item("https://a.example/media/x1"), length: 90)?.absoluteString, "https://a.example/media/hls/x1/master.m3u8")
        XCTAssertEqual(VideoStream.playlist(of: item("https://a.example:8443/media/x1?size=large", host: "a.example:8443"), length: 90)?.absoluteString, "https://a.example:8443/media/hls/x1/master.m3u8")
    }

    func testNothingElseDoes() {
        XCTAssertNil(VideoStream.playlist(of: item("https://b.example/media/x1"), length: 90), "another host's file")
        XCTAssertNil(VideoStream.playlist(of: item("https://a.example:8443/media/x1"), length: 90), "another port's")
        XCTAssertNil(VideoStream.playlist(of: item("https://a.example/files/x1"), length: 90))
        XCTAssertNil(VideoStream.playlist(of: item("https://a.example/media/x1", kind: .audio), length: 90))
        XCTAssertNil(VideoStream.playlist(of: item("https://a.example/media/x1", network: .mastodon), length: 90))
        XCTAssertNil(VideoStream.playlist(of: item("https://a.example/media/x1", loops: true), length: 90))
        var webm = item("https://a.example/media/x1")
        webm.contentType = "video/webm"
        XCTAssertNil(VideoStream.playlist(of: webm, length: 90), "never converted, so never streamed")
        XCTAssertEqual(VideoStream.mediaId(of: webm), "x1")
    }

    func testOnlyALongVideoIsStreamed() {
        let video = item("https://a.example/media/x1")
        XCTAssertNil(VideoStream.playlist(of: video, length: nil), "not known yet")
        XCTAssertNil(VideoStream.playlist(of: video, length: 59.9))
        XCTAssertNotNil(VideoStream.playlist(of: video, length: 60))
        XCTAssertNil(VideoStream.playlist(of: video, length: .nan))
        XCTAssertNil(VideoStream.playlist(of: video, length: .infinity))
    }

    func testTheStreamGetsTheServersToken() {
        let url = VideoStream.playlist(of: item("https://a.example/media/x1"), length: 90)!
        XCTAssertEqual(MediaAuthorizer(tokens: ["a.example": "t"]).authorize(url).absoluteString, "https://a.example/media/hls/x1/master.m3u8?authorization=t")
    }

    func testPlayingBeginsWithASecondLoaded() {
        XCTAssertFalse(VideoStream.canBegin(ahead: 0, left: 60))
        XCTAssertFalse(VideoStream.canBegin(ahead: 0.6, left: nil))
        XCTAssertTrue(VideoStream.canBegin(ahead: 1, left: 60))
        XCTAssertTrue(VideoStream.canBegin(ahead: 0.5, left: 0.55), "all there is")
        XCTAssertFalse(VideoStream.canBegin(ahead: .nan, left: 60))
    }
}
