package org.rellm.core.feed

/** Where rows that are gone from a list stand while they animate out of it. */
object LeavingRows {
    /** [now]'s rows in their order, with those only [before] had kept right after the row they followed. */
    fun merge(before: List<String>, now: List<String>): List<String> {
        val merged = now.toMutableList()
        val staying = now.toSet()
        before.forEachIndexed { index, key ->
            if (key !in staying) merged.add(if (index == 0) 0 else merged.indexOf(before[index - 1]) + 1, key)
        }
        return merged
    }
}
