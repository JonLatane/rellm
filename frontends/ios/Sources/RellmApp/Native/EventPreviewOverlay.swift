import SwiftUI

/// What the Events calendar's overlay shows: the event that was tapped and its neighbors in time order (`EventCalendar.previewWindow`).
struct EventPreview {
    var events: [FeedEvent]
    var selectedId: String
    var calendar: EventCalendar
    /// A group of events (the calendar's "N events" block) opens with its first card at the left edge and the rest to the right,
    /// instead of one event in the middle of its neighbors.
    var startsAtLeading = false
    /// `\.unverifiedAuthors` of the page the calendar is on (a profile's), which the root overlay is outside of.
    var unverifiedAuthors: Set<String> = []
}

/// The overlay a tap on a calendar event opens, as the web app's `calendarPreviewModalView`: the event's card in the middle of a
/// row of its neighbors' cards -- the events before it to the left, after it to the right -- with previous / next buttons and a
/// slider along the top to move through them, and a close button. Tapping outside closes it. The cards are Liquid Glass (iOS 26+,
/// with its edge lensing; a frosted material before that), so what is behind them shows through blurred. A group of events opens
/// the same way but starts at the left (`EventPreview.startsAtLeading`).
struct EventPreviewOverlay: View {
    let preview: EventPreview
    /// The status bar / camera island and home indicator rooms, which the overlay (full-screen) keeps the cards out of.
    let safeTop: CGFloat
    let safeBottom: CGFloat
    let close: () -> Void
    /// The card in the middle of the row.
    @State private var viewed: String?
    @Environment(\.appTheme) private var theme

    init(preview: EventPreview, safeTop: CGFloat = 0, safeBottom: CGFloat = 0, close: @escaping () -> Void) {
        self.preview = preview
        self.safeTop = safeTop
        self.safeBottom = safeBottom
        self.close = close
        _viewed = State(initialValue: preview.selectedId)
    }

    private var events: [FeedEvent] { preview.events }
    private var index: Int { events.firstIndex { $0.id == viewed } ?? events.firstIndex { $0.id == preview.selectedId } ?? 0 }

    var body: some View {
        content.environment(\.unverifiedAuthors, preview.unverifiedAuthors)
    }

    private var content: some View {
        GeometryReader { proxy in
            let cardWidth = min(proxy.size.width - 56, 380)
            // As tall as the screen allows -- under the status bar, above the home indicator, with the navigation row between --
            // so an event's whole card is there before it needs to scroll.
            let chrome: CGFloat = 52 + 10 + 24
            // (On a short screen -- a phone on its side -- what is left is all there is: the card scrolls inside it.)
            let cardHeight = min(max(proxy.size.height - safeTop - safeBottom - chrome, 120), 760)
            ZStack {
                Color.black.opacity(0.4)
                    .ignoresSafeArea()
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                VStack(spacing: 10) {
                    navigation.padding(.horizontal, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(events) { event in
                                // A card taller than the overlay scrolls inside it.
                                ScrollView(.vertical, showsIndicators: true) {
                                    // (The card's own fill is clear: the glass behind it is the fill.)
                                    EventCard(event: event, calendar: preview.calendar, translucent: true)
                                        .glassCard(cornerRadius: 16)
                                        .mediaScope("event-preview")
                                }
                                .scrollBounceBehavior(.basedOnSize)
                                .frame(width: cardWidth, height: cardHeight)
                                .id(event.id)
                                .opacity(event.id == events[index].id ? 1 : 0.7)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $viewed, anchor: preview.startsAtLeading ? .leading : .center)
                    // In the middle: the same margin on both sides. At the left: a small one there, and room after the last card
                    // for it to come to the left edge too.
                    .contentMargins(.leading, preview.startsAtLeading ? 16 : max(0, (proxy.size.width - cardWidth) / 2), for: .scrollContent)
                    .contentMargins(.trailing, preview.startsAtLeading ? max(16, proxy.size.width - cardWidth - 16) : max(0, (proxy.size.width - cardWidth) / 2), for: .scrollContent)
                    .frame(height: cardHeight)
                    .animation(Motion.smooth, value: viewed)
                }
                .padding(.top, 12 + safeTop / 2)
                .padding(.bottom, 12 + safeBottom / 2)
                .frame(maxWidth: .infinity)
            }
        }
        .ignoresSafeArea()
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    /// Previous, the slider through the neighbors, next, and close.
    private var navigation: some View {
        HStack(spacing: 8) {
            Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 32, height: 32) }
                .disabled(index == 0)
                .accessibilityLabel("Previous event")
            Slider(
                value: Binding(get: { Double(index) }, set: { seek(Int($0.rounded())) }),
                in: 0...Double(max(1, events.count - 1)), step: 1
            )
            .disabled(events.count < 2)
            .accessibilityLabel("Event")
            .accessibilityValue("\(index + 1) of \(events.count)")
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 32, height: 32) }
                .disabled(index >= events.count - 1)
                .accessibilityLabel("Next event")
            Button(action: close) { Image(systemName: "xmark").frame(width: 32, height: 32) }
                .accessibilityLabel("Close")
        }
        .font(.body.weight(.semibold))
        .tint(theme.accent)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .frame(maxWidth: 420)
    }

    private func step(_ delta: Int) { seek(index + delta) }

    private func seek(_ target: Int) {
        guard !events.isEmpty else { return }
        let id = events[min(max(0, target), events.count - 1)].id
        withAnimation(Motion.smooth) { viewed = id }
    }
}
