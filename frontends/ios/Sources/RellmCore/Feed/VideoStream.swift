import Foundation

/// How a Rellm server's video is asked for: as HLS (`/media/hls/<id>/master.m3u8`: short pieces in several sizes, of which the player
/// takes what the connection keeps up with) where the server has that on (`ServerBranding.streamsVideo`) and the video is a long one,
/// else as the one MP4 at `/media/<id>`, which starts sooner. No server says how long a video is, so one is opened from its file, whose
/// header does, and changes to the stream before it begins if it turns out to be long. A server answers 404 for a video it can't stream (not converted yet, WebM), so whoever plays the stream falls back
/// to the file. The Android app's `VideoStream` is the twin.
enum VideoStream {
    /// A stream that hasn't opened after this many seconds gives way to the file.
    static let patience = 5.0
    /// A video at least this many seconds long is worth the slower start of its stream.
    static let long = 60.0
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

    /// The stream of `item`, if it could have one (token-less, like `fileURL`) and is long enough; `length` in seconds, nil: not known yet.
    static func playlist(of item: MediaItem, length: Double?) -> URL? {
        guard let length, length.isFinite, length >= long, let id = mediaId(of: item), item.contentType != "video/webm", let url = item.fileURL,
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
