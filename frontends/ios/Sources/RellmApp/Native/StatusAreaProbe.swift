import SwiftUI
import UIKit

/// How far down the system's status area reaches on the iPhone Duo's side strip, read from the status bar's frame once a second --
/// the only way the app has of noticing Live Activities (ActivityKit lists only the app's own, not other apps'), and a guess that the
/// frame grows with them. Nothing here has run on a Duo: the Debug Settings readout shows what the system reports so it can be checked.
///
/// `extent` is what the strip's column is sized from (`NavBarMetrics.sideStripRoom`): nil while "Detect Live Activities" is off or
/// the system reports no status bar (the closed Duo on its side), which keeps the fixed worst-case reserve.
@MainActor
final class StatusAreaProbe: ObservableObject {
    /// The status area's lower edge in points from the top of the screen; nil = not measured (setting off or nothing reported).
    @Published private(set) var extent: CGFloat?
    /// The raw reading, for the Debug Settings readout, whatever the setting says.
    @Published private(set) var reported: CGRect = .zero

    /// Reads until cancelled (a `.task` of the tab container, so only while the app shows it).
    func run(preferences: UserPreferences) async {
        while !Task.isCancelled {
            sample(detecting: preferences.detectsLiveActivities)
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func sample(detecting: Bool) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        let frame = scene?.statusBarManager?.statusBarFrame ?? .zero
        if frame != reported { reported = frame }
        let next: CGFloat? = detecting && frame.height > 0 ? frame.maxY : nil
        if next != extent { withAnimation(Motion.smooth) { extent = next } }
    }
}
