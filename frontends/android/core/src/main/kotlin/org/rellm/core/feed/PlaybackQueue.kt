package org.rellm.core.feed

/**
 * The app's one playback queue, audio and video together, as the Elm app's (`Shared.AudioPlayerPanel`) and iOS's `PlaybackQueue.swift`. Each item is
 * in it once. Starting something makes it the current entry and puts what was queued after it; the players only play whichever entry is current.
 * Pure and immutable: `PlaybackCenter` does what it says.
 */
data class PlaybackQueue(val items: List<MediaItem> = emptyList(), val currentId: String? = null) {
    enum class Placement { NEXT, LAST }

    val currentIndex: Int? get() = items.indexOfFirst { it.id == currentId }.takeIf { it >= 0 }
    val current: MediaItem? get() = currentIndex?.let(items::get)
    val next: MediaItem? get() = currentIndex?.let { items.getOrNull(it + 1) }
    val previous: MediaItem? get() = currentIndex?.let { items.getOrNull(it - 1) }

    /** The unbroken run of audio around the current track: what the system's player is given, so its own next and previous work. Empty for a video. */
    val audioRun: List<MediaItem>
        get() {
            val at = currentIndex ?: return emptyList()
            if (items[at].kind != MediaKind.AUDIO) return emptyList()
            return items.take(at).takeLastWhile { it.kind == MediaKind.AUDIO } + items.drop(at).takeWhile { it.kind == MediaKind.AUDIO }
        }

    /** [item] becomes current; [following] (the rest of the list it was chosen from) and then the existing queue come after it, each item once. */
    fun playNow(item: MediaItem, following: List<MediaItem> = emptyList()): PlaybackQueue =
        if (!accepts(item)) this else PlaybackQueue((listOf(item) + following.filter(::accepts)).map(::bound).plus(items).distinctBy { it.id }, item.id)

    /** A copy from a list of everyone's media takes the account it is already queued with, so meeting it again there never undoes that. */
    private fun bound(item: MediaItem): MediaItem =
        if (item.accountId != null) item else items.firstOrNull { it.id == item.id }?.accountId?.let { item.copy(accountId = it) } ?: item

    /** Queues [item] right after the current one, or at the end (moving it if it was already queued). With nothing current it becomes current instead, and should start. */
    fun enqueue(item: MediaItem, placement: Placement): PlaybackQueue {
        if (!accepts(item) || item.id == currentId) return this
        if (current == null) return playNow(item)
        val others = items.filter { it.id != item.id }
        val at = if (placement == Placement.NEXT) others.indexOfFirst { it.id == currentId } + 1 else others.size
        return copy(items = others.take(at) + bound(item) + others.drop(at))
    }

    /** Makes an entry already in the queue current. */
    fun select(id: String): PlaybackQueue = if (items.any { it.id == id }) copy(currentId = id) else this

    /** Moves one entry [offset] places down (up when negative), as far as there is room. */
    fun move(id: String, offset: Int): PlaybackQueue {
        val index = items.indexOfFirst { it.id == id }
        if (index < 0) return this
        val others = items.toMutableList()
        val item = others.removeAt(index)
        others.add((index + offset).coerceIn(0, others.size), item)
        return copy(items = others)
    }

    /** An entry was dropped on another: it takes that one's place. */
    fun moveOnto(id: String, target: String): PlaybackQueue {
        val from = items.indexOfFirst { it.id == id }
        val to = items.indexOfFirst { it.id == target }
        return if (from < 0 || to < 0) this else move(id, to - from)
    }

    /** Takes an entry out. Taking out the current one makes the one after it current (else the one before). */
    fun remove(id: String): PlaybackQueue {
        val index = items.indexOfFirst { it.id == id }
        if (index < 0) return this
        val left = items.filter { it.id != id }
        return PlaybackQueue(left, if (id == currentId) left.getOrNull(index.coerceAtMost(left.size - 1))?.id else currentId)
    }

    /**
     * The reader closed the video that was current. Only audio has a bar to wait in, so the nearest track (after it, else before it) becomes current, to be
     * played from there; with no track there is nothing left that shows the queue, and it empties.
     */
    fun closeVideo(id: String): PlaybackQueue {
        val index = currentIndex?.takeIf { id == currentId } ?: return this
        val track = items.drop(index + 1).firstOrNull { it.kind == MediaKind.AUDIO } ?: items.take(index).lastOrNull { it.kind == MediaKind.AUDIO } ?: return PlaybackQueue()
        return PlaybackQueue(items.filter { it.id != id }, track.id)
    }

    /** Takes out everything but what is playing. */
    fun clearOthers(): PlaybackQueue = copy(items = items.filter { it.id == currentId })

    /** An item was edited: the queue shows it as it is now, still played as the account it was queued with. */
    fun update(item: MediaItem): PlaybackQueue = copy(items = items.map { if (it.id == item.id) item.copy(accountId = it.accountId) else it })

    /** The accounts whose own tokens the queue's files need, for as long as they are queued. */
    val accountIds: Set<String> get() = items.mapNotNullTo(HashSet()) { it.accountId }

    companion object {
        /** Audio, or a video that isn't a silent loop, with a file to play. */
        fun accepts(item: MediaItem): Boolean = (item.kind == MediaKind.AUDIO || (item.kind == MediaKind.VIDEO && !item.isLoopingClip)) && item.fileUrl != null
    }
}
