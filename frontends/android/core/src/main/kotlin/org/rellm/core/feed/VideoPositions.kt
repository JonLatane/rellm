package org.rellm.core.feed

/**
 * Where each video was left, so one picks up where it was. Kept on the device only, newest 200 (the iOS app's `VideoPositions`): a video within
 * its last 10 seconds counts as watched and starts over, and one left in its first 5 seconds starts from the top.
 */
class VideoPositions(entries: Map<String, Entry> = emptyMap(), private val limit: Int = 200) {
    data class Entry(val millis: Long, val savedAt: Long)

    private val map = LinkedHashMap(entries)

    val size: Int get() = map.size

    fun position(id: String): Long? = map[id]?.millis?.takeIf { it > START_THRESHOLD_MS }

    fun set(id: String, millis: Long, durationMs: Long?, now: Long) {
        if (millis < 0) return
        if (durationMs != null && durationMs > 0 && millis > durationMs - WATCHED_MS) map.remove(id) else map[id] = Entry(millis, now)
        if (map.size > limit) map.entries.sortedBy { it.value.savedAt }.take(map.size - limit).forEach { map.remove(it.key) }
    }

    fun forget(id: String) { map.remove(id) }

    /** One entry a line: `id<TAB>millis<TAB>savedAt`. */
    fun encode(): String = map.entries.joinToString("\n") { "${it.key}\t${it.value.millis}\t${it.value.savedAt}" }

    companion object {
        const val START_THRESHOLD_MS = 5_000L
        const val WATCHED_MS = 10_000L

        fun decode(text: String?, limit: Int = 200): VideoPositions {
            val entries = LinkedHashMap<String, Entry>()
            text.orEmpty().lineSequence().forEach { line ->
                val parts = line.split('\t')
                if (parts.size == 3) {
                    val ms = parts[1].toLongOrNull() ?: return@forEach
                    val at = parts[2].toLongOrNull() ?: return@forEach
                    entries[parts[0]] = Entry(ms, at)
                }
            }
            return VideoPositions(entries, limit)
        }
    }
}
