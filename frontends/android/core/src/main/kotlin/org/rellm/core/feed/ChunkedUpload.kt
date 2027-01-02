package org.rellm.core.feed

import kotlinx.coroutines.delay
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long

/**
 * How a file reaches a server's media: in one request (`POST /media`) if it is small, else in chunks (`protos/rellm.proto`, *HTTP-based
 * media endpoints*), since a CDN refuses large requests. What is sent, in which order, and what follows from each answer; the app does
 * the sending. Twins: the web app's `Shared.Uploads.Chunks` and iOS's `ChunkedUpload`. Keep the three, and their tests, in step.
 */
object ChunkedUpload {
    /** What the server said about an upload it started. */
    data class Started(val uploadId: String, val chunkBytes: Long, val chunkCount: Int)

    sealed interface Step {
        /** The file in one request. */
        data object Whole : Step
        data object Start : Step
        /** Chunk [number], from 1. */
        data class Chunk(val upload: Started, val number: Int) : Step
        data class Finish(val upload: Started) : Step
    }

    /** What came back; [status] 0 is no answer at all: the connection failed. */
    data class Answer(val status: Int, val body: String = "") {
        val isOk get() = status in 200..299
    }

    sealed interface Next {
        data class Go(val step: Step) : Next
        /** The same step again, after so many milliseconds. [counts]: whether it was a failure (as opposed to "still working on it"). */
        data class Again(val afterMillis: Long, val counts: Boolean) : Next
        data class Done(val mediaId: String) : Next
        data class Failed(val message: String) : Next
    }

    class Refused(override val message: String) : Exception(message)

    /** Files up to this size go in one request, as they always have. Larger ones may not get through a CDN that way. */
    const val WHOLE_FILE_BYTES = 32L * 1024 * 1024
    /** The most a server takes in one request. */
    const val SINGLE_REQUEST_BYTES = 250L * 1024 * 1024
    /** How many failures in a row end an upload: with the pauses between them, about two minutes without a connection. */
    const val MAX_FAILURES = 8

    fun firstStep(fileBytes: Long): Step = if (fileBytes > WHOLE_FILE_BYTES) Step.Start else Step.Whole

    /** Where chunk [number] starts and how many bytes it has. */
    fun offset(upload: Started, number: Int): Long = (number - 1) * upload.chunkBytes
    fun length(upload: Started, fileBytes: Long, number: Int): Long = (fileBytes - offset(upload, number)).coerceIn(0, upload.chunkBytes)

    fun path(step: Step): String = when (step) {
        Step.Whole -> "/media"
        Step.Start -> "/media/uploads"
        is Step.Chunk -> "/media/uploads/${step.upload.uploadId}/chunks/${step.number}"
        is Step.Finish -> "/media/uploads/${step.upload.uploadId}/finish"
    }

    fun cancelPath(upload: Started): String = "/media/uploads/${upload.uploadId}/cancel"

    /** How many of the file's bytes are there when [sent] bytes of the current step are. */
    fun bytesSent(step: Step, fileBytes: Long, sent: Long): Long = when (step) {
        Step.Whole -> sent
        Step.Start -> 0
        is Step.Chunk -> offset(step.upload, step.number) + minOf(sent, length(step.upload, fileBytes, step.number))
        is Step.Finish -> fileBytes
    }

    /** What to do about the answer to [step], after [failures] failures of it in a row. */
    fun next(fileBytes: Long, step: Step, failures: Int, answer: Answer): Next = when (step) {
        // A whole file that got no answer may have arrived: sending it again could make a second copy.
        Step.Whole -> if (answer.isOk) Next.Done(answer.body.trim()) else Next.Failed(reason(answer))
        Step.Start -> when {
            answer.isOk -> started(answer.body)?.let { Next.Go(Step.Chunk(it, 1)) } ?: withoutChunks(fileBytes)
            answer.status == 404 || answer.status == 405 -> withoutChunks(fileBytes)
            answer.status == 429 -> Next.Failed(reason(answer))
            else -> retry(failures, answer)
        }
        is Step.Chunk -> when {
            !answer.isOk -> retry(failures, answer)
            step.number < step.upload.chunkCount -> Next.Go(Step.Chunk(step.upload, step.number + 1))
            else -> Next.Go(Step.Finish(step.upload))
        }
        is Step.Finish -> when {
            answer.isOk -> Next.Done(answer.body.trim())
            // An earlier request, cut off on its way back, is still at it.
            answer.status == 409 -> Next.Again(5_000, counts = false)
            else -> retry(failures, answer)
        }
    }

    /**
     * Takes a file through every step and answers its media ID. [send] makes one request (with a fresh access token each time: a large
     * upload outlives one); what it throws ends the upload. [started] hears of the upload once the server has one.
     */
    suspend fun run(fileBytes: Long, started: (Started) -> Unit = {}, pause: suspend (Long) -> Unit = { delay(it) }, send: suspend (Step) -> Answer): String {
        var step = firstStep(fileBytes)
        var failures = 0
        while (true) {
            when (val next = next(fileBytes, step, failures, send(step))) {
                is Next.Go -> {
                    if (step == Step.Start && next.step is Step.Chunk) started(next.step.upload)
                    step = next.step
                    failures = 0
                }
                is Next.Again -> {
                    if (next.counts) failures += 1
                    pause(next.afterMillis)
                }
                is Next.Done -> return next.mediaId
                is Next.Failed -> throw Refused(next.message)
            }
        }
    }

    private fun started(body: String): Started? = runCatching {
        val json = Json.parseToJsonElement(body).jsonObject
        Started(json.getValue("upload_id").jsonPrimitive.content, json.getValue("chunk_bytes").jsonPrimitive.long, json.getValue("chunk_count").jsonPrimitive.int)
    }.getOrNull()?.takeIf { it.chunkBytes > 0 && it.chunkCount > 0 }

    /** A server from before it took chunks. */
    private fun withoutChunks(fileBytes: Long): Next =
        if (fileBytes <= SINGLE_REQUEST_BYTES) Next.Go(Step.Whole) else Next.Failed("This server can't take files over 250 MB until it is updated.")

    /** 401: the next try gets a fresh access token. */
    private fun retry(failures: Int, answer: Answer): Next {
        val mayPass = answer.status == 0 || answer.status >= 500 || answer.status in setOf(401, 408, 409, 429)
        return if (mayPass && failures + 1 < MAX_FAILURES) Next.Again(minOf(30_000L, 1_000L shl failures), counts = true) else Next.Failed(reason(answer))
    }

    /** The server's own words if it gave any (a CDN's error page isn't), else what the status means. */
    fun reason(answer: Answer): String {
        val words = answer.body.trim()
        return when {
            answer.status == 0 -> "Couldn't reach the server. Check your connection, then try again."
            words.isNotEmpty() && words.length <= 300 && !words.startsWith("<") && !words.startsWith("{") -> words
            answer.status == 413 -> "That file is too large for this server."
            answer.status == 401 || answer.status == 403 -> "You're not allowed to upload here."
            answer.status < 500 -> "The server refused that file."
            else -> "The upload failed. Try again."
        }
    }
}
