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
    /// Whether it is part of the top bar (`topBarAccessory`), where it runs the window's full width, rather than in a page.
    var inBar = false

    @Environment(\.barChipsPlace) private var place
    @Environment(\.countabilibarExpansion) private var shared
    @StateObject private var own = CountabilibarExpansion()

    var body: some View {
        if !chips.isEmpty || !failures.isEmpty {
            CountabilibarContent(bar: self, place: inBar ? place : .inline, expansion: shared ?? own)
        }
    }
}

/// Which source's people are listed. A tab whose chips are drawn over its page (`BarBleed`) shares one between the chips and the
/// list, which stays in the page's bar.
@MainActor
final class CountabilibarExpansion: ObservableObject {
    @Published var source: String?
}

/// How far the chips of the top bar's Countabilibar run past the pages' own edges, to the window's: the side safe areas (a
/// phone's camera side, the Duo's control strip), or the control strip a split screen has the app draw itself.
///
/// The pages can't draw out there -- each is a UIKit navigation stack, which clips, and laid out wider it would take the strip for
/// unsafe area -- so wherever there is any, the row of chips is drawn over the page instead (`MainTabs.barChips`), under the
/// strip's tabs, and the page's bar only keeps its room.
struct BarBleed: Equatable {
    var leading: CGFloat = 0
    var trailing: CGFloat = 0
    var isZero: Bool { leading <= 0 && trailing <= 0 }
}

/// Which part of a top bar's Countabilibar a view draws (see `BarBleed`).
enum BarChipsPlace: Equatable {
    /// All of it.
    case inline
    /// What is under the chips, and their room.
    case room
    /// The chips alone, this far past the pages' edges.
    case over(BarBleed)
}

private struct BarChipsPlaceKey: EnvironmentKey { static let defaultValue = BarChipsPlace.inline }
private struct CountabilibarExpansionKey: EnvironmentKey { static let defaultValue: CountabilibarExpansion? = nil }

extension EnvironmentValues {
    var barChipsPlace: BarChipsPlace {
        get { self[BarChipsPlaceKey.self] }
        set { self[BarChipsPlaceKey.self] = newValue }
    }
    var countabilibarExpansion: CountabilibarExpansion? {
        get { self[CountabilibarExpansionKey.self] }
        set { self[CountabilibarExpansionKey.self] = newValue }
    }
}

private struct CountabilibarContent: View {
    let bar: CountabilibarView
    let place: BarChipsPlace
    @ObservedObject var expansion: CountabilibarExpansion

    @Environment(\.appTheme) private var theme

    private var chips: [Countabilibar.SourceCount] { bar.chips }
    private var showsAuthors: Bool { bar.showsAuthors }
    private var noun: String { bar.noun }
    /// The bar's own margin at either end.
    private static let margin: CGFloat = 12

    var body: some View {
        switch place {
        case .over(let bleed):
            if !chips.isEmpty { scroller(bleed) }
        case .inline, .room:
            VStack(alignment: .leading, spacing: 6) {
                if !chips.isEmpty {
                    if place == .room {
                        // (As tall as the chips drawn over it, which grow with the text size. Not a scroll view: the tab swipe
                        // would find it, and it never scrolls.)
                        row.fixedSize(horizontal: true, vertical: false).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped().hidden()
                    } else if bar.inBar {
                        scroller(BarBleed())
                    } else {
                        // (Drawn on past its own bounds, through the page's margins, up to the page's edges.)
                        ScrollView(.horizontal, showsIndicators: false) { row }.scrollClipDisabled()
                    }
                }
                if bar.inBar {
                    below.padding(.horizontal, Self.margin).clearingSideColumn()
                } else {
                    below
                }
            }
            .padding(.bottom, bar.inBar ? 8 : 0)
            .animation(Motion.smooth(duration: 0.3), value: chips.map(\.id))
        }
    }

    /// The chips from edge to edge of the bar, `bleed` past the pages. What covers either end (the sidebar, the control strip) is
    /// made up for by margins *inside* the scroll view, so the first chip starts clear of it, the last can be scrolled clear of it,
    /// and the ones between pass under.
    private func scroller(_ bleed: BarBleed) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            row
                .modifier(BlursUnderStrip(leading: Self.strip(bleed.leading), trailing: Self.strip(bleed.trailing)))
                .padding(.leading, Self.margin + bleed.leading)
                .padding(.trailing, Self.margin + bleed.trailing)
                .clearingSideColumn()
        }
        .coordinateSpace(.named(BlursUnderStrip.bar))
        // (Clipped at its ends only: a blurred chip's edge fades out a little above and below the row.)
        .scrollClipDisabled()
        .clipShape(EndsClip())
        // (Only ever as tall as the chips: over the pages it is offered the whole window's height, and would take their touches.)
        .fixedSize(horizontal: false, vertical: true)
        .animation(Motion.smooth(duration: 0.3), value: chips.map(\.id))
    }

    /// The part of a bleed that is a control strip, whose clock and battery the system draws over the chips. A phone's camera side
    /// has nothing to read over them, and the sidebar is glass itself.
    private static func strip(_ width: CGFloat) -> CGFloat { width >= NavBarMetrics.sideStripMinInset ? width : 0 }

    private var row: some View {
        HStack(spacing: 8) {
            ForEach(chips) { chip in sourceChip(chip) }
            if bar.hasHidden {
                Button("Show all", action: bar.showAll).font(.caption.weight(.semibold)).buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private var below: some View {
        if showsAuthors, let open = chips.first(where: { $0.id == expansion.source }) {
            SourceStyled(source: open.source) { style in authors(open, style) }
        }
        ForEach(Array(bar.failures.enumerated()), id: \.offset) { _, failure in
            Label("\(failure.source.kind == .bluesky ? "Bluesky" : failure.source.host): \(failure.message)", systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// A chip is its server's logo and name in that server's colors (`serverLabel`: `rellmServerNameAndLogo`, or the
    /// instance with "⇄ Mastodon"/"⇄ Bluesky" under it for the other networks).
    private func sourceChip(_ chip: Countabilibar.SourceCount) -> some View {
        SourceStyled(source: chip.source) { style in sourceChip(chip, style) }
    }

    /// Its checkbox is in the server's navigation color. While its people are listed the chip itself is filled with that color (its
    /// text in the color that contrasts), and the checkbox is in the primary color: `expansion.source` only changes inside
    /// `withAnimation`, and each color is one modifier whose value changes, so all three fade from the one to the other.
    private func sourceChip(_ chip: Countabilibar.SourceCount, _ style: SourceStyle) -> some View {
        let isOpen = showsAuthors && expansion.source == chip.id
        return HStack(spacing: 0) {
            let label = HStack(spacing: 4) {
                SourceLabel(style: style, logoSize: 22)
                // ("3 events, 5 posts" where the count mixes kinds -- Home counts its events and its posts together.)
                Text(chip.label).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                if showsAuthors && chip.hiddenAuthorCount > 0 {
                    Text("−\(chip.hiddenAuthorCount)").font(.caption2).foregroundStyle(isOpen ? style.onNav : Color.orange)
                }
            }
            // (Named outright, not inherited, so it is a color changing into another.)
            .foregroundStyle(isOpen ? style.onNav : (bar.inBar ? theme.onBar : Color.primary))
            .opacity(chip.isHidden ? 0.6 : 1)
            // A finger-sized target: the box is small, what takes the tap is not. (Never disabled, and never dimmed: only
            // what it hides is.)
            let box = Image(systemName: chip.isHidden ? "square" : "checkmark.square.fill")
                .font(.title3)
                .foregroundStyle(isOpen ? style.anchor : style.navAnchor)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            if showsAuthors {
                Button { bar.toggleSource(chip.source) } label: { box }
                    .buttonStyle(.plain)
                    .accessibilityLabel(chip.isHidden ? "Show \(chip.title)" : "Hide \(chip.title)")
                Button {
                    withAnimation(Motion.smooth) { expansion.source = isOpen ? nil : chip.id }
                } label: { label.frame(minHeight: 44).padding(.trailing, 12).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(chip.title), \(chip.spoken(noun: noun))")
            } else {
                // (Nothing to open, so the whole chip is the checkbox.)
                Button { bar.toggleSource(chip.source) } label: {
                    HStack(spacing: 0) { box; label.padding(.trailing, 12) }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(chip.isHidden ? "Show" : "Hide") \(chip.title), \(chip.spoken(noun: noun))")
            }
        }
        .font(.subheadline)
        .background(isOpen ? style.nav : style.primary.opacity(chip.isHidden ? 0.06 : 0.16), in: Capsule())
        .overlay(Capsule().strokeBorder(style.border, lineWidth: 1.5))
    }

    private func authors(_ chip: Countabilibar.SourceCount, _ style: SourceStyle) -> some View {
        // (Scrolls past a few rows: in the top bar a long list of people may not push the page off the screen.)
        ScrollView {
            authorRows(chip, style)
        }
        .frame(height: min(CGFloat(chip.authors.count) * 44 + 20, 240))
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        // The system's label colors, named outright: the bar paints its content in the server's contrast color (for its own
        // tinted glass), and a bare `.primary` here would be a shade of *that* -- dark text on this dark list, or light on light.
        .foregroundStyle(Color.primary)
    }

    private func authorRows(_ chip: Countabilibar.SourceCount, _ style: SourceStyle) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(chip.authors) { entry in
                Button { bar.toggleAuthor(entry.author) } label: {
                    HStack(spacing: 8) {
                        // (The color of the server the people are on, not of the one being viewed.)
                        Image(systemName: entry.isHidden ? "square" : "checkmark.square.fill")
                            .font(.title3)
                            .foregroundStyle(style.anchor)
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

/// Blurs what of the row of chips is under a control strip, this wide at either end of the bar (0 for none). It is the chips that
/// are blurred, not a sheet of material over them: a material has a tint of its own, which drew a grey band across the strip, chips
/// under it or not. So the row is drawn twice, sharp over the page and blurred under the strip, the one fading into the other.
private struct BlursUnderStrip: ViewModifier {
    let leading: CGFloat
    let trailing: CGFloat

    /// The bar the row scrolls in.
    static let bar = "countabilibar"
    private static let radius: CGFloat = 7
    /// How far into the strip the one gives way to the other.
    private static let fade: CGFloat = 14

    @ViewBuilder
    func body(content: Content) -> some View {
        if leading > 0 || trailing > 0 {
            content
                .mask { part(underStrip: false) }
                .overlay {
                    content
                        .blur(radius: Self.radius)
                        .mask { part(underStrip: true) }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        } else {
            content
        }
    }

    /// Follows the row as it scrolls: where the bar's ends are, seen from the row.
    private func part(underStrip: Bool) -> some View {
        GeometryReader { geometry in
            if let bar = geometry.bounds(of: .named(Self.bar)), bar.width > 0 {
                LinearGradient(stops: stops(width: bar.width, underStrip: underStrip), startPoint: .leading, endPoint: .trailing)
                    .frame(width: bar.width, height: geometry.size.height + 2 * EndsClip.reach)
                    .offset(x: bar.minX, y: -EndsClip.reach)
            }
        }
    }

    private func stops(width: CGFloat, underStrip: Bool) -> [Gradient.Stop] {
        let strip = underStrip ? Color.black : Color.clear
        let page = underStrip ? Color.clear : Color.black
        var stops: [Gradient.Stop] = []
        if leading > 0 {
            stops += [.init(color: strip, location: (leading - Self.fade) / width), .init(color: page, location: leading / width)]
        } else {
            stops.append(.init(color: page, location: 0))
        }
        if trailing > 0 {
            stops += [.init(color: page, location: 1 - trailing / width), .init(color: strip, location: 1 - (trailing - Self.fade) / width)]
        } else {
            stops.append(.init(color: page, location: 1))
        }
        return stops
    }
}

/// Clips a row at its two ends, and leaves what reaches a little above and below it.
private struct EndsClip: Shape {
    /// How far past the row a blurred chip can reach.
    static let reach: CGFloat = 16
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: 0, dy: -EndsClip.reach)) }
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
