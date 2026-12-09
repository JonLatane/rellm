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
        } else {
            build(inlines, link: nil)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private enum Segment {
        case text([RichInline])
        case image(url: String, alt: String, link: String?)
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
            .blocksTabSwipe()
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
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFit()
                case .failure: Text(alt.isEmpty ? "Image" : alt).font(.footnote).foregroundStyle(.secondary)
                default: ProgressView()
                }
            }
            .frame(maxWidth: fullWidth ? .infinity : 260, maxHeight: fullWidth ? nil : 260, alignment: .leading)
            .accessibilityLabel(alt.isEmpty ? "Image" : alt)
        }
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
        .blocksTabSwipe()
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
