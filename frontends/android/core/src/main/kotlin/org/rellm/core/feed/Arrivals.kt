package org.rellm.core.feed

/**
 * Which rows of a list have just been loaded, and so animate into place (the web app's `UI.Flip.enter`, iOS's `Arrivals`). A lazy list makes a
 * row whenever it is scrolled to, so the row can't tell by itself; and a list opened with its rows already loaded shows them as they are.
 */
class Arrivals {
    enum class Change {
        NONE,
        /** Rows were loaded (whatever else changed): they make room for themselves as they grow. */
        ARRIVED,
        /** Rows only left, or changed places. */
        MOVED,
    }

    enum class Entrance {
        /** It is in place. */
        NONE,
        /** It opens where it is, its room already kept. */
        OPEN,
        /** It grows from nothing, pushing what is after it along. */
        GROW,
    }

    private var keys: List<String>? = null
    private val since = HashMap<String, Long>()
    private val growing = HashSet<String>()

    /** The list now holds [current]. The first call only says what is there to start with. */
    fun note(current: List<String>, now: Long): Change {
        val before = keys
        keys = current
        if (before == null || before == current) return Change.NONE
        val present = current.toHashSet()
        since.entries.removeAll { it.key !in present || now - it.value >= FRESH_MILLIS }
        if (since.isEmpty()) growing.clear()
        val fresh = present - before.toHashSet()
        for (key in fresh) since[key] = now
        return if (fresh.isEmpty()) Change.MOVED else Change.ARRIVED
    }

    /**
     * How the row being made now comes in. Only the first few of a batch grow: rows with no height yet all fit on the screen, so a lazy list
     * would make every one of them at once.
     */
    fun entrance(key: String, now: Long): Entrance {
        val arrived = since[key] ?: return Entrance.NONE
        if (now - arrived >= FRESH_MILLIS) return Entrance.NONE
        return if (key in growing || (growing.size < MOST_GROWING && growing.add(key))) Entrance.GROW else Entrance.OPEN
    }

    companion object {
        /** How long after it was loaded a row made for the first time still animates in: a busy screen makes it late. */
        const val FRESH_MILLIS = 600L
        const val DURATION_MILLIS = 250
        const val MOST_GROWING = 8

        /** [current] with the rows it no longer has, each still after the one it followed in [before]: what to draw while they go. */
        fun <T> withLeaving(current: List<T>, before: List<T>, key: (T) -> String): List<T> {
            val present = current.mapTo(HashSet(), key)
            val rows = current.toMutableList()
            before.forEachIndexed { index, row ->
                if (key(row) in present) return@forEachIndexed
                val previous = before.getOrNull(index - 1)?.let(key)
                rows.add(rows.indexOfFirst { key(it) == previous } + 1, row)
            }
            return rows
        }
    }
}
