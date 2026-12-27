import Foundation

/// How a Rellm server's video is asked for: as HLS (`/media/hls/<id>/master.m3u8`: short pieces in several sizes, of which the player
/// takes what the connection keeps up with) where the server has that on (`ServerBranding.streamsVideo`), else as the one MP4 at
/// `/media/<id>`. A server answers 404 for a video it can't stream (not converted yet, WebM), so whoever plays the stream falls back
/// to the file. The Android app's `VideoStream` is the twin.
enum VideoStream {
    /// A stream that hasn't opened after this many seconds gives way to the file.
    static let patience = 5.0
    /// Seconds of video enough to begin with (the system's own player waits until it expects never to stall).
    static let enoughToBegin = 1.0

    /// The media ID of a video that is a file on the Rellm server it is from; nil for anything else.
    static func mediaId(of item: MediaItem) -> String? {
        guard item.kind == .video, !item.isExternal, !item.isLoopingClip, item.source.kind == .rellm, let url = item.fileURL, url.scheme == "https",
            let host = url.host?.lowercased(), (url.port.map { "\(host):\($0)" } ?? host) == item.source.host.lowercased()
        else { return nil }
        let parts = url.pathComponents
        return parts.count == 3 && parts[1] == "media" && !parts[2].isEmpty ? parts[2] : nil
    }

    /// The stream of `item`, if it could have one (token-less, like `fileURL`).
    static func playlist(of item: MediaItem) -> URL? {
        guard let id = mediaId(of: item), item.contentType != "video/webm", let url = item.fileURL,
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.path = "/media/hls/\(id)/master.m3u8"
        parts.query = nil
        return parts.url
    }

    /// Whether playing can begin with `ahead` seconds loaded, `left` (nil: unknown) before the end.
    static func canBegin(ahead: Double, left: Double?) -> Bool {
        guard ahead.isFinite, ahead > 0 else { return false }
        if let left, left.isFinite, left > 0 { return ahead >= min(enoughToBegin, left - 0.1) }
        return ahead >= enoughToBegin
    }
}
