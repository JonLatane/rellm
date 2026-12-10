import SwiftUI
import UIKit

/// One paragraph's worth of inline content as a single `Text`, so it wraps and selects like any other text: styled
/// runs, links (web links open in the browser, mentions open the person's profile), and Mastodon custom emoji drawn
/// inline.
struct RichInlineText: View {
    let inlines: [RichInline]
    var weight: Font.Weight? = nil
    @ObservedObject private var emoji = EmojiStore.shared
    @Environment(\.appTheme) private var theme

    init(_ inlines: [RichInline], weight: Font.Weight? = nil) {
        self.inlines = inlines
        self.weight = weight
    }

    var body: some View {
        let _ = emoji.revision  // redraw when an emoji lands
        if Self.hasImage(inlines) {
            let segments = Self.segments(inlines, link: nil)
            if Self.onlyImages(segments) {
                // A row of badges: the pictures sit side by side and wrap, as in a README.
                FlowLayout(spacing: 4, lineSpacing: 4) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        if case .image(let url, let alt, let link) = segment { InlineImageView(url: url, alt: alt, link: link) }
                    }
                }
            } else {
            // Text can't hold a remote image, so a run with images is stacked: its text runs between the pictures.
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(Self.segments(inlines, link: nil).enumerated()), id: \.offset) { _, segment in
                    switch segment {
                    case .text(let run):
                        build(run, link: nil).fixedSize(horizontal: false, vertical: true)
                    case .image(let url, let alt, let link):
                        InlineImageView(url: url, alt: alt, link: link)
                    }
                }
            }
            }
        } else {
            build(inlines, link: nil)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private enum Segment {
        case text([RichInline])
        case image(url: String, alt: String, link: String?)
    }

    /// Whether the pictures are all there is (blank text between them doesn't count): they can then flow like words.
    private static func onlyImages(_ segments: [Segment]) -> Bool {
        segments.allSatisfy { segment in
            switch segment {
            case .image: return true
            case .text(let run):
                return run.allSatisfy { inline in
                    if case .text(let string, _) = inline { return string.allSatisfy(\.isWhitespace) }
                    return false
                }
            }
        }
    }

    private static func hasImage(_ inlines: [RichInline]) -> Bool {
        inlines.contains { inline in
            switch inline {
            case .image: return true
            case .link(let children, _): return hasImage(children)
            default: return false
            }
        }
    }

    /// `inlines` split at its images; an image inside a link keeps the link, and the link's text around it stays linked.
    private static func segments(_ inlines: [RichInline], link: String?) -> [Segment] {
        var result: [Segment] = []
        var run: [RichInline] = []
        func flush() {
            if !run.isEmpty { result.append(.text(run)); run = [] }
        }
        for inline in inlines {
            switch inline {
            case .image(let url, let alt):
                flush()
                result.append(.image(url: url, alt: alt, link: link))
            case .link(let children, let url) where hasImage(children):
                flush()
                result.append(contentsOf: segments(children, link: url))
            default:
                run.append(link.map { RichInline.link([inline], url: $0) } ?? inline)
            }
        }
        flush()
        return result
    }

    private func build(_ inlines: [RichInline], link: URL?) -> Text {
        var result = Text("")
        for inline in inlines { result = result + piece(inline, link: link) }
        return result
    }

    private func piece(_ inline: RichInline, link: URL?) -> Text {
        switch inline {
        case .text(let string, let style):
            return Text(attributed(string, style: style, link: link))
        case .link(let children, let url):
            return build(children, link: URL(string: url))
        case .mention(let label, let profile):
            return Text(attributed(label, style: [.bold], link: profile.url))
        case .hashtag(let tag):
            return Text(attributed("#" + tag, style: [], link: nil)).foregroundColor(theme.accent)
        case .emoji(let shortcode, let url):
            if let url = URL(string: url), let image = emoji.image(for: url) {
                return Text(Image(uiImage: image))
            }
            return Text(":\(shortcode):").foregroundColor(.secondary)
        case .image(_, let alt):
            return Text(alt)  // only reached for images `body` didn't split out
        case .lineBreak:
            return Text("\n")
        }
    }

    private func attributed(_ string: String, style: RichStyle, link: URL?) -> AttributedString {
        var text = AttributedString(string)
        var intent = InlinePresentationIntent()
        if style.contains(.bold) { intent.insert(.stronglyEmphasized) }
        if style.contains(.italic) { intent.insert(.emphasized) }
        if style.contains(.strikethrough) { intent.insert(.strikethrough) }
        if style.contains(.code) { intent.insert(.code) }
        if !intent.isEmpty { text.inlinePresentationIntent = intent }
        if let link { text.link = link }
        if let weight, !style.contains(.bold) { text.font = .body.weight(weight) }
        return text
    }
}

/// Formatted content (Rellm Markdown, Mastodon HTML, Bluesky text), drawn natively.
struct RichBlocksView: View {
    let blocks: [RichBlock]
    var compact = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                row(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func row(_ block: RichBlock) -> some View {
        switch block {
        case .paragraph(let inlines):
            RichInlineText(inlines)
        case .heading(let level, let inlines):
            RichInlineText(inlines, weight: .bold)
                .font(level <= 1 ? .title2 : level == 2 ? .title3 : .headline)
        case .quote(let inner):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(theme.accent.opacity(0.5)).frame(width: 3)
                RichBlocksView(blocks: inner, compact: true).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(start + index)." : "•").foregroundStyle(.secondary)
                        RichBlocksView(blocks: item, compact: true)
                    }
                }
            }
        case .code(_, let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text).font(.system(.callout, design: .monospaced)).padding(10)
            }
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        case .rule:
            Divider()
        case .table(let rows):
            RichTableView(rows: rows)
        case .image(let url, let alt):
            InlineImageView(url: url, alt: alt, link: nil, fullWidth: true)
        }
    }
}

private struct LoadsRemoteImagesKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// Whether images in the content load by themselves. Off for messages, which anyone can send: an image there is
    /// fetched only when the reader taps it, so opening a conversation tells no third party's server that it was opened.
    var loadsRemoteImages: Bool {
        get { self[LoadsRemoteImagesKey.self] }
        set { self[LoadsRemoteImagesKey.self] = newValue }
    }
}

/// An image in the middle of text or a table cell: bounded in size, the alt text while loading fails, and a link when it
/// sits inside one.
struct InlineImageView: View {
    let url: String
    let alt: String
    let link: String?
    /// A picture of its own (a block) uses the width; one in a line of text or a table cell stays small.
    var fullWidth = false
    @Environment(\.loadsRemoteImages) private var loadsAutomatically
    /// The address the reader tapped to load: a different one (the content was edited under this view) needs a new tap.
    @State private var approvedURL: String?

    var body: some View {
        if loadsAutomatically || approvedURL == url {
            if let target = link.flatMap(URL.init(string:)) {
                Link(destination: target) { image }
            } else {
                image
            }
        } else if URL(string: url) != nil {
            // Loading is its own control, never inside the link: tapping it must not also open the destination.
            Button { approvedURL = url } label: {
                Label(alt.isEmpty ? "Load image" : "Load image: \(alt)", systemImage: "photo")
                    .font(.footnote)
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder private var image: some View {
        if let url = URL(string: url) {
            RemoteImageView(url: url, alt: alt)
                .frame(maxWidth: fullWidth ? .infinity : 260, maxHeight: fullWidth ? nil : 260, alignment: .leading)
                .accessibilityLabel(alt.isEmpty ? "Image" : alt)
        }
    }
}

/// An image from the web that may be SVG (a shields.io badge): fetched, and an SVG drawn by `SVGImageRenderer` (`AsyncImage`
/// can't read SVG, so a badge showed only its alt text). Shown no larger than its own size, so a badge stays a badge.
struct RemoteImageView: View {
    let url: URL
    let alt: String
    @State private var phase: Phase = .loading

    private enum Phase {
        case loading, failed
        case loaded(UIImage)
    }

    var body: some View {
        Group {
            switch phase {
            case .loaded(let image):
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: image.size.width, maxHeight: image.size.height)
            case .failed:
                Text(alt.isEmpty ? "Image" : alt).font(.footnote).foregroundStyle(.secondary)
            case .loading:
                ProgressView()
            }
        }
        .task(id: url) {
            // A new address starts over (the view may be reused for another image), and an answer for an address that is no
            // longer this view's -- a cancelled task -- is dropped.
            phase = .loading
            let image = await RemoteImageCache.shared.image(for: url)
            guard !Task.isCancelled else { return }
            if let image { phase = .loaded(image) } else { phase = .failed }
        }
    }
}

/// Downloaded images by address (SVGs already drawn), shared by every view that shows them.
@MainActor
final class RemoteImageCache {
    static let shared = RemoteImageCache()
    private let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 150
        cache.totalCostLimit = 48 * 1024 * 1024   // bytes of decoded pixels
        return cache
    }()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    /// The most a download may be: a post can point at anything, and a picture in a post is never this big.
    private static let maxDownload = 8 * 1024 * 1024

    func image(for url: URL) async -> UIImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        if let running = inFlight[url] { return await running.value }
        let task = Task<UIImage?, Never> {
            guard url.scheme == "https" || url.scheme == "http", let (bytes, response) = try? await URLSession.shared.bytes(from: url) else { return nil }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            // Refused by the size it announces, and cut off at the limit if it announces none or lies.
            if response.expectedContentLength > Int64(Self.maxDownload) { return nil }
            var data = Data()
            do {
                for try await byte in bytes {
                    data.append(byte)
                    if data.count > Self.maxDownload { return nil }
                }
            } catch { return nil }
            let isSVG = response.mimeType?.contains("svg") == true || SVGDocument.looksLikeSVG(data)
            // (The drawing is the slow part; off the main actor.)
            return await Task.detached(priority: .userInitiated) {
                isSVG ? SVGImageRenderer.image(from: data) : UIImage(data: data)
            }.value
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image {
            cache.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
        }
        return image
    }
}

/// A table (HTML or pipe), as a grid with hairlines and bold header cells. Wider than the screen, it scrolls sideways
/// rather than squeezing its columns to nothing.
struct RichTableView: View {
    let rows: [[RichTableCell]]
    @Environment(\.appTheme) private var theme

    private var columns: Int { rows.map(\.count).max() ?? 0 }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            cell(column < row.count ? row[column] : nil, striped: rowIndex % 2 == 1)
                        }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.35), lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private func cell(_ cell: RichTableCell?, striped: Bool) -> some View {
        Group {
            if let cell {
                RichInlineText(cell.content, weight: cell.isHeader ? .bold : nil)
                    .multilineTextAlignment(cell.alignment == .center ? .center : cell.alignment == .trailing ? .trailing : .leading)
                    .frame(minWidth: 60, maxWidth: 260, alignment: cell.alignment == .center ? .center : cell.alignment == .trailing ? .trailing : .leading)
            } else {
                Color.clear.frame(width: 60, height: 1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(cell?.isHeader == true ? theme.accent.opacity(0.14) : striped ? Color.secondary.opacity(0.07) : Color.clear)
        .overlay(Rectangle().stroke(Color.secondary.opacity(0.25), lineWidth: 0.5))
    }
}
