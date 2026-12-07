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
        _ = emoji.revision  // redraw when an emoji lands
        return build(inlines, link: nil)
            .fixedSize(horizontal: false, vertical: true)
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
            return Text(alt)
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
        case .image(let url, let alt):
            if let url = URL(string: url) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFit()
                    case .failure: Text(alt).foregroundStyle(.secondary)
                    default: ProgressView()
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityLabel(alt)
            }
        }
    }
}
