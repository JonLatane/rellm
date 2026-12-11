package org.rellm.core.feed

import com.google.protobuf.Timestamp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import org.rellm.core.HttpStatusException
import org.rellm.core.RpcException
import org.rellm.core.feed.RellmDataSource.MessageItem
import org.rellm.core.feed.RellmDataSource.TagItem
import rellm.InboxOuterClass
import rellm.VisibilityModeration
import java.time.Instant

/**
 * What one account's inbox holds, exactly as `StreamInbox` last described it: the snapshot a connection starts from (or a replay of changes on top of
 * what is already held), then one [InboxOuterClass.InboxEvent] per change. Pure data and two reductions, the Kotlin counterpart of the web app's
 * `Shared.Inbox`, so they are unit-tested without a connection.
 */
data class InboxContents(
    /** Newest first, like the server's listing. */
    val messages: List<MessageItem> = emptyList(),
    val tags: List<TagItem> = emptyList(),
    val friendTagModeration: VisibilityModeration.Moderation = VisibilityModeration.Moderation.UNMODERATED,
    /** The account's own subscriptions, newest first. */
    val subscriptions: List<FulfillmentThread> = emptyList(),
    /** Every subscription on the server (admins only), newest first. */
    val fulfillment: List<FulfillmentThread> = emptyList(),
) {
    /** One change. An event with no entity means it was removed (or is no longer visible to the account); unknown kinds are ignored. */
    fun applying(kind: InboxOuterClass.InboxEventKind, entityId: String, message: MessageItem? = null, tag: TagItem? = null, subscription: FulfillmentThread? = null, fulfillmentSubscription: FulfillmentThread? = null): InboxContents = when (kind) {
        InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_MESSAGE -> copy(messages = upsert(messages, { it.id }, { it.createdAt }, entityId, message).take(MAX_MESSAGES))
        InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_TAG -> copy(tags = upsert(tags, { it.postId }, { it.createdAt }, entityId, tag))
        InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_SUBSCRIPTION -> copy(subscriptions = upsert(subscriptions, { it.id }, { it.createdAt }, entityId, subscription))
        InboxOuterClass.InboxEventKind.INBOX_EVENT_KIND_FULFILLMENT -> copy(fulfillment = upsert(fulfillment, { it.id }, { it.createdAt }, entityId, fulfillmentSubscription))
        else -> this
    }

    companion object {
        /** The most messages kept per account: the snapshot is one page and events only add to it, so a long-open app is capped rather than growing for ever. */
        const val MAX_MESSAGES = 1000

        /** Replaces the item with this id in place, adds it in its newest-first position if it is new, or drops it when there is no replacement. */
        fun <T> upsert(items: List<T>, idOf: (T) -> String, instantOf: (T) -> Instant, entityId: String, replacement: T?): List<T> {
            if (replacement == null) return items.filter { idOf(it) != entityId }
            if (items.any { idOf(it) == entityId }) return items.map { if (idOf(it) == entityId) replacement else it }
            val (newer, older) = items.partition { instantOf(it) >= instantOf(replacement) }
            return newer + replacement + older
        }
    }
}

/** Where a stream stands, for the spinner and for deciding whether a poll is needed. */
enum class StreamState {
    /** Opening, or waiting for the server's first frame. */
    CONNECTING,
    LIVE,
    /** Between connections, until the retry timer fires. */
    WAITING,
    /** Closed on purpose (the app was in the background for a while); reopened, resuming, when it is back. */
    PAUSED,
    /** The server doesn't have `StreamInbox`: the app asks `GetInbox` on a timer instead. */
    UNSUPPORTED,
}

/** One open `StreamInbox` call. */
interface InboxConnection : java.io.Closeable {
    /** The next frame, or null when the server ended the stream cleanly. Throws when it ends any other way. */
    suspend fun next(): InboxOuterClass.InboxFrame?
}

/**
 * Keeps one account's stream open (the counterpart of the web app's `Shared.InboxStreams`):
 *  - a connection that delivered a frame is reopened at once, resuming from the last cursor -- a clean end (the server ends a stream when the session's
 *    tokens run out), a lost network and an expired token are all just that;
 *  - one that never got anywhere backs off 1 s, 2 s, 4 s ... up to 30 s, with a little deterministic jitter;
 *  - `ResourceExhausted` (too many streams for the user) waits a minute;
 *  - an `Unauthenticated` end makes the next attempt check the token first ([connect]'s `verifyToken`);
 *  - a server without `StreamInbox` (`Unimplemented`, or an HTTP 404/405/501) ends the loop as [StreamState.UNSUPPORTED].
 * A connection that stays silent is cut by the transport's idle timeout (the server's heartbeat is every 25 s) and counts as a failed one.
 */
class InboxStreamLoop(
    private val connect: suspend (resumeFrom: Timestamp?, verifyToken: Boolean) -> InboxConnection,
    private val onState: (StreamState) -> Unit,
    private val onFrame: suspend (InboxOuterClass.InboxFrame) -> Unit,
    initialCursor: Timestamp? = null,
    private val sleep: suspend (Long) -> Unit = { delay(it) },
) {
    /** Where to resume from: the cursor of the last frame *taken in* (kept by the caller across a pause). */
    var cursor: Timestamp? = initialCursor
        private set

    /** Runs until cancelled, or until the server turns out not to have `StreamInbox`. */
    suspend fun run() {
        var failures = 0
        var generation = 0
        var unauthenticated = false
        while (true) {
            generation += 1
            onState(StreamState.CONNECTING)
            var gotFrame = false
            var waitMs: Long? = null
            try {
                connect(cursor, unauthenticated).use { connection ->
                    unauthenticated = false
                    while (true) {
                        val frame = connection.next() ?: break
                        if (!gotFrame) { gotFrame = true; onState(StreamState.LIVE) }
                        onFrame(frame)
                        // Only a frame that was taken in moves the resume point: one that failed (or was cut off by a cancel) while being applied is
                        // asked for again, never skipped.
                        if (frame.hasCursor()) cursor = frame.cursor
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: RpcException) {
                when (e.code) {
                    RpcException.UNIMPLEMENTED -> { onState(StreamState.UNSUPPORTED); return }
                    RpcException.RESOURCE_EXHAUSTED -> waitMs = TOO_MANY_STREAMS_MS
                    RpcException.UNAUTHENTICATED -> unauthenticated = true
                }
            } catch (e: HttpStatusException) {
                if (e.status in UNSUPPORTED_HTTP) { onState(StreamState.UNSUPPORTED); return }
            } catch (_: Exception) {
                // A network failure, a stream cut by the idle timeout, an account whose session ended: a failed attempt like any other.
            }
            if (gotFrame) failures = 0
            onState(StreamState.WAITING)
            sleep(waitMs ?: if (gotFrame) REOPEN_MS else backoffMillis(failures, generation))
            if (!gotFrame) failures += 1
        }
    }

    companion object {
        /** A stream that got somewhere is reopened after only this beat, so one the server keeps ending at once can't spin. */
        const val REOPEN_MS = 200L
        const val TOO_MANY_STREAMS_MS = 60_000L
        val UNSUPPORTED_HTTP = setOf(404, 405, 501)

        /** 1 s, 2 s, 4 s ... 30 s, plus up to 20% that depends on the attempt, so several accounts' streams don't all return in the same instant. */
        fun backoffMillis(failures: Int, generation: Int): Long {
            val base = minOf(30_000.0, 1000.0 * (1 shl minOf(5, failures)))
            val jitter = ((generation * 7919) % 21) / 100.0
            return (base * (1 + jitter)).toLong()
        }
    }
}
