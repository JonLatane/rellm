import XCTest

@testable import RellmCore

final class MediaLinkTests: XCTestCase {
    private let known: Set<String> = ["rellm.org", "bullcity.social", "localhost:8000"]

    private func link(_ text: String) -> MediaLink? { URL(string: text).flatMap { MediaLink(url: $0, knownHosts: known) } }

    private func item(_ contentType: String, host: String = "rellm.org") -> MediaItem {
        var media = Rellm_Media()
        media.id = "abc"
        var size = Rellm_MediaSize()
        size.conversion = .original
        size.contentType = contentType
        media.sizes = [size]
        return MediaAdapter(endpoint: ServerEndpoint(host)!).item(media)
    }

    func testEachKindOfFileHasItsOwnLink() {
        XCTAssertEqual(MediaLink.url(for: item("video/mp4"))?.absoluteString, "https://rellm.org/#video-abc")
        XCTAssertEqual(MediaLink.url(for: item("audio/mpeg"))?.absoluteString, "https://rellm.org/#track-abc")
        XCTAssertEqual(MediaLink.url(for: item("image/png"))?.absoluteString, "https://rellm.org/#image-abc")
        XCTAssertEqual(MediaLink.url(for: item("application/pdf", host: "bullcity.social"))?.absoluteString, "https://bullcity.social/#media-abc")
    }

    func testAnotherNetworksFileHasNone() {
        let media = FeedMedia(kind: .video, url: URL(string: "https://files.example/v.mp4")!, previewURL: nil, alt: "")
        XCTAssertNil(MediaLink.url(for: MediaItem(attachment: media, source: FeedSource(kind: .mastodon, host: "mastodon.social"))))
        // Nor a file on a Rellm post that is only an address somewhere else.
        XCTAssertNil(MediaLink.url(for: MediaItem(attachment: media, source: FeedSource(kind: .rellm, host: "rellm.org"))))
    }

    func testALinkMadeHereIsReadBack() {
        for type in ["video/mp4", "audio/mpeg", "image/png", "application/pdf"] {
            let url = MediaLink.url(for: item(type))!
            XCTAssertEqual(AppRoute(url: url, knownHosts: known), .media(host: "rellm.org", id: "abc"), type)
        }
    }

    func testTheWebAppsLinkToAnotherServersItemNamesThatServer() {
        let read = link("https://rellm.org/#video-abc@bullcity.social")
        XCTAssertEqual(read?.host, "bullcity.social")
        XCTAssertEqual(read?.id, "abc")
        XCTAssertEqual(link("http://localhost:8000/#track-a-b_c")?.id, "a-b_c")
        XCTAssertEqual(link("https://RELLM.org#image-abc")?.host, "rellm.org")
    }

    func testAnythingElseIsNotOne() {
        for text in [
            "https://rellm.org/", "https://rellm.org/#comments", "https://rellm.org/#video-", "https://rellm.org/#video", "https://rellm.org/#clip-abc",
            "https://rellm.org/?x=1#video-abc", "https://rellm.org/events#video-abc", "https://rellm.org/#video-a/b", "https://rellm.org/#video-abc@",
            // A server the reader doesn't have is never asked, whether it is the site or the one named.
            "https://elsewhere.example/#video-abc", "https://rellm.org/#video-abc@elsewhere.example",
        ] {
            XCTAssertNil(link(text), text)
        }
    }
}
