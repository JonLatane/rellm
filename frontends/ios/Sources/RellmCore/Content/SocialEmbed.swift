import Foundation

/// The networks whose post links the app embeds (Elm's `SocialMediaEmbed`: Facebook, Instagram, LinkedIn, Pinterest, TikTok, X,
/// YouTube). Each is switched on or off in Settings ("Embed ... Links").
enum EmbedNetwork: String, CaseIterable, Codable, Sendable, Identifiable {
    case facebook, instagram, linkedin, pinterest, tiktok, x, youtube
    var id: String { rawValue }

    /// The name the Settings switch gives it ("Embed X (Twitter) Links").
    var title: String {
        switch self {
        case .facebook: return "Facebook"
        case .instagram: return "Instagram"
        case .linkedin: return "LinkedIn"
        case .pinterest: return "Pinterest"
        case .tiktok: return "TikTok"
        case .x: return "X (Twitter)"
        case .youtube: return "YouTube"
        }
    }
}

/// One embedded post: the network's own embed page, shown in a web view -- a port of the web app's `SocialMediaEmbed` (itself a
/// port of `react-social-media-embed`), whose per-network modules recognize a pasted link and name the page to frame. Only a link to
/// a piece of content embeds (a profile or channel link is `nil`).
struct SocialEmbed: Equatable, Sendable {
    var network: EmbedNetwork
    /// The page the web view loads.
    var src: URL
    var title: String
    /// The widest the embed gets (the library's per-network placeholder width).
    var maxWidth: Double
    /// The starting height of a post's frame (the embed reports its real one; a video keeps `ratio`).
    var height: Double
    /// A video's shape (width, height): the box keeps it at any width.
    var ratio: (width: Double, height: Double)?
    /// The post on the network itself, which is what the placeholder (and a failed embed) links to.
    var link: URL
    var linkText: String

    static func == (a: SocialEmbed, b: SocialEmbed) -> Bool {
        a.network == b.network && a.src == b.src && a.link == b.link && a.height == b.height && a.maxWidth == b.maxWidth
            && a.ratio?.width == b.ratio?.width && a.ratio?.height == b.ratio?.height
    }

    /// The embed for a link, if it is a post on one of the supported networks. The scheme is optional (`youtu.be/abc` works).
    static func from(link raw: String) -> SocialEmbed? {
        guard let link = ParsedLink(raw) else { return nil }
        return YouTube.make(link) ?? X.make(link) ?? Instagram.make(link) ?? Facebook.make(link) ?? TikTok.make(link) ?? Pinterest.make(link)
            ?? LinkedIn.make(link)
    }

    /// The embeds for the Markdown links (`[label](href)`) in `markdown`, in order.
    static func fromMarkdown(_ markdown: String) -> [SocialEmbed] {
        markdown.components(separatedBy: "](").dropFirst().compactMap { piece in
            piece.components(separatedBy: ")").first.flatMap { from(link: $0) }
        }
    }

    /// The first embed among `markdown`'s links that the reader hasn't switched off.
    static func first(inMarkdown markdown: String, disabled: Set<EmbedNetwork>) -> SocialEmbed? {
        fromMarkdown(markdown).first { !disabled.contains($0.network) }
    }

    // MARK: Links

    /// A link picked apart: `host` lowercased without a leading `www.`, the path's non-empty segments (percent-decoded), the
    /// query, and the link as an absolute `http(s)` URL.
    struct ParsedLink {
        var raw: String
        var host: String
        var segments: [String]
        var query: [(String, String)]

        init?(_ rawLink: String) {
            let trimmed = rawLink.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.contains(" "), !trimmed.hasPrefix("/") else { return nil }
            let lower = trimmed.lowercased()
            let withScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://") ? trimmed : "https://" + trimmed
            guard let components = URLComponents(string: withScheme), let rawHost = components.host, !rawHost.isEmpty else { return nil }
            var host = rawHost.lowercased()
            if host.hasPrefix("www.") { host.removeFirst(4) }
            guard host.contains(".") else { return nil }
            self.raw = withScheme
            self.host = host
            segments = components.percentEncodedPath.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
            query = (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        }

        /// Whether the link is on `domain` or a subdomain of it (`m.youtube.com` is on `youtube.com`; `notyoutube.com` isn't).
        func isOn(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        func param(_ key: String) -> String? { query.first { $0.0 == key }?.1 }
        func segments(after marker: String) -> [String]? { segments.firstIndex(of: marker).map { Array(segments[($0 + 1)...]) } }
        var url: URL? { URL(string: raw) }
    }

    fileprivate static func isDigits(_ s: String) -> Bool { !s.isEmpty && s.allSatisfy { $0.isASCII && $0.isNumber } }
    fileprivate static func isSlug(_ s: String) -> Bool { !s.isEmpty && s.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "_" || $0 == "-" } }

    // MARK: Networks

    private enum YouTube {
        static func make(_ link: ParsedLink) -> SocialEmbed? {
            if link.isOn("youtu.be") {
                return link.segments.first.flatMap { embed(link, $0) }
            }
            guard link.isOn("youtube.com") || link.isOn("youtube-nocookie.com") else { return nil }
            if let id = link.param("v") { return embed(link, id) }
            if link.segments.count == 2, ["shorts", "embed", "live", "v"].contains(link.segments[0]) { return embed(link, link.segments[1]) }
            return nil
        }

        static func embed(_ link: ParsedLink, _ id: String) -> SocialEmbed? {
            guard id.count == 11, isSlug(id) else { return nil }
            let start = ["start", "t"].compactMap { link.param($0).flatMap(parseSeconds) }.first ?? 0
            var src = "https://www.youtube.com/embed/" + id
            if start > 0 { src += "?start=\(start)" }
            guard let url = URL(string: src), let target = link.url else { return nil }
            return SocialEmbed(
                network: .youtube, src: url, title: "YouTube video", maxWidth: 640, height: 360, ratio: (16, 9), link: target,
                linkText: "Watch on YouTube")
        }

        /// `90`, `90s`, `1m30s`, `1h2m3s`.
        static func parseSeconds(_ raw: String) -> Int? {
            if isDigits(raw) { return Int(raw) }
            var total = 0
            var pending: Int?
            for c in raw.lowercased() {
                if c.isASCII, let digit = c.wholeNumberValue {
                    // (Capped so a long run of digits can't overflow.)
                    let next = (pending ?? 0) * 10 + digit
                    guard next < 10_000_000 else { return nil }
                    pending = next
                } else {
                    guard let n = pending else { return nil }
                    switch c {
                    case "h": total += n * 3600
                    case "m": total += n * 60
                    case "s": total += n
                    default: return nil
                    }
                    pending = nil
                }
            }
            return pending == nil && !raw.isEmpty ? total : nil
        }
    }

    private enum X {
        static func make(_ link: ParsedLink) -> SocialEmbed? {
            guard link.isOn("x.com") || link.isOn("twitter.com"), let id = idAfterStatus(link.segments) else { return nil }
            guard let url = URL(string: "https://platform.twitter.com/embed/Tweet.html?dnt=true&frame=false&hideCard=false&hideThread=false&lang=en&theme=light&id=" + id),
                let target = link.url
            else { return nil }
            return SocialEmbed(network: .x, src: url, title: "Post on X", maxWidth: 550, height: 350, ratio: nil, link: target, linkText: "View post on X")
        }

        static func idAfterStatus(_ segments: [String]) -> String? {
            var rest = segments[...]
            while rest.count >= 2 {
                let marker = rest.first!
                let id = rest[rest.startIndex + 1]
                if (marker == "status" || marker == "statuses") && isDigits(id) { return id }
                rest = rest.dropFirst()
            }
            return nil
        }
    }

    private enum Instagram {
        static func make(_ link: ParsedLink) -> SocialEmbed? {
            guard link.isOn("instagram.com") else { return nil }
            switch link.segments.count {
            case 2: return embed(link, link.segments[0], link.segments[1])
            case 3: return embed(link, link.segments[1], link.segments[2])
            default: return nil
            }
        }

        static func embed(_ link: ParsedLink, _ kind: String, _ shortcode: String) -> SocialEmbed? {
            guard isSlug(shortcode) else { return nil }
            let path: String
            switch kind {
            case "p": path = "p"
            case "reel", "reels": path = "reel"
            case "tv": path = "tv"
            default: return nil
            }
            guard let url = URL(string: "https://www.instagram.com/\(path)/\(shortcode)/embed/captioned/"), let target = link.url else { return nil }
            return SocialEmbed(
                network: .instagram, src: url, title: "Instagram post", maxWidth: 540, height: 600, ratio: nil, link: target,
                linkText: "View post on Instagram")
        }
    }

    private enum Facebook {
        static func make(_ link: ParsedLink) -> SocialEmbed? {
            guard link.isOn("facebook.com") || link.isOn("fb.com"), let isVideo = kind(link) else { return nil }
            let href = canonicalHref(link)
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            guard let encoded = href.addingPercentEncoding(withAllowedCharacters: allowed),
                let url = URL(string: "https://www.facebook.com/plugins/\(isVideo ? "video" : "post").php?href=\(encoded)&show_text=true&width=550"),
                let target = URL(string: href)
            else { return nil }
            return SocialEmbed(
                network: .facebook, src: url, title: "Facebook post", maxWidth: 550, height: 500, ratio: nil, link: target,
                linkText: "View post on Facebook")
        }

        /// `true` for a video, `false` for a post, `nil` for a link with nothing to embed (a page or profile).
        static func kind(_ link: ParsedLink) -> Bool? {
            let s = link.segments
            func has(_ x: String) -> Bool { s.contains(x) }
            if has("videos") || has("reel") || has("reels") { return true }
            if has("watch") { return link.param("v") != nil ? true : nil }
            if has("posts") || has("photos") || has("photo") || has("permalink") || has("activity") { return false }
            if has("share") {
                // facebook.com/share/p/…, /share/v/…, /share/r/…
                guard let after = link.segments(after: "share"), after.count >= 2 else { return nil }
                return after[0] == "v" || after[0] == "r"
            }
            if let first = s.first, ["story.php", "photo.php", "permalink.php"].contains(first) {
                return link.param("story_fbid") != nil || link.param("fbid") != nil ? false : nil
            }
            return nil
        }

        /// `https://www.facebook.com/…`: the same path and query on Facebook's canonical host, minus any `#fragment`.
        static func canonicalHref(_ link: ParsedLink) -> String {
            let afterScheme = link.raw.components(separatedBy: "://").dropFirst().joined(separator: "://")
            let afterHost = afterScheme.components(separatedBy: "/").dropFirst().joined(separator: "/")
            return "https://www.facebook.com/" + (afterHost.components(separatedBy: "#").first ?? "")
        }
    }

    private enum TikTok {
        static func make(_ link: ParsedLink) -> SocialEmbed? {
            guard link.isOn("tiktok.com") else { return nil }
            let s = link.segments
            let id: String
            if s.count == 3, s[0].hasPrefix("@"), s[1] == "video", isDigits(s[2]) {
                id = s[2]
            } else if s.count == 3, s[0] == "embed", s[1] == "v2", isDigits(s[2]) {
                id = s[2]
            } else {
                return nil
            }
            guard let url = URL(string: "https://www.tiktok.com/embed/v2/" + id), let target = link.url else { return nil }
            return SocialEmbed(
                network: .tiktok, src: url, title: "TikTok video", maxWidth: 480, height: 739, ratio: nil, link: target,
                linkText: "View post on TikTok")
        }
    }

    private enum Pinterest {
        static func make(_ link: ParsedLink) -> SocialEmbed? {
            guard isPinterestHost(link.host), let after = link.segments(after: "pin"), let id = after.first, isSlug(id) else { return nil }
            guard let url = URL(string: "https://assets.pinterest.com/ext/embed.html?id=" + id), let target = link.url else { return nil }
            return SocialEmbed(
                network: .pinterest, src: url, title: "Pinterest pin", maxWidth: 550, height: 500, ratio: nil, link: target,
                linkText: "View post on Pinterest")
        }

        /// `pinterest.com`, `uk.pinterest.com`, `pinterest.co.uk`, `pinterest.de`, ...: "pinterest" as the registrable name directly
        /// before `com`, a two-letter country code, or `co`/`com` + a country code. Never `pinterest.xyz` or `x.pinterest.example`.
        static func isPinterestHost(_ host: String) -> Bool {
            let parts = Array(host.lowercased().split(separator: ".").reversed()).map(String.init)
            func isCountryCode(_ s: String) -> Bool { s.count == 2 && s.allSatisfy { $0 >= "a" && $0 <= "z" } }
            if parts.count >= 2, parts[0] == "com" || isCountryCode(parts[0]), parts[1] == "pinterest" { return true }
            if parts.count >= 3, isCountryCode(parts[0]), parts[1] == "co" || parts[1] == "com", parts[2] == "pinterest" { return true }
            return false
        }
    }

    private enum LinkedIn {
        static func make(_ link: ParsedLink) -> SocialEmbed? {
            guard link.isOn("linkedin.com") else { return nil }
            let s = link.segments
            let urn: String?
            if s.count >= 4, s[0] == "embed", s[1] == "feed", s[2] == "update" {
                urn = validUrn(s[3])
            } else if s.count >= 3, s[0] == "feed", s[1] == "update" {
                urn = validUrn(s[2])
            } else if s.count == 2, s[0] == "posts" {
                urn = urnFromSlug(s[1])
            } else {
                urn = nil
            }
            guard let urn, let url = URL(string: "https://www.linkedin.com/embed/feed/update/" + urn), let target = link.url else { return nil }
            return SocialEmbed(
                network: .linkedin, src: url, title: "LinkedIn post", maxWidth: 550, height: 500, ratio: nil, link: target,
                linkText: "View post on LinkedIn")
        }

        /// `urn:li:{share|ugcPost|activity}:{digits}`.
        static func validUrn(_ urn: String) -> String? {
            let parts = urn.components(separatedBy: ":")
            guard parts.count == 4, parts[0] == "urn", parts[1] == "li", ["share", "ugcPost", "activity"].contains(parts[2]), isDigits(parts[3]) else { return nil }
            return urn
        }

        /// `someone_post-title-activity-7012345678901234567-AbCd`: the post id follows `activity`/`share`/`ugcPost`.
        static func urnFromSlug(_ slug: String) -> String? {
            let parts = slug.components(separatedBy: "-")
            for i in parts.indices.dropLast() where ["activity", "share", "ugcPost"].contains(parts[i]) && isDigits(parts[i + 1]) {
                return "urn:li:\(parts[i]):\(parts[i + 1])"
            }
            return nil
        }
    }
}

// MARK: - Which post embeds what

extension RichBlock {
    /// Every link's address in the block, in order (what a Bluesky post's embed is picked from).
    var linkURLs: [String] {
        switch self {
        case .paragraph(let inlines), .heading(_, let inlines): return RichBlock.linkURLs(in: inlines)
        case .quote(let blocks): return blocks.flatMap(\.linkURLs)
        case .list(_, _, let items): return items.flatMap { $0.flatMap(\.linkURLs) }
        case .table(let rows): return rows.flatMap { $0.flatMap { RichBlock.linkURLs(in: $0.content) } }
        case .code, .rule, .image: return []
        }
    }

    fileprivate static func linkURLs(in inlines: [RichInline]) -> [String] {
        inlines.flatMap { inline -> [String] in
            if case .link(let children, let url) = inline { return [url] + linkURLs(in: children) }
            return []
        }
    }
}

extension FeedPost {
    /// The post a top-level post embeds, as the web app's `QuotedLink.socialEmbedView`: a Rellm post's `link`, or the first link in a
    /// Bluesky post's text (or its link card) to a supported network -- unless the reader switched that network off. Mastodon posts
    /// embed nothing, nor does a post that quotes another, nor one the author marked sensitive (its media sits behind a reveal notice the embed would sidestep, and a
    /// labeled post with only a link card has nothing to reveal it by).
    func socialEmbed(disabled: Set<EmbedNetwork>) -> SocialEmbed? {
        guard quoted.isEmpty, !sensitive else { return nil }
        let candidates: [String]
        switch source.kind {
        case .rellm: candidates = link.map { [$0] } ?? []
        case .bluesky: candidates = content.flatMap(\.linkURLs) + (card.map { [$0.url.absoluteString] } ?? [])
        case .mastodon: candidates = []
        }
        return candidates.lazy.compactMap { SocialEmbed.from(link: $0) }.first { !disabled.contains($0.network) }
    }
}
