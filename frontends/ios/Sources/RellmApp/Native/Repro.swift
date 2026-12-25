import SwiftUI
import UIKit

// DIAGNOSTIC, NOT FOR main: opens a made-up conversation, counts what may loop, and switches suspects off by launch argument.
enum Repro {
    static let messages = UserDefaults.standard.integer(forKey: "ReproMessages")
    static let page = UserDefaults.standard.string(forKey: "ReproPage") ?? "thread"
    nonisolated(unsafe) static var off: Set<String> = []
    /// The variant being timed: which suspects are off, and what is on.
    static let variants: [(String, Set<String>)] = [
        ("event", []), ("thread", []), ("history", ["nohistory"]), ("few", ["all"]), ("nofield", ["field"]), ("nostrip", ["strip"]),
    ]
    static let hitches = UserDefaults.standard.integer(forKey: "ReproHitches")
    static let frames = FrameGaps()
    static let oldStrip = UserDefaults.standard.string(forKey: "ReproStrip") == "old"
    static let slow = UserDefaults.standard.double(forKey: "ReproSlow")
    static var strip: Animation? { slow > 0 ? .smooth(duration: slow) : Motion.smooth }
    static var isOn: Bool { messages > 0 }
    static func keeps(_ name: String) -> Bool { !off.contains(name) }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var counts: [String: Int] = [:]
    nonisolated(unsafe) private static var last: [String: String] = [:]
    static func count(_ name: String, _ value: @autoclosure () -> String = "") {
        guard isOn else { return }
        let text = value()
        lock.lock(); defer { lock.unlock() }
        counts[name, default: 0] += 1
        last[name] = text
    }

    nonisolated(unsafe) static var beat = Date()
    static func startWatch() {
        guard isOn else { return }
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in beat = Date() }
        for (name, label) in [(UIApplication.didEnterBackgroundNotification, "background"), (UIApplication.willEnterForegroundNotification, "foreground")] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in print("REPRO event \(label)"); fflush(stdout) }
        }
        Thread.detachNewThread {
            while true {
                Thread.sleep(forTimeInterval: 1)
                lock.lock()
                let line = counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)[\(last[$0.key] ?? "")]" }.joined(separator: " ")
                counts = [:]
                lock.unlock()
                print("REPRO main-silent=\(String(format: "%.1f", Date().timeIntervalSince(beat))) \(line)")
                fflush(stdout)
            }
        }
    }

    static func history(host: String, userId: String) -> [MessageItem] { made(host: host, userId: userId, from: -500) }

    static func made(host: String, userId: String, from: Int) -> [MessageItem] {
        let source = FeedSource(kind: .rellm, host: host)
        let me = FeedAuthor(id: userId, source: source, name: "Demo Dana", handle: "@demo-dana")
        let other = FeedAuthor(id: "demo-9", source: source, name: "Demo Eli", handle: "@demo-eli")
        let words = "This is a made-up message that wraps onto a few lines so that rows have different heights. "
        return (from..<messages).map { i -> MessageItem in
            let text = String(repeating: words, count: abs(i) % 4 + 1)
            return MessageItem(
                id: "m\(i)", sender: i % 3 == 0 ? me : other, groupId: "g1", members: [me, other], subject: nil,
                body: [.paragraph([.text(text, [])])], rawBody: text, createdAt: Date(timeIntervalSinceNow: Double(i - messages) * 600), read: i < messages - 2)
        }
    }

    static func snapshot(host: String, userId: String) -> InboxSnapshot {
        InboxSnapshot(threads: MessageThread.group(made(host: host, userId: userId, from: 0)), tags: [], friendTagModeration: .unmoderated, viewerId: userId)
    }
}

extension View {
    @ViewBuilder func reproIf<V: View>(_ name: String, _ off: Set<String>, _ change: (Self) -> V) -> some View {
        if !off.contains(name) { change(self) } else { self }
    }
}

/// Frames and main-thread CPU time while a page is pushed.
final class FrameGaps: NSObject {
    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var gaps: [(at: Double, ms: Double)] = []
    private var cpuAt: [Double] = []
    private var cpuStart = 0.0
    private func cpu() -> Double {
        var t = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
        return Double(t.tv_sec) * 1000 + Double(t.tv_nsec) / 1e6
    }
    func start() {
        gaps = []; cpuAt = []; began = CACurrentMediaTime(); last = began; cpuStart = cpu()
        link = CADisplayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common)
    }
    @objc private func tick() {
        let now = CACurrentMediaTime()
        gaps.append(((now - began) * 1000, (now - last) * 1000)); cpuAt.append(cpu() - cpuStart); last = now
    }
    func stop(_ name: String) {
        link?.invalidate(); link = nil
        // The first gap is the page being built, before anything moves; the later ones are the stutter.
        let long = gaps.filter { $0.ms > 34 }
        let cpu600 = Array(zip(gaps, cpuAt)).last(where: { $0.0.at <= 2400 })?.1 ?? 0
        print("REPRO push \(name) frames=\(gaps.count) lost=\(Int(long.map { $0.ms - 17 }.reduce(0, +))) cpu2400=\(Int(cpu600)) cpu=\(Int(cpuAt.last ?? 0)) gaps=\(long.map { "\(Int($0.at)):\(Int($0.ms))" })"); fflush(stdout)
    }
}
