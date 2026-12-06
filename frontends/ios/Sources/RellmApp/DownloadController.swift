import UIKit
import WebKit

/// Saves what the web app offers for download -- a media file's "Download" link (`<a download>`,
/// `/media/<id>?download=true`) -- and hands it to the share sheet, where the person can save it to Files, AirDrop it,
/// open it in another app, ... A `WKWebView` does nothing with a download on its own.
///
/// Files go to a temporary directory of their own and are deleted once the share sheet closes.
@MainActor
final class DownloadController: NSObject, WKDownloadDelegate {
    /// Where each download in progress is being written.
    private var destinations: [ObjectIdentifier: URL] = [:]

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
        guard let webView = download.webView, let presenter = Self.topViewController(of: webView) else {
            Self.removeDirectory(of: file)
            return
        }
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        share.completionWithItemsHandler = { _, _, _, _ in Self.removeDirectory(of: file) }
        // On iPad the sheet is a popover, and needs something to point at.
        share.popoverPresentationController?.sourceView = webView
        share.popoverPresentationController?.sourceRect = CGRect(
            x: webView.bounds.midX, y: webView.bounds.midY, width: 0, height: 0)
        presenter.present(share, animated: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if let file = destinations.removeValue(forKey: ObjectIdentifier(download)) { Self.removeDirectory(of: file) }
        // Cancelled by the person (or by us, above): nothing to say.
        if (error as NSError).domain == NSURLErrorDomain, (error as NSError).code == NSURLErrorCancelled { return }
        guard let webView = download.webView, let presenter = Self.topViewController(of: webView) else { return }
        let alert = UIAlertController(
            title: "Download Failed", message: "The file couldn't be downloaded. Please try again.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        presenter.present(alert, animated: true)
    }

    private static func topViewController(of view: UIView) -> UIViewController? {
        var top = view.window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    private static func removeDirectory(of file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
}
