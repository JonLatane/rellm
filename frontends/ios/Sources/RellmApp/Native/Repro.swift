import SwiftUI
import UIKit

// DIAGNOSTIC, NOT FOR main: times the calendar's vertical scroll with suspects switched off in turn.
@MainActor
final class Repro: NSObject, ObservableObject {
    static let shared = Repro()
    static let isOn = UserDefaults.standard.bool(forKey: "Repro")
    static let span = UserDefaults.standard.string(forKey: "ReproSpan") ?? "week"
    @Published var off = ""
    static let variants = ["", "phase", "noax", "neighbors", "empty"]
    static let cycles = UserDefaults.standard.bool(forKey: "ReproCycle")
    func on(_ name: String) -> Bool { off != name }

    private var frames = 0, maxGap = 0.0, last = 0.0, minY = CGFloat.infinity, maxY = -CGFloat.infinity, pageMin = CGFloat.infinity, pageMax = -CGFloat.infinity
    private var link: CADisplayLink?
    private var cpu = 0.0
    private var started = Date()
    private var order: [String] = []
    private var measuring = false
    static func log(_ s: String) { FileHandle.standardError.write(Data(("REPRO " + s + "\n").utf8)) }

    func start() {
        guard Self.isOn, link == nil else { return }
        link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
        if Self.cycles { DispatchQueue.main.asyncAfter(deadline: .now() + 14) { self.next(4) } }
        else { Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { self.state() } } }
    }
    private func next(_ rounds: Int) {
        if order.isEmpty { if rounds == 0 { Self.log("DONE"); return }; order = Self.variants.shuffled() }
        let rounds = order.count == Self.variants.count ? rounds - 1 : rounds
        off = order.removeFirst()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.frames = 0; self.maxGap = 0; self.minY = .infinity; self.maxY = -.infinity; self.pageMin = .infinity; self.pageMax = -.infinity
            self.cpu = Self.mainCPU(); self.started = Date(); self.measuring = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                self.measuring = false
                let t = Date().timeIntervalSince(self.started)
                Self.log(String(format: "V %@ fps=%.1f maxgap=%.0fms cpu=%.0f%% hours=%.0f page=%.0f", self.off.isEmpty ? "baseline" : self.off, Double(self.frames) / t, self.maxGap * 1000, (Self.mainCPU() - self.cpu) / t * 100, self.maxY - self.minY, self.pageMax - self.pageMin))
                self.next(rounds)
            }
        }
    }
    private static func mainCPU() -> Double {
        var info = thread_basic_info(); var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(mach_thread_self(), thread_flavor_t(THREAD_BASIC_INFO), $0, &count) } }
        return Double(info.user_time.seconds + info.system_time.seconds) + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
    }
    private func scrolls() -> [UIScrollView] {
        var found: [UIScrollView] = []
        func visit(_ v: UIView) { if let s = v as? UIScrollView, s.bounds.width > 300 { found.append(s) }; v.subviews.forEach(visit) }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { scene.windows.forEach(visit) }
        return found
    }
    private weak var hours: UIScrollView?
    private weak var outer: UIScrollView?
    @objc private func tick(_ l: CADisplayLink) {
        guard Self.cycles else { return }
        if measuring {
            frames += 1
            if last > 0 { maxGap = max(maxGap, l.timestamp - last) }
            if hours?.window == nil { hours = scrolls().first { abs($0.contentSize.height - 1172) < 3 && $0.convert($0.bounds, to: nil).minX > 0 } }
            if outer == nil, let h = hours { var v = h.superview; while let c = v, !(c is UIScrollView) { v = c.superview }; outer = v as? UIScrollView }
            if let y = hours?.contentOffset.y { minY = min(minY, y); maxY = max(maxY, y) }
            if let y = outer?.contentOffset.y { pageMin = min(pageMin, y); pageMax = max(pageMax, y) }
        }
        last = l.timestamp
    }
    var title = "", page = "", preview = false
    private func state() {
        let s = scrolls().filter { $0.window != nil }.map { "[\(Int($0.convert($0.bounds, to: nil).minX)) h\(Int($0.bounds.height)) c\(Int($0.contentSize.height)) y\(Int($0.contentOffset.y))]" }.joined()
        Self.log("S tab=\(page) preview=\(preview) title=\(title) \(s)")
    }
}
struct ReproMarker: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: UIView, context: Context) {}
}
extension View {
    @ViewBuilder func reproIf<V: View>(_ on: Bool, _ change: (Self) -> V) -> some View { if on { change(self) } else { self } }
}
