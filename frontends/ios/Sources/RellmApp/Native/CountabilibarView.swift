import SwiftUI

/// The Countabilibar: a chip per source with its post count and a checkbox; unchecking hides that source. Tapping a
/// chip's name opens its authors (also with counts and checkboxes) so a single person can be hidden.
struct CountabilibarView: View {
    let chips: [Countabilibar.SourceCount]
    let hasHidden: Bool
    var toggleSource: (FeedSource) -> Void
    var toggleAuthor: (FeedAuthor) -> Void
    var showAll: () -> Void
    var failures: [(source: FeedSource, message: String)] = []
    /// What the counts count, for VoiceOver ("posts", "people").
    var noun = "posts"
    /// Whether a chip opens its authors (with their own counts and checkboxes). Off for People, where each row *is* an author, so
    /// a per-person count would only repeat the list.
    var showsAuthors = true
    /// Room around the bar, applied only while it has something to show (so an empty one takes no room at all).
    var inset = EdgeInsets()

    @Environment(\.appTheme) private var theme
    @State private var expanded: String?

    var body: some View {
        if !chips.isEmpty || !failures.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if !chips.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(chips) { chip in sourceChip(chip) }
                            if hasHidden {
                                Button("Show all", action: showAll).font(.caption.weight(.semibold)).buttonStyle(.bordered)
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }
                if showsAuthors, let open = chips.first(where: { $0.id == expanded }) {
                    authors(open)
                }
                ForEach(Array(failures.enumerated()), id: \.offset) { _, failure in
                    Label("\(failure.source.kind == .bluesky ? "Bluesky" : failure.source.host): \(failure.message)", systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(inset)
            .animation(Motion.smooth(duration: 0.3), value: chips.map(\.id))
        }
    }

    /// A chip is its server's logo and name in that server's colors (`serverLabel`: `rellmServerNameAndLogo`, or the
    /// instance with "⇄ Mastodon"/"⇄ Bluesky" under it for the other networks).
    private func sourceChip(_ chip: Countabilibar.SourceCount) -> some View {
        SourceStyled(source: chip.source) { style in sourceChip(chip, style) }
    }

    private func sourceChip(_ chip: Countabilibar.SourceCount, _ style: SourceStyle) -> some View {
        HStack(spacing: 0) {
            let label = HStack(spacing: 4) {
                SourceLabel(style: style, logoSize: 22)
                // ("3 events, 5 posts" where the count mixes kinds -- Home counts its events and its posts together.)
                Text(chip.label).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                if showsAuthors && chip.hiddenAuthorCount > 0 {
                    Text("−\(chip.hiddenAuthorCount)").font(.caption2).foregroundStyle(.orange)
                }
            }
            .opacity(chip.isHidden ? 0.6 : 1)
            // A finger-sized target: the box is small, what takes the tap is not. (Never disabled, and never dimmed: only
            // what it hides is.)
            let box = Image(systemName: chip.isHidden ? "square" : "checkmark.square.fill")
                .font(.title3)
                .foregroundStyle(style.anchor)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            if showsAuthors {
                Button { toggleSource(chip.source) } label: { box }
                    .buttonStyle(.plain)
                    .accessibilityLabel(chip.isHidden ? "Show \(chip.title)" : "Hide \(chip.title)")
                Button {
                    withAnimation(Motion.smooth) { expanded = expanded == chip.id ? nil : chip.id }
                } label: { label.frame(minHeight: 44).padding(.trailing, 12).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(chip.title), \(chip.spoken(noun: noun))")
            } else {
                // (Nothing to open, so the whole chip is the checkbox.)
                Button { toggleSource(chip.source) } label: {
                    HStack(spacing: 0) { box; label.padding(.trailing, 12) }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(chip.isHidden ? "Show" : "Hide") \(chip.title), \(chip.spoken(noun: noun))")
            }
        }
        .font(.subheadline)
        .background(Color(hex: style.theme.theme.primaryColor).opacity(chip.isHidden ? 0.06 : 0.16), in: Capsule())
        .overlay(Capsule().strokeBorder(style.border, lineWidth: 1.5))
    }

    private func authors(_ chip: Countabilibar.SourceCount) -> some View {
        // (Scrolls past a few rows: in the top bar a long list of people may not push the page off the screen.)
        ScrollView {
            authorRows(chip)
        }
        .frame(height: min(CGFloat(chip.authors.count) * 44 + 20, 240))
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        // The system's label colors, named outright: the bar paints its content in the server's contrast color (for its own
        // tinted glass), and a bare `.primary` here would be a shade of *that* -- dark text on this dark list, or light on light.
        .foregroundStyle(Color.primary)
    }

    private func authorRows(_ chip: Countabilibar.SourceCount) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(chip.authors) { entry in
                Button { toggleAuthor(entry.author) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: entry.isHidden ? "square" : "checkmark.square.fill")
                            .font(.title3)
                            .foregroundStyle(theme.anchor)
                        AvatarView(url: entry.author.avatarURL, name: entry.author.name, size: 22)
                        Text(entry.author.name).lineLimit(1).foregroundStyle(Color.primary)
                        Spacer()
                        Text(entry.label).monospacedDigit().foregroundStyle(Color.secondary).lineLimit(1)
                    }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(entry.isHidden ? "Show" : "Hide") \(entry.author.name), \(CountKind.spoken(total: entry.count, kinds: entry.kinds, noun: noun))")
            }
        }
        .padding(10)
    }
}

extension CountabilibarView {
    /// The room a Countabilibar leaves around itself in the top bar, under the title row.
    static var inBar: EdgeInsets { EdgeInsets(top: 0, leading: 12, bottom: 8, trailing: 12) }
}

/// The three feeds, as a picker. Following is left out when nobody is signed in anywhere (a segmented control can't grey out one segment).
struct FeedModePicker: View {
    let mode: FeedMode
    let followingAvailable: Bool
    var select: (FeedMode) -> Void

    var body: some View {
        Picker("Feed", selection: Binding(get: { mode }, set: { select($0) })) {
            ForEach(FeedMode.allCases.filter { $0 != .following || followingAvailable || mode == .following }) { entry in
                Text(entry.title).tag(entry)
            }
        }
        .pickerStyle(.segmented)
        .blocksTabSwipe()
    }
}

/// The three feeds as a dropdown that reads as a section's heading ("Recent Posts", "Recently Popular Posts", "Following
/// Posts"), for a header row with no room for a segmented control -- Home's Posts, as the Elm app's sort select, which stands in
/// for the heading. Following is offered under the same rule as `FeedModePicker`.
struct FeedModeMenu: View {
    let mode: FeedMode
    let followingAvailable: Bool
    var select: (FeedMode) -> Void

    var body: some View {
        Menu {
            Picker("Feed", selection: Binding(get: { mode }, set: { select($0) })) {
                ForEach(FeedMode.allCases.filter { $0 != .following || followingAvailable || mode == .following }) { entry in
                    Text(entry.postsTitle).tag(entry)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(mode.postsTitle).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                Image(systemName: "chevron.down").font(.footnote.weight(.bold))
            }
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityLabel("Sort posts")
        .accessibilityValue(mode.postsTitle)
        .blocksTabSwipe()
    }
}
