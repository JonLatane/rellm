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
/// lists only the app's own -- and a guess that the status bar's frame grows with them), and where the window sits on the screen
/// (the open Duo's split screen gives each app half of it, and only the half at the strip's edge has the strip's inset).
/// Nothing here has run on a Duo: the Debug tab's readout shows what the system reports so it can be checked.
///
/// `extent` is what the strip's column is sized from (`NavBarMetrics.sideStripRoom`): nil while "Detect Live Activities" is Off or Check, or
/// the system reports no status bar (the closed Duo on its side), which keeps the fixed worst-case reserve.
///
/// It also mirrors the preferences the layout depends on, so changing one re-lays-out at once without a restart.
@MainActor
final class StatusAreaProbe: ObservableObject {
    /// The status area's lower edge in points from the top of the screen; nil = not measured (setting off or nothing reported).
    @Published private(set) var extent: CGFloat?
    /// The raw reading, for the Debug tab's readout, whatever the setting says.
    @Published private(set) var reported: CGRect = .zero
    /// The window's place on the screen; nil when the system won't say (the layout then acts as if the window fills the screen).
    @Published private(set) var placement: WindowPlacement?
    /// `UserPreferences.duoOpenLayout`, `.duoStripWidth` and `.liveActivityMode`, mirrored.
    @Published private(set) var openLayout: DuoOpenLayout = .bottomAndStrip
    @Published private(set) var knownStrip: CGFloat?
    /// `UserPreferences.liveActivityMode`, mirrored.
    @Published private(set) var mode: LiveActivityMode = .check
    /// Whether the Check guides are drawn: in Check mode, and only for an admin (who has the Debug tab to change it; Check is the
    /// default, so anyone else would otherwise see developer lines).
    @Published private(set) var showsGuides = false
    private var isAdmin = false

    /// Reads until cancelled (a `.task` of the tab container, so only while the app shows it).
    func run(preferences: UserPreferences) async {
        let watching = [
            preferences.$duoOpenLayout.sink { [weak self] value in MainActor.assumeIsolated { self?.openLayout = value } },
            preferences.$duoStripWidth.sink { [weak self] value in MainActor.assumeIsolated { self?.knownStrip = value } },
            preferences.$liveActivityMode.sink { [weak self] value in
                MainActor.assumeIsolated {
                    self?.mode = value
                    self?.showsGuides = value == .check && self?.isAdmin == true
                    self?.sample()
                }
            },
            preferences.$hasAdminAccount.sink { [weak self] value in
                MainActor.assumeIsolated {
                    self?.isAdmin = value
                    self?.showsGuides = self?.mode == .check && value
                }
            },
        ]
        defer { watching.forEach { $0.cancel() } }
        while !Task.isCancelled {
            sample()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Reads now (the window was resized or moved), instead of at the next tick.
    func refresh() { sample() }

    private func sample() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        let frame = scene?.statusBarManager?.statusBarFrame ?? .zero
        if frame != reported { reported = frame }
        let next: CGFloat? = mode == .measured && frame.height > 0 ? frame.maxY : nil
        if next != extent { withAnimation(Motion.smooth) { extent = next } }
        var place: WindowPlacement?
        if let scene, let window = scene.keyWindow ?? scene.windows.first {
            place = WindowPlacement(
                screen: scene.screen.bounds.size,
                window: window.convert(window.bounds, to: scene.screen.coordinateSpace))
        }
        if place != placement { placement = place }
    }
}

/// Debug (Detect Live Activities: Check): horizontal guide lines across the page, to see on a Duo with a Live Activity showing whether
/// the status area the system reports (`StatusAreaProbe.reported`) reaches below it, and what "On" would do with it. `y` is in points from the top of the view, which the caller makes the
/// container's top; the labels are staggered along the lines so close ones don't overprint. Never takes a touch.
struct StatusGuides: View {
    struct Line: Identifiable {
        var id: String
        var y: CGFloat
        var label: String
        var color: Color
    }
    var lines: [Line]

    /// The three guides, from the screen's top: what the system reports (when it reports a status bar), the fixed reserve, the column.
    static func lines(reported: CGRect, fixedTop: CGFloat, measuredTop: CGFloat?, safeTop: CGFloat) -> [Line] {
        var result: [Line] = []
        if reported.height > 0 {
            result.append(Line(id: "reads", y: reported.maxY - safeTop, label: "reads \(Int(reported.maxY.rounded()))", color: .red))
        }
        if let measuredTop {
            result.append(Line(id: "on", y: measuredTop - safeTop, label: "On: \(Int(measuredTop.rounded()))", color: .orange))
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
                    .offset(x: 6 + CGFloat(index) * 96, y: line.y + 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
