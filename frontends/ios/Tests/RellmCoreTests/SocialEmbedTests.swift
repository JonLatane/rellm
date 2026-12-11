import XCTest

@testable import RellmCore

final class SocialEmbedTests: XCTestCase {
    private func src(_ link: String) -> String? { SocialEmbed.from(link: link)?.src.absoluteString }

    func testYouTube() {
        XCTAssertEqual(src("https://www.youtube.com/watch?v=dQw4w9WgXcQ"), "https://www.youtube.com/embed/dQw4w9WgXcQ")
        XCTAssertEqual(src("youtu.be/dQw4w9WgXcQ?t=1m30s"), "https://www.youtube.com/embed/dQw4w9WgXcQ?start=90")
        XCTAssertEqual(src("https://m.youtube.com/shorts/dQw4w9WgXcQ"), "https://www.youtube.com/embed/dQw4w9WgXcQ")
        XCTAssertNil(src("https://youtube.com/@someone"), "a channel has no video")
        XCTAssertNil(src("https://notyoutube.com/watch?v=dQw4w9WgXcQ"))
        XCTAssertEqual(SocialEmbed.from(link: "youtu.be/dQw4w9WgXcQ")?.ratio?.width, 16)
    }

    func testX() {
        XCTAssertEqual(
            src("https://twitter.com/jack/status/20/photo/1"),
            "https://platform.twitter.com/embed/Tweet.html?dnt=true&frame=false&hideCard=false&hideThread=false&lang=en&theme=light&id=20")
        XCTAssertNil(src("https://x.com/jack"))
    }

    func testInstagramFacebookTikTokPinterestLinkedIn() {
        XCTAssertEqual(src("https://www.instagram.com/someone/reel/Cabc_123/"), "https://www.instagram.com/reel/Cabc_123/embed/captioned/")
        XCTAssertNil(src("https://www.instagram.com/someone/"))
        XCTAssertEqual(
            src("https://www.facebook.com/someone/posts/123?x=1#frag"),
            "https://www.facebook.com/plugins/post.php?href=https%3A%2F%2Fwww.facebook.com%2Fsomeone%2Fposts%2F123%3Fx%3D1&show_text=true&width=550")
        XCTAssertTrue(src("https://fb.com/reel/55")?.contains("plugins/video.php") ?? false)
        XCTAssertNil(src("https://www.facebook.com/someone"))
        XCTAssertEqual(src("https://www.tiktok.com/@someone/video/7123456789"), "https://www.tiktok.com/embed/v2/7123456789")
        XCTAssertNil(src("https://vm.tiktok.com/abc"))
        XCTAssertEqual(src("https://uk.pinterest.com/pin/99/sent/?invite_code=x"), "https://assets.pinterest.com/ext/embed.html?id=99")
        XCTAssertEqual(src("https://pinterest.co.uk/pin/99"), "https://assets.pinterest.com/ext/embed.html?id=99")
        XCTAssertNil(src("https://pinterest.someone-else.example/pin/99"))
        XCTAssertNil(src("https://pinterest.xyz/pin/99"), "not a country code")
        XCTAssertNil(src("https://anything.pinterest.example/pin/99"), "a subdomain of someone else's domain")
        XCTAssertEqual(src("https://www.pinterest.com.au/pin/99"), "https://assets.pinterest.com/ext/embed.html?id=99")
        XCTAssertEqual(
            src("https://www.linkedin.com/posts/someone_title-activity-7012345678901234567-AbCd"),
            "https://www.linkedin.com/embed/feed/update/urn:li:activity:7012345678901234567")
        XCTAssertEqual(src("linkedin.com/feed/update/urn:li:share:12"), "https://www.linkedin.com/embed/feed/update/urn:li:share:12")
        XCTAssertNil(src("https://linkedin.com/in/someone"))
    }

    func testNotLinks() {
        XCTAssertNil(src(""))
        XCTAssertNil(src("two words"))
        XCTAssertNil(src("/post/123"))
        XCTAssertNil(src("localhost"))
    }

    func testMarkdownLinksAndDisabledNetworks() {
        let md = "see [a](https://example.com) and [b](https://youtu.be/dQw4w9WgXcQ) and [c](https://twitter.com/a/status/9)"
        XCTAssertEqual(SocialEmbed.fromMarkdown(md).map(\.network), [.youtube, .x])
        XCTAssertEqual(SocialEmbed.first(inMarkdown: md, disabled: [.youtube])?.network, .x)
        XCTAssertNil(SocialEmbed.first(inMarkdown: md, disabled: [.youtube, .x]))
    }
}

final class PostEmbedTests: XCTestCase {
    private func make(_ source: FeedSource, link: String? = nil, content: [RichBlock] = [], quoted: [FeedPost] = [], sensitive: Bool = false) -> FeedPost {
        var post = FeedPost(
            id: "x", sourceId: "x", source: source,
            author: FeedAuthor(id: "u", source: source, name: "u", handle: "@u", avatarURL: nil, profile: nil),
            createdAt: Date(timeIntervalSince1970: 1), title: nil, content: content, sensitive: sensitive)
        post.link = link
        post.quoted = quoted
        return post
    }

    func testARellmPostEmbedsItsLink() {
        let rellm = FeedSource(kind: .rellm, host: "a.example")
        let post = make(rellm, link: "https://youtu.be/dQw4w9WgXcQ")
        XCTAssertEqual(post.socialEmbed(disabled: [])?.network, .youtube)
        XCTAssertNil(post.socialEmbed(disabled: [.youtube]))
        XCTAssertNil(make(rellm, link: "https://example.com").socialEmbed(disabled: []))
        XCTAssertNil(make(rellm, link: "https://youtu.be/dQw4w9WgXcQ", quoted: [post]).socialEmbed(disabled: []), "a quote is the post's one embed")
    }

    func testABlueskyPostEmbedsTheFirstSupportedLinkInItsText() {
        let content: [RichBlock] = [
            .paragraph([.text("look: ", []), .link([.text("a", [])], url: "https://example.com"), .link([.text("b", [])], url: "https://x.com/a/status/5")])
        ]
        let post = make(.bluesky, content: content)
        XCTAssertEqual(post.socialEmbed(disabled: [])?.network, .x)
        XCTAssertNil(post.socialEmbed(disabled: [.x]))
        XCTAssertNil(make(FeedSource(kind: .mastodon, host: "m.example"), content: content).socialEmbed(disabled: []))
    }

    func testASensitivePostEmbedsNothingEvenWithoutMedia() {
        let content: [RichBlock] = [.paragraph([.link([.text("a", [])], url: "https://x.com/a/status/5")])]
        XCTAssertNil(make(.bluesky, content: content, sensitive: true).socialEmbed(disabled: []), "no attachment, so nothing to reveal it by")
        XCTAssertEqual(make(.bluesky, content: content).socialEmbed(disabled: [])?.network, .x)
    }
}

final class VideoAttachmentTests: XCTestCase {
    func testAnAttachedVideoIsAPlayableMediaItem() throws {
        let mastodon = FeedSource(kind: .mastodon, host: "mastodon.world")
        let media = FeedMedia(
            kind: .video, url: try XCTUnwrap(URL(string: "https://files.mastodon.world/v.mp4")),
            previewURL: URL(string: "https://files.mastodon.world/v.png"), alt: "A cat")
        let item = MediaItem(attachment: media, source: mastodon)
        XCTAssertEqual(item.kind, .video)
        XCTAssertEqual(item.fileURL, media.url, "played from where the post says it is")
        XCTAssertEqual(item.thumbnailURL, media.previewURL)
        XCTAssertEqual(item.title, "A cat")
        XCTAssertEqual(MediaItem(attachment: FeedMedia(kind: .video, url: media.url, previewURL: nil, alt: ""), source: mastodon).title, "Untitled video")
        let picture = MediaItem(attachment: FeedMedia(kind: .image, url: media.url, previewURL: nil, alt: ""), source: mastodon)
        XCTAssertEqual(picture.kind, .image)
        XCTAssertEqual(picture.viewURL, media.url, "a photo opens in the gallery at its own address")
        XCTAssertEqual(MediaItem(attachment: FeedMedia(kind: .audio, url: media.url, previewURL: nil, alt: ""), source: mastodon).kind, .audio)
        XCTAssertTrue(item.isExternal, "a federated video never gets a Rellm token")
        XCTAssertEqual(item.id, MediaItem(attachment: media, source: mastodon).id, "the same video keeps its place wherever it shows")
        XCTAssertFalse(MediaItem(attachment: media, source: FeedSource(kind: .rellm, host: "a.example")).isExternal)
    }

    func testAGifvIsALoopingClipAndAVideoIsNot() throws {
        let mastodon = FeedSource(kind: .mastodon, host: "mastodon.world")
        let url = try XCTUnwrap(URL(string: "https://files.mastodon.world/g.mp4"))
        let gif = MediaItem(attachment: FeedMedia(kind: .video, url: url, previewURL: nil, alt: "", isLooping: true), source: mastodon)
        XCTAssertTrue(gif.isLoopingClip)
        XCTAssertEqual(gif.kind, .video)
        XCTAssertFalse(MediaItem(attachment: FeedMedia(kind: .video, url: url, previewURL: nil, alt: ""), source: mastodon).isLoopingClip)
        XCTAssertFalse(MediaItem(attachment: FeedMedia(kind: .audio, url: url, previewURL: nil, alt: "", isLooping: true), source: mastodon).isLoopingClip,
                       "only a video can be a looping clip")
    }

    func testARellmFileKeepsTheLibrarysIdentity() throws {
        let rellm = FeedSource(kind: .rellm, host: "a.example")
        let own = FeedMedia(kind: .video, url: try XCTUnwrap(URL(string: "https://a.example/media/abc123")), previewURL: nil, alt: "")
        let item = MediaItem(attachment: own, source: rellm)
        XCTAssertEqual(item.id, "a.example/abc123", "the Media page's id, so a saved position is shared")
        XCTAssertEqual(item.mediaId, "abc123")
        // Another host's /media/ address, or a sized one, is not that file.
        let foreign = FeedMedia(kind: .video, url: try XCTUnwrap(URL(string: "https://elsewhere.example/media/abc123")), previewURL: nil, alt: "")
        XCTAssertEqual(MediaItem(attachment: foreign, source: rellm).id, "attachment/https://elsewhere.example/media/abc123")
        let nested = FeedMedia(kind: .video, url: try XCTUnwrap(URL(string: "https://a.example/media/abc123/extra")), previewURL: nil, alt: "")
        XCTAssertTrue(MediaItem(attachment: nested, source: rellm).id.hasPrefix("attachment/"))
        XCTAssertTrue(MediaItem(attachment: own, source: FeedSource(kind: .mastodon, host: "a.example")).id.hasPrefix("attachment/"))
    }
}
