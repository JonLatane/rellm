package org.rellm.core.feed

/**
 * How a Rellm server's video is asked for: as HLS (`/media/hls/<id>/master.m3u8`: short pieces in several sizes, of which the player takes what the
 * connection keeps up with) where the server has that on (`ServerBranding.streamsVideo`) and the video is a long one, else as the one MP4 at
 * `/media/<id>`, which starts sooner. No server says how long a video is, so one is opened from its file, whose header does, and changes to the stream
 * before it begins if it turns out to be long. A server answers 404 for a video it can't stream (not converted yet, WebM), so whoever plays the stream
 * falls back to the file. The iOS app's `VideoStream` is the twin.
 */
object VideoStream {
    /** A stream that hasn't opened after this long gives way to the file. */
    const val PATIENCE_MS = 5000L
    /** A video at least this long is worth the slower start of its stream. */
    const val LONG_MS = 60_000L

    private val file = Regex("^https://([^/?#]+)/media/([A-Za-z0-9_-]+)(?:[?#].*)?$")

    /** The media ID of a video that is a file on the Rellm server it is from; null for anything else. */
    fun mediaId(item: MediaItem): String? {
        if (item.kind != MediaKind.VIDEO || item.isExternal || item.isLoopingClip || item.source.kind != SourceKind.RELLM) return null
        val match = file.find(item.fileUrl ?: return null) ?: return null
        return match.groupValues[2].takeIf { match.groupValues[1].equals(item.source.host, ignoreCase = true) }
    }

    /** The stream of [item], if it could have one (token-less, like `fileUrl`) and is long enough; [lengthMs] null: not known yet. */
    fun playlist(item: MediaItem, lengthMs: Long?): String? {
        if (lengthMs == null || lengthMs < LONG_MS) return null
        val id = mediaId(item) ?: return null
        if (item.contentType == "video/webm") return null
        return item.fileUrl!!.substringBefore("/media/") + "/media/hls/$id/master.m3u8"
    }
}
