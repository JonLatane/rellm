import SwiftUI
import UIKit

// DIAGNOSTIC, NOT FOR main: opens a made-up conversation, counts what may loop, and switches suspects off by launch argument.
enum Repro {
    static let messages = UserDefaults.standard.integer(forKey: "ReproMessages")
    static let page = UserDefaults.standard.string(forKey: "ReproPage") ?? "thread"
    static let off = Set((UserDefaults.standard.string(forKey: "ReproOff") ?? "").split(separator: ",").map(String.init))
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

    static func snapshot(host: String, userId: String) -> InboxSnapshot {
        let source = FeedSource(kind: .rellm, host: host)
        let me = FeedAuthor(id: userId, source: source, name: "Demo Dana", handle: "@demo-dana")
        let other = FeedAuthor(id: "demo-9", source: source, name: "Demo Eli", handle: "@demo-eli")
        let words = "This is a made-up message that wraps onto a few lines so that rows have different heights. "
        let items = (0..<messages).map { i -> MessageItem in
            let text = String(repeating: words, count: i % 4 + 1)
            return MessageItem(
                id: "m\(i)", sender: i % 3 == 0 ? me : other, groupId: "g1", members: [me, other], subject: nil,
                body: [.paragraph([.text(text, [])])], rawBody: text, createdAt: Date(timeIntervalSinceNow: Double(i - messages) * 600), read: i < messages - 2)
        }
        return InboxSnapshot(threads: MessageThread.group(items), tags: [], friendTagModeration: .unmoderated, viewerId: userId)
    }
}

extension View {
    @ViewBuilder func reproIf<V: View>(_ name: String, _ change: (Self) -> V) -> some View {
        if Repro.keeps(name) { change(self) } else { self }
    }
}
