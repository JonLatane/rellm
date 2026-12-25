import SwiftUI
#if canImport(UIKit)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

/// What the Events calendar's overlay shows: the event that was tapped and its neighbors in time order (`EventCalendar.previewWindow`).
struct EventPreview: Identifiable {
    /// One per opening. It names the overlay view (`.id`) so a preview opened while the last one is still fading out is a new view
    /// beside it -- not the dying one brought back with its old state -- and it lets a delayed `close()` from a finished overlay
    /// tell it is not about the one on screen now (`RootView.closeEventPreview`).
    let id = UUID()
    var events: [FeedEvent]
    var selectedId: String
    var calendar: EventCalendar
    /// A group of events (the calendar's "N events" block) opens with its first card at the left edge and the rest to the right,
    /// instead of one event in the middle of its neighbors.
    var startsAtLeading = false
    /// `\.unverifiedAuthors` of the page the calendar is on (a profile's), which the root overlay is outside of.
    var unverifiedAuthors: Set<String> = []
    /// Where the tapped chip or block was, in window coordinates, and its color: the overlay grows out of it (nil: from the middle).
    var origin: CGRect?
    var originColor: Color?
}

/// How the overlay leaves: a quick fade during which it takes no touches at all. A view that is on its way out keeps whatever it
/// had -- its dimming's tap included -- and swallowed the taps meant for the calendar underneath for as long as the removal ran
/// (and the removal of this much glass and media is not free), so the next event couldn't be opened until it was gone. Only the
/// leaving phase changes anything: appearing is the overlay's own grow-out of the tapped chip.
struct EventPreviewDismissal: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        let leaving = phase == .didDisappear
        content
            .opacity(leaving ? 0 : 1)
            .allowsHitTesting(!leaving)
    }
}

/// How far a swipe down has pulled the overlay, kept in an object only the modifiers below observe (see `FollowingOffset`).
private struct PullStyle: ViewModifier {
    @ObservedObject var offset: FollowingOffset
    func body(content: Content) -> some View {
        let pull = max(0, offset.value)
        content
            .offset(y: pull)
            .scaleEffect(1 - min(pull / 1500, 0.08))
            .opacity(1 - min(pull / 320, 1) * 0.85)
    }
}

/// The dimming behind the cards, which lightens as they are pulled down.
private struct PullFade: ViewModifier {
    @ObservedObject var offset: FollowingOffset
    let base: Double
    func body(content: Content) -> some View {
        content.opacity(base * (1 - min(max(0, offset.value) / 300, 1)))
    }
}

/// Where each card is in the row's viewport, for telling a tap on a card from one beside it.
private struct CardFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// The cards' frames as last reported. A plain reference, never published: it changes with every frame of a scroll, and only a tap reads it.
private final class CardFrames {
    var frames: [String: CGRect] = [:]
}

#if canImport(UIKit)
/// The cards' own vertical scroll views, asked directly how far they are scrolled when a swipe down starts on one. (A SwiftUI
/// preference reading the content's offset didn't keep up with the scrolling: a scrolled card still read as at its top, so the swipe
/// meant to scroll it back up pulled the overlay instead, with the card's scrolling switched off.)
private final class CardScrolls {
    let probes = NSHashTable<CardScrollProbe.ProbeView>.weakObjects()

    /// Whether the card under `point` (window coordinates) was at its top when this touch began. A point on no card counts as at the top.
    @MainActor
    func isAtTop(at point: CGPoint) -> Bool {
        for probe in probes.allObjects {
            guard let scroll = probe.scroll, scroll.window != nil, scroll.bounds.contains(scroll.convert(point, from: nil)) else { continue }
            return probe.startedAtTop ?? probe.isAtTop
        }
        return true
    }
}

/// Reports a touch landing and nothing else: it fails at once, so it never competes with or delays any other gesture or control.
private final class TouchDownObserver: UIGestureRecognizer {
    var onTouchDown: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouchDown?()
        state = .failed
    }
}

/// Put in a card's scroll content: finds the scroll view around it and remembers where it was when a touch landed on it.
private struct CardScrollProbe: UIViewRepresentable {
    let scrolls: CardScrolls

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        scrolls.probes.add(view)
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) { view.attachIfNeeded() }

    final class ProbeView: UIView {
        private(set) weak var scroll: UIScrollView?
        /// As of the latest touch-down: once a drag is moving -- even as the scroll view's own pan begins -- the card may have scrolled.
        private(set) var startedAtTop: Bool?
        private let observer = TouchDownObserver()

        var isAtTop: Bool {
            guard let scroll else { return true }
            return scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            observer.cancelsTouchesInView = false
            observer.delaysTouchesEnded = false
            observer.onTouchDown = { [weak self] in
                guard let self else { return }
                self.startedAtTop = self.isAtTop
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                scroll?.removeGestureRecognizer(observer)
                scroll = nil
                startedAtTop = nil
            } else {
                // (The scroll view is wrapped around the content a moment after it is in the window.)
                DispatchQueue.main.async { [weak self] in self?.attachIfNeeded() }
            }
        }

        func attachIfNeeded() {
            guard scroll == nil, window != nil else { return }
            var current = superview
            while let candidate = current, !(candidate is UIScrollView) { current = candidate.superview }
            scroll = current as? UIScrollView
            scroll?.addGestureRecognizer(observer)
        }
    }
}
#endif

/// Settles the row of cards with one card at rest (`PreviewRowGeometry.restingOffset`).
private struct PreviewRowSnap: ScrollTargetBehavior {
    let row: PreviewRowGeometry
    let count: Int
    /// A narrow screen moves one card per swipe, however hard the flick.
    let oneAtATime: Bool

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        // (With an anchor, the rect is a view being scrolled to, not the offset the scroll is heading for.)
        guard target.anchor == nil else { return }
        target.rect.origin.x = row.restingOffset(
            for: target.rect.origin.x, count: count, from: oneAtATime ? context.originalTarget.rect.origin.x : nil)
    }
}

/// The overlay a tap on a calendar event opens, as the web app's `calendarPreviewModalView`: the event's card in the middle of a
/// row of its neighbors' cards -- the events before it to the left, after it to the right -- with previous / next buttons and a
/// slider along the top to move through them, and a close button. It grows out of the chip or block that was tapped (`EventPreview.origin`, the view's frame on the window read when it is tapped -- `FrameCapturingButton` -- with the chip's color as a square that expands into the card's place and fades); tapping outside the cards -- the dimming, or the space beside and between them -- closes it, and so does a swipe down that starts on a card scrolled to its top (`pullDown`: the overlay follows the finger, fading, and closes past 110 pt or a flick, else springs back). The cards are Liquid Glass (iOS 26+,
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
    /// Whether the overlay has finished growing out of the tapped chip (false the instant it appears, then animated to true).
    @State private var shown = Motion.reduced
    /// How far a swipe down has pulled it, and what that swipe turned out to be (decided once by its first movement).
    @State private var pull = FollowingOffset()
    @State private var swipeAxis: Axis?
    @GestureState private var isSwiping = false
    @State private var isClosing = false
    /// Whether this touch has pulled the overlay, so that its lift must not tap what it started on (see `holdTaps`).
    @State private var holdsTaps = false
    #if canImport(UIKit)
    /// A swipe down only pulls the overlay away from a card that is scrolled to its top.
    @State private var cardScrolls = CardScrolls()
    #endif
    @State private var cardFrames = CardFrames()
    /// Each pull-down touch (and each closing) gets a number, so a delayed check can tell it is about a touch that is over.
    @State private var pullToken = 0
    @Environment(\.appTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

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
        // (Only the top and bottom safe areas are ignored, so the Duo's side strip -- a horizontal inset -- stays outside the overlay:
        // laid out under it, the cards and the close button went under the strip.)
        GeometryReader { proxy in
            let cardWidth = min(proxy.size.width - 56, 380)
            let row = PreviewRowGeometry(width: proxy.size.width, cardWidth: cardWidth, startsAtLeading: preview.startsAtLeading)
            // As tall as the screen allows -- under the status bar, above the home indicator, with the navigation row between --
            // so an event's whole card is there before it needs to scroll.
            let chrome: CGFloat = 52 + 10 + 24
            // (On a short screen -- a phone on its side -- what is left is all there is: the card scrolls inside it.)
            let cardHeight = min(max(proxy.size.height - safeTop - safeBottom - chrome, 120), 760)
            // The tapped chip, in this overlay's own coordinates, and where it grows to: the selected card's place.
            let global = proxy.frame(in: .global)
            let origin = preview.origin.map { $0.offsetBy(dx: -global.minX, dy: -global.minY) }
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let padTop = 12 + safeTop / 2
            let padBottom = 12 + safeBottom / 2
            let navHeight: CGFloat = 40
            let stackHeight = padTop + navHeight + 10 + cardHeight + padBottom
            let target = CGRect(
                x: row.leading,
                y: center.y - stackHeight / 2 + padTop + navHeight + 10,
                width: cardWidth, height: cardHeight)
            let startScale = origin.map { min(0.5, max(0.12, $0.width / cardWidth)) } ?? 0.9
            let startShift = origin.map { CGSize(width: $0.midX - center.x, height: $0.midY - center.y) } ?? .zero
            ZStack {
                Color.black.opacity(shown ? 0.4 : 0)
                    .modifier(PullFade(offset: pull, base: 1))
                    .ignoresSafeArea()
                    // (A color with no opacity takes no taps: without this a pulled-away overlay, its dimming faded out, couldn't be closed.)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                // The chip's own square, grown into the card's place and fading as the card comes up in it.
                if let origin, let color = preview.originColor {
                    RoundedRectangle(cornerRadius: shown ? 16 : 4, style: .continuous)
                        .fill(color)
                        .frame(width: shown ? target.width : origin.width, height: shown ? target.height : origin.height)
                        .position(x: shown ? target.midX : origin.midX, y: shown ? target.midY : origin.midY)
                        .opacity(shown ? 0 : 0.95)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 10) {
                    navigation.padding(.horizontal, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: PreviewRowGeometry.spacing) {
                            ForEach(events) { event in
                                // A card taller than the overlay scrolls inside it.
                                ScrollView(.vertical, showsIndicators: true) {
                                    // (The card's own fill is clear: the glass behind it is the fill. The neighbors are dimmed
                                    // by fading what is on the glass, never the glass: glass or a material inside a faded view
                                    // stops blurring what is behind it.)
                                    EventCard(event: event, calendar: preview.calendar, translucent: true)
                                        .opacity(event.id == events[index].id ? 1 : 0.7)
                                        .glassCard(cornerRadius: 16)
                                        .mediaScope("event-preview")
                                        #if canImport(UIKit)
                                        .background(CardScrollProbe(scrolls: cardScrolls))
                                        #endif
                                }
                                .scrollBounceBehavior(.basedOnSize)
                                // (While the card is being pulled away it doesn't scroll as well.)
                                .scrollDisabled(swipeAxis == .vertical)
                                .frame(width: cardWidth, height: cardHeight)
                                .background(GeometryReader { geometry in
                                    Color.clear.preference(key: CardFrameKey.self, value: [event.id: geometry.frame(in: .named("cardRow"))])
                                })
                                .id(event.id)
                            }
                        }
                        .scrollTargetLayout()
                        // In the middle: the same room on both sides. At the left: a little there, and room after the last card
                        // for it to come to the left edge too. (Part of the content, not scroll content margins: see
                        // `PreviewRowGeometry`.)
                        .padding(.leading, row.leading)
                        .padding(.trailing, row.trailing)
                    }
                    .scrollTargetBehavior(PreviewRowSnap(row: row, count: events.count, oneAtATime: sizeClass == .compact))
                    .scrollPosition(id: $viewed, anchor: UnitPoint(x: row.anchor, y: 0.5))
                    .frame(height: cardHeight)
                    .animation(Motion.smooth, value: viewed)
                    .coordinateSpace(name: "cardRow")
                    // measurement-ok: kept in a plain object, not state.
                    .onPreferenceChange(CardFrameKey.self) { cardFrames.frames = $0 }
                    // The space beside and between the cards (the scroll view is as wide as the screen) closes it, as the dimming does.
                    // A tap is checked against where the cards are, so one on a card (its own links and buttons aside) never closes it.
                    .onTapGesture(count: 1, coordinateSpace: .named("cardRow")) { point in
                        if !cardFrames.frames.values.contains(where: { $0.contains(point) }) { close() }
                    }
                    .simultaneousGesture(pullDown)
                }
                .padding(.top, padTop)
                .padding(.bottom, padBottom)
                .frame(maxWidth: .infinity)
                .modifier(PullStyle(offset: pull))
                // Growing out of the chip: from its size and place to full size in the middle.
                .scaleEffect(shown ? 1 : startScale)
                .offset(x: shown ? 0 : startShift.width, y: shown ? 0 : startShift.height)
                .opacity(shown ? 1 : 0)
            }
        }
        .ignoresSafeArea(edges: .vertical)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .onAppear {
            guard !shown else { return }
            withAnimation(Motion.panel) { shown = true }
        }
        .onChange(of: isSwiping) { _, swiping in
            guard !swiping else { return }
            releaseTaps()
            // The end of a drag can report this before `onEnded`, which needs the pull and its axis to decide on closing: give it a beat
            // (it settles or closes, and either way invalidates this). A touch that was cancelled has no `onEnded`, so this does it.
            let token = pullToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                guard pullToken == token else { return }
                settlePull()
            }
        }
        // (Once it is gone, no delayed check may close a later preview.)
        .onDisappear {
            pullToken += 1
            releaseTaps()
        }
        // A touch the system takes away (a Control Center / Notification Center swipe, the app going inactive) may never end the drag.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { settlePull(force: true) }
        }
    }

    /// The cards move with the finger, so to a picture or button under it the touch never moved and the lift would be a tap (a photo
    /// opened the gallery as the overlay closed): the same guard as a tab swipe's, `TabSwipeGuard`. Bounded, not forever, so a drag
    /// whose end is never reported can't leave taps dead.
    private func holdTaps() {
        holdsTaps = true
        TabSwipeGuard.swallowUntil = Date().addingTimeInterval(5)
    }

    /// The finger is up (or the overlay gone): taps count again a moment later, past the lift that ended the pull.
    private func releaseTaps() {
        guard holdsTaps else { return }
        holdsTaps = false
        TabSwipeGuard.swallowUntil = Date().addingTimeInterval(TabSwipeGuard.afterDelay)
    }

    /// Back to rest after a pull that wasn't a close: the finger is up (or the touch was cancelled), so spring the overlay home and let
    /// the cards scroll again. With `force` a closing that never finished is abandoned too.
    private func settlePull(force: Bool = false) {
        guard force || !isClosing else { return }
        isClosing = false
        swipeAxis = nil
        pullToken += 1
        if pull.value != 0 { withAnimation(.spring(duration: 0.3)) { pull.value = 0 } }
    }

    /// Safety net for a pull whose end was never reported: if no drag event arrives for a moment and the overlay is still pulled
    /// away -- a state with nothing to bring it back, faded to almost nothing -- it springs home. (A finger held still for this long
    /// just carries on from where it is: the next movement pulls again.)
    private func watchForLostEnd(_ token: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            guard pullToken == token, !isClosing, pull.value > 0 else { return }
            settlePull()
        }
    }

    /// Closes after the slide-away has played -- and if the close didn't take (the overlay is still here half a second later: a lost
    /// callback or a refused state change), asks again, then gives up and springs back so it is never left faded out and open.
    private func finishClosing(after delay: Double) {
        pullToken += 1
        let token = pullToken
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard pullToken == token else { return }
            close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard pullToken == token else { return }
                close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard pullToken == token else { return }
                    settlePull(force: true)
                }
            }
        }
    }

    /// Whether the card under a swipe's first point is scrolled to its top.
    private func startsAtTop(_ point: CGPoint) -> Bool {
        #if canImport(UIKit)
        cardScrolls.isAtTop(at: point)
        #else
        true
        #endif
    }

    /// A mostly-downward drag that starts on a card scrolled to its top slides the overlay down with the finger, fading it; past a
    /// distance or a flick it closes, else it springs back. (A sideways one is the cards', an upward one or one on a card that isn't at
    /// its top is the card's scrolling.)
    private var pullDown: some Gesture {
        // (In window coordinates: the overlay moves with the pull, and the cards are asked about the point the touch began at.)
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .updating($isSwiping) { _, swiping, _ in swiping = true }
            .onChanged { drag in
                if swipeAxis == nil {
                    let down = drag.translation.height > 0 && drag.translation.height > abs(drag.translation.width) * 1.2
                    swipeAxis = down && startsAtTop(drag.startLocation) ? .vertical : .horizontal
                }
                guard swipeAxis == .vertical, !isClosing else { return }
                holdTaps()
                pull.value = max(0, drag.translation.height)
                pullToken += 1
                watchForLostEnd(pullToken)
            }
            .onEnded { drag in
                guard swipeAxis == .vertical, !isClosing else { return }
                if drag.translation.height > 110 || drag.predictedEndTranslation.height > 380 {
                    isClosing = true
                    if Motion.reduced {
                        finishClosing(after: 0)
                    } else {
                        withAnimation(.easeOut(duration: 0.18)) { pull.value = 700 }
                        finishClosing(after: 0.18)
                    }
                } else {
                    settlePull()
                }
            }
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
        .tint(theme.anchor)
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
