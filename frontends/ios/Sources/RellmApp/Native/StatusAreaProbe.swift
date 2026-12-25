import Combine
import SwiftUI
import UIKit

/// Where the app's window is on the screen, in the screen's own coordinates (the screen as it is turned now).
struct WindowPlacement: Equatable {
    var screen: CGSize
    var window: CGRect
}

/// What the iPhone Duo's layout needs to know that SwiftUI doesn't say, read once a second (and on demand) while the app shows:
/// how far down the strip the system's status area reaches (the only way the app has of noticing Live Activities -- ActivityKit
/// lists only the app's own), and where the window sits on the screen (the open Duo's split screen gives each app half of it, and
/// only the half at the strip's edge has the strip's inset).
///
/// The reach is read two ways (`StatusAreaGeometry.extent`, the greater wins): the status bar's frame (`UIWindowScene.statusBarManager`,
/// which was the whole of the first attempt and did not follow Live Activities), and the iOS 27.1 reserved regions of kind `.occlusion`
/// (`ReservedRegionReader`, the cutout and the Dynamic Island, as Apple reports them for the Duo's side bars). Whether either grows
/// with a Live Activity is not known: nothing here has run on a Duo, and the Debug tab's "Live Activity Guides" and readout show what
/// each says so it can be checked.
///
/// `trailing` is the same for the strip along the top (the open Duo held upright): how much room the top bars' rows leave at their end.
///
/// `extent` is what the strip's column is sized from (`NavBarMetrics.sideStripRoom`): nil while "Detect Live Activities" is off, or
/// nothing is reported (the closed Duo on its side), which keeps the fixed worst-case reserve. `detectedExtent` is the reading itself,
/// whatever the switch says, for the guides.
///
/// It also mirrors the preferences the layout depends on, so changing one re-lays-out at once without a restart.
@MainActor
final class StatusAreaProbe: ObservableObject {
    /// The status area's lower edge in points from the top of the screen; nil = not measured (setting off or nothing reported).
    @Published private(set) var extent: CGFloat?
    /// The same reading with the switch ignored.
    @Published private(set) var detectedExtent: CGFloat?
    /// Along the top (the open Duo held upright) a Live Activity widens the status area instead: how far in from the trailing edge it
    /// reaches (`StatusAreaGeometry.trailingReach`); nil like `extent`.
    @Published private(set) var trailing: CGFloat?
    /// The same reading with the switch ignored, for the Debug tab's readout.
    @Published private(set) var detectedTrailing: CGFloat?
    /// The status bar's raw frame, for the Debug tab's readout, whatever the setting says.
    @Published private(set) var reported: CGRect = .zero
    /// The active iOS 27.1 occlusion regions, in the screen's coordinates (empty before 27.1 or while the system reports none).
    @Published private(set) var occlusions: [CGRect] = []
    /// What `ReservedRegionReader` read, in the window's own coordinates (it is laid out in the window); `occlusions` is these moved by
    /// the window's place on the screen, so an offset window (a split screen, a windowed iPad) still reads from the screen's top.
    private var windowOcclusions: [CGRect] = []
    /// The window's place on the screen; nil when the system won't say (the layout then acts as if the window fills the screen).
    @Published private(set) var placement: WindowPlacement?
    /// `UserPreferences.duoOpenLayout` and `.duoStripWidth`, mirrored.
    @Published private(set) var openLayout: DuoOpenLayout = .bottomAndStrip
    @Published private(set) var knownStrip: CGFloat?
    /// `UserPreferences.detectsLiveActivities`, mirrored.
    @Published private(set) var detects = true
    /// Whether the guides are drawn: `UserPreferences.showsLiveActivityGuides`, and only for an admin (who has the Debug tab to change
    /// it; it starts off, and anyone else never sees developer lines).
    @Published private(set) var showsGuides = false
    private var guidesOn = false
    private var isAdmin = false

    /// Reads until cancelled (a `.task` of the tab container, so only while the app shows it).
    func run(preferences: UserPreferences) async {
        let watching = [
            preferences.$duoOpenLayout.sink { [weak self] value in MainActor.assumeIsolated { self?.openLayout = value } },
            preferences.$duoStripWidth.sink { [weak self] value in MainActor.assumeIsolated { self?.knownStrip = value } },
            preferences.$detectsLiveActivities.sink { [weak self] value in
                MainActor.assumeIsolated {
                    self?.detects = value
                    self?.sample()
                }
            },
            preferences.$showsLiveActivityGuides.sink { [weak self] value in
                MainActor.assumeIsolated {
                    self?.guidesOn = value
                    self?.updateGuides()
                }
            },
            preferences.$hasAdminAccount.sink { [weak self] value in
                MainActor.assumeIsolated {
                    self?.isAdmin = value
                    self?.updateGuides()
                }
            },
        ]
        defer { watching.forEach { $0.cancel() } }
        while !Task.isCancelled {
            sample()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// The reserved regions as `ReservedRegionReader` last read them (active occlusions only).
    func noteReserved(_ regions: [CGRect]) {
        let settled = SettledMeasurement.settled(windowOcclusions, measured: regions)
        guard settled != windowOcclusions else { return }
        windowOcclusions = settled
        sample()
    }

    private func updateGuides() { showsGuides = guidesOn && isAdmin }

    /// Reads now (the window was resized or moved), instead of at the next tick.
    func refresh() { sample() }

    private func sample() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        let frame = scene?.statusBarManager?.statusBarFrame ?? .zero
        if frame != reported { reported = frame }
        var place: WindowPlacement?
        if let scene, let window = scene.keyWindow ?? scene.windows.first {
            place = WindowPlacement(
                screen: scene.screen.bounds.size,
                window: window.convert(window.bounds, to: scene.screen.coordinateSpace))
        }
        if place != placement { placement = place }
        let origin = place?.window.origin ?? .zero
        let onScreen = windowOcclusions.map { $0.offsetBy(dx: origin.x, dy: origin.y) }
        if onScreen != occlusions { occlusions = onScreen }
        let reading = StatusAreaGeometry.extent(statusBar: frame, occlusions: onScreen)
        if reading != detectedExtent { detectedExtent = reading }
        let next = detects ? reading : nil
        if next != extent { withAnimation(Motion.smooth) { extent = next } }
        let sideways = place.flatMap {
            StatusAreaGeometry.trailingReach(screenWidth: $0.screen.width, statusBar: frame, occlusions: onScreen)
        }
        if sideways != detectedTrailing { detectedTrailing = sideways }
        let nextSideways = detects ? sideways : nil
        if nextSideways != trailing { withAnimation(Motion.smooth) { trailing = nextSideways } }
    }
}

/// Debug ("Live Activity Guides"): horizontal guide lines across the page, to see on a Duo with a Live Activity showing whether the
/// status area the system reports (`StatusAreaProbe.reported`, the reserved regions) reaches below it, and what detection would do with
/// it. `y` is in points from the top of the view, which the caller makes the container's top; the labels are staggered along the lines
/// so close ones don't overprint. Never takes a touch.
struct StatusGuides: View {
    struct Line: Identifiable {
        var id: String
        var y: CGFloat
        var label: String
        var color: Color
    }
    var lines: [Line]

    /// The guides, from the screen's top: what the status bar reports (when it does), the lowest edge of an occlusion region (when the
    /// system reports one), where detection would start the column, and where it starts now.
    static func lines(reported: CGRect, regionsBottom: CGFloat?, fixedTop: CGFloat, measuredTop: CGFloat?, safeTop: CGFloat) -> [Line] {
        var result: [Line] = []
        if reported.height > 0 {
            result.append(Line(id: "reads", y: reported.maxY - safeTop, label: "bar \(Int(reported.maxY.rounded()))", color: .red))
        }
        if let regionsBottom {
            result.append(Line(id: "regions", y: regionsBottom - safeTop, label: "regions \(Int(regionsBottom.rounded()))", color: .purple))
        }
        if let measuredTop {
            result.append(Line(id: "on", y: measuredTop - safeTop, label: "detect: \(Int(measuredTop.rounded()))", color: .orange))
        }
        result.append(Line(id: "fixed", y: fixedTop - safeTop, label: "now: \(Int(fixedTop.rounded()))", color: .blue))
        return result
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                Rectangle().fill(line.color).frame(height: 2).frame(maxWidth: .infinity)
                    .offset(y: line.y - 1)
                Text(line.label)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .background(line.color, in: Capsule())
                    .offset(x: 6 + CGFloat(index) * 84, y: line.y + 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Reads the iOS 27.1 occlusion regions (the Duo's cutout and Dynamic Island) in the full-bleed window's coordinates and hands the active
/// ones to the probe. Reserved regions are only available from a view's geometry, so this sits behind the app's content, covering the
/// whole window, and takes no touch. Before iOS 27.1 (or an SDK without the API, see the PR) it reads nothing.
struct ReservedRegionReader: View {
    let probe: StatusAreaProbe

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                // (Read in `body`, observed here: a read in `onAppear` can come back empty.)
                // measurement-ok: `noteReserved` settles it.
                .onChange(of: Self.occlusions(in: proxy), initial: true) { _, regions in probe.noteReserved(regions) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func occlusions(in proxy: GeometryProxy) -> [CGRect] {
        if #available(iOS 27.1, *) {
            return proxy.reservedRegions(kind: .occlusion, options: .includeInactive, layoutDirectionBehavior: .mirrors)
                .filter { $0.isActive }
                .map { $0.frame }
        }
        return []
    }
}
