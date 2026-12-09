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
                    .blocksTabSwipe()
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
            .animation(Motion.smooth(duration: 0.3), value: chips.map(\.id))
        }
    }

    /// A chip is its server's logo and name in that server's colors (`serverLabel`: `rellmServerNameAndLogo`, or the
    /// instance with "⇄ Mastodon"/"⇄ Bluesky" under it for the other networks).
    private func sourceChip(_ chip: Countabilibar.SourceCount) -> some View {
        SourceStyled(source: chip.source) { style in sourceChip(chip, style) }
    }

    private func sourceChip(_ chip: Countabilibar.SourceCount, _ style: SourceStyle) -> some View {
        HStack(spacing: 6) {
            Button { toggleSource(chip.source) } label: {
                Image(systemName: chip.isHidden ? "square" : "checkmark.square.fill")
                    .foregroundStyle(chip.isHidden ? Color.secondary : style.anchor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(chip.isHidden ? "Show \(chip.title)" : "Hide \(chip.title)")
            let label = HStack(spacing: 4) {
                SourceLabel(style: style, logoSize: 22)
                Text("\(chip.count)").monospacedDigit().foregroundStyle(.secondary)
                if showsAuthors && chip.hiddenAuthorCount > 0 {
                    Text("−\(chip.hiddenAuthorCount)").font(.caption2).foregroundStyle(.orange)
                }
            }
            if showsAuthors {
                Button {
                    withAnimation(Motion.smooth) { expanded = expanded == chip.id ? nil : chip.id }
                } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(chip.title), \(chip.count) \(noun)")
            } else {
                // (Nothing to open: the count is plain content, not a control.)
                label
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(chip.title), \(chip.count) \(noun)")
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(hex: style.theme.theme.primaryColor).opacity(chip.isHidden ? 0.06 : 0.16), in: Capsule())
        .overlay(Capsule().strokeBorder(style.border, lineWidth: 1.5))
        .opacity(chip.isHidden ? 0.6 : 1)
    }

    private func authors(_ chip: Countabilibar.SourceCount) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(chip.authors) { entry in
                Button { toggleAuthor(entry.author) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: entry.isHidden ? "square" : "checkmark.square.fill")
                            .foregroundStyle(entry.isHidden ? Color.secondary : theme.accent)
                        AvatarView(url: entry.author.avatarURL, name: entry.author.name, size: 22)
                        Text(entry.author.name).lineLimit(1)
                        Spacer()
                        Text("\(entry.count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(entry.isHidden ? "Show" : "Hide") \(entry.author.name), \(entry.count) posts")
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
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

/// The same three feeds as a compact dropdown, for a header row that has no room for a segmented control (Home's Posts, as the
/// Elm app's select). Following is offered under the same rule as `FeedModePicker`.
struct FeedModeMenu: View {
    let mode: FeedMode
    let followingAvailable: Bool
    var select: (FeedMode) -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Menu {
            Picker("Feed", selection: Binding(get: { mode }, set: { select($0) })) {
                ForEach(FeedMode.allCases.filter { $0 != .following || followingAvailable || mode == .following }) { entry in
                    Text(entry.title).tag(entry)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(mode.title).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(Color.secondary.opacity(0.14)))
            .overlay(Capsule().strokeBorder(theme.navAccent.opacity(0.25), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityLabel("Sort posts")
        .accessibilityValue(mode.title)
        .blocksTabSwipe()
    }
}
