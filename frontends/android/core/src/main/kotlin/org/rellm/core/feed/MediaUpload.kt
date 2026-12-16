package org.rellm.core.feed

import rellm.VisibilityModeration

/** What `POST /media` needs and what to tell the reader when it refuses. */
object MediaUpload {
    /** A header value is ASCII with no line breaks; anything else would make the request fail (or split the header). */
    fun headerSafe(name: String): String {
        val cleaned = name.map { if (it.code in 0x20..0x7E) it else '_' }.joinToString("").trim()
        return (cleaned.ifEmpty { "upload" }).take(120)
    }

    /** The server turns a refused upload into a short message (`413` with the limit that was hit); this is what to say. */
    fun failureMessage(status: Int): String = when (status) {
        413 -> "That file is over your storage limit."
        401, 403 -> "You're not allowed to upload here."
        in 400..499 -> "The server refused that file."
        else -> "The upload failed. Try again."
    }
}

/** How far along a batch of uploads is, by bytes (so one big video isn't counted the same as a small photo). */
class UploadProgress(sizes: List<Long>) {
    private val sizes = sizes.map { maxOf(0L, it) }
    val totalBytes: Long get() = sizes.sum()

    /** 0..1 while file [index] has had [sent] of its bytes sent (files before it are done). An empty batch is done. */
    fun fraction(index: Int, sent: Long): Double {
        val total = totalBytes
        if (total <= 0) return if (sizes.isEmpty()) 1.0 else maxOf(0, minOf(index, sizes.size)).toDouble() / sizes.size
        val done = sizes.take(maxOf(0, index)).sum()
        val current = if (index in sizes.indices) minOf(maxOf(0L, sent), sizes[index]) else 0L
        return minOf(1.0, (done + current).toDouble() / total)
    }

    companion object {
        /** "42%". */
        fun percent(fraction: Double): String = "${(minOf(1.0, maxOf(0.0, fraction)) * 100).toInt()}%"
    }
}

/** Who can see a post, event or group, as the composers offer it. */
enum class VisibilityChoice(val label: String, val summary: String, val proto: VisibilityModeration.Visibility) {
    PRIVATE("Private", "Only you", VisibilityModeration.Visibility.PRIVATE),
    LIMITED("Limited", "People you follow or who follow you", VisibilityModeration.Visibility.LIMITED),
    SERVER_PUBLIC("Server Public", "Anyone signed in to this server", VisibilityModeration.Visibility.SERVER_PUBLIC),
    GLOBAL_PUBLIC("Global Public", "Anyone, including people who aren't signed in", VisibilityModeration.Visibility.GLOBAL_PUBLIC),
    DIRECT("Direct", "Only the people it is shared with", VisibilityModeration.Visibility.DIRECT);

    companion object {
        fun of(proto: VisibilityModeration.Visibility?): VisibilityChoice? = entries.firstOrNull { it.proto == proto }
    }
}
