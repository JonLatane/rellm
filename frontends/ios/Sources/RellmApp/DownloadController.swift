import UIKit
import WebKit

/// Saves what the web app offers for download -- a media file's "Download" link (`<a download>`,
/// `/media/<id>?download=true`) -- and hands it to the share sheet, where the person can save it to Files, AirDrop it,
/// open it in another app, ... A `WKWebView` does nothing with a download on its own.
///
/// Files go to a temporary directory of their own and are deleted once the share sheet closes. One that finishes
/// while the page that asked is off screen (another tab is showing) is offered from the frontmost window instead, and
/// one that finishes with no window to show anything in waits until the app is active again. Sheets are shown one at a
/// time, in the order the downloads finished.
@MainActor
final class DownloadController: NSObject, WKDownloadDelegate {
    /// Where each download in progress is being written.
    private var destinations: [ObjectIdentifier: URL] = [:]
    /// A download that finished and hasn't been offered yet (and the page it came from, if that still exists).
    private struct Finished {
        let file: URL
        weak var webView: WKWebView?
    }
    /// Finished downloads waiting their turn (or for somewhere to be offered from), whether one of our share sheets is
    /// open, and what wakes us to try again when there was no window to show one in.
    private var finished: [Finished] = []
    private var sharing = false
    private var activeObserver: NSObjectProtocol?

    /// Takes over a download WebKit started (from a navigation, or `WKWebView.startDownload`).
    func adopt(_ download: WKDownload) {
        download.delegate = self
    }

    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String
    ) async -> URL? {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Downloads", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil  // cancels the download
        }
        let fallback = response.url?.lastPathComponent ?? "download"
        let file = directory.appendingPathComponent(Downloads.safeFilename(suggestedFilename, fallback: fallback))
        destinations[ObjectIdentifier(download)] = file
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = destinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        finished.append(Finished(file: file, webView: download.webView))
        offerNext()
    }

    /// Offers the oldest finished download, if no share sheet of ours is open (UIKit shows one sheet at a time, and a
    /// second one presented during the first's animation is silently dropped: the next waits for the first to close).
    private func offerNext() {
        guard !sharing, let next = finished.first else { return }
        // The page that started it may be off screen by now (the person switched tabs while it downloaded): the file is
        // still theirs, so offer it from whatever is on screen rather than dropping it.
        guard present(next.file, from: next.webView) else {
            // Nothing to present from (the app is in the background, say): keep the file, offer it when we're back.
            if activeObserver == nil {
                activeObserver = NotificationCenter.default.addObserver(
                    forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.offerNext() }
                }
            }
            return
        }
        finished.removeFirst()
        if finished.isEmpty, let observer = activeObserver {
            NotificationCenter.default.removeObserver(observer)
            activeObserver = nil
        }
    }

    /// Shows the share sheet for `file` from `webView`'s window if it has one, else from the app's frontmost window,
    /// and offers the next download when it closes. False if there is nowhere to show it.
    private func present(_ file: URL, from webView: UIView?) -> Bool {
        let anchor: UIView
        let presenter: UIViewController
        if let webView, let top = Self.topViewController(in: webView.window) {
            anchor = webView
            presenter = top
        } else if let window = Self.activeWindow(), let top = Self.topViewController(in: window) {
            anchor = window
            presenter = top
        } else {
            return false
        }
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        share.completionWithItemsHandler = { [weak self] _, _, _, _ in
            Self.removeDirectory(of: file)
            MainActor.assumeIsolated {
                self?.sharing = false
                self?.offerNext()
            }
        }
        // On iPad the sheet is a popover, and needs something to point at.
        share.popoverPresentationController?.sourceView = anchor
        share.popoverPresentationController?.sourceRect = CGRect(
            x: anchor.bounds.midX, y: anchor.bounds.midY, width: 0, height: 0)
        sharing = true
        presenter.present(share, animated: true)
        return true
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if let file = destinations.removeValue(forKey: ObjectIdentifier(download)) { Self.removeDirectory(of: file) }
        // Cancelled by the person (or by us, above): nothing to say.
        if (error as NSError).domain == NSURLErrorDomain, (error as NSError).code == NSURLErrorCancelled { return }
        guard let presenter = Self.topViewController(in: download.webView?.window ?? Self.activeWindow()) else { return }
        let alert = UIAlertController(
            title: "Download Failed", message: "The file couldn't be downloaded. Please try again.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        presenter.present(alert, animated: true)
    }

    /// The window the person is looking at: the key window of a foreground scene.
    private static func activeWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first { $0.activationState == .foregroundActive }
        return (active?.windows.first(where: \.isKeyWindow)) ?? active?.windows.first
    }

    private static func topViewController(in window: UIWindow?) -> UIViewController? {
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    private static func removeDirectory(of file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
}
