package org.rellm.core.feed

import kotlinx.coroutines.runBlocking
import org.rellm.core.feed.ChunkedUpload.Answer
import org.rellm.core.feed.ChunkedUpload.Next
import org.rellm.core.feed.ChunkedUpload.Step
import kotlin.test.Test
import kotlin.test.assertEquals

/** The web app's `UploadChunksTests` and iOS's `ChunkedUploadTests` hold the same rules: change them in all three or in none. */
class ChunkedUploadTests {
    private val mb = 1024L * 1024
    private val started = ChunkedUpload.Started("u", 16 * mb, 3)
    private val startedJson = """{"upload_id":"u","chunk_bytes":16777216,"chunk_count":3}"""

    private fun next(step: Step, status: Int, body: String = "", failures: Int = 0, size: Long = 40 * mb) =
        ChunkedUpload.next(size, step, failures, Answer(status, body))

    @Test fun onlyLargeFilesGoInChunks() {
        assertEquals(Step.Whole, ChunkedUpload.firstStep(32 * mb))
        assertEquals(Step.Start, ChunkedUpload.firstStep(32 * mb + 1))
        assertEquals(Step.Whole, ChunkedUpload.firstStep(-1), "a provider that doesn't say how large the file is")
    }

    @Test fun stepsFollowEachOther() {
        assertEquals(Next.Go(Step.Chunk(started, 1)), next(Step.Start, 200, startedJson))
        assertEquals(Next.Go(Step.Chunk(started, 2)), next(Step.Chunk(started, 1), 200))
        assertEquals(Next.Go(Step.Finish(started)), next(Step.Chunk(started, 3), 200))
        assertEquals(Next.Done("5Kx"), next(Step.Finish(started), 200, "5Kx\n"))
        assertEquals(Next.Done("5Kx"), next(Step.Whole, 200, "5Kx"))
    }

    @Test fun chunksCoverTheFile() {
        assertEquals(0L to 16 * mb, ChunkedUpload.offset(started, 1) to ChunkedUpload.length(started, 40 * mb, 1))
        assertEquals(32 * mb to 8 * mb, ChunkedUpload.offset(started, 3) to ChunkedUpload.length(started, 40 * mb, 3))
        assertEquals(36 * mb, ChunkedUpload.bytesSent(Step.Chunk(started, 3), 40 * mb, 4 * mb))
        assertEquals("/media/uploads/u/chunks/3", ChunkedUpload.path(Step.Chunk(started, 3)))
        assertEquals("/media/uploads/u/finish", ChunkedUpload.path(Step.Finish(started)))
    }

    @Test fun whatMayPassIsTriedAgain() {
        for (status in listOf(0, 401, 408, 409, 429, 500, 503, 524)) {
            assertEquals(Next.Again(1_000, true), next(Step.Chunk(started, 2), status), "$status")
        }
        assertEquals(Next.Again(8_000, true), next(Step.Chunk(started, 2), 0, failures = 3))
        assertEquals(Next.Again(30_000, true), next(Step.Chunk(started, 2), 0, failures = 6))
        assertEquals(Next.Failed("Couldn't reach the server. Check your connection, then try again."), next(Step.Chunk(started, 2), 0, failures = 7))
        assertEquals(Next.Again(5_000, false), next(Step.Finish(started), 409, failures = 7))
        assertEquals(Next.Failed("Couldn't reach the server. Check your connection, then try again."), next(Step.Whole, 0), "it may have arrived")
    }

    @Test fun refusalsAreToldInTheServersWords() {
        val full = "This upload (750 MB) would exceed your storage limit (512 MB of 1 GB used)."
        assertEquals(Next.Failed(full), next(Step.Start, 413, full))
        assertEquals(Next.Failed("Too many uploads at once."), next(Step.Start, 429, "Too many uploads at once."))
        assertEquals(Next.Failed("This upload was canceled or has expired."), next(Step.Chunk(started, 1), 404, "This upload was canceled or has expired."))
        assertEquals(Next.Failed("That file is too large for this server."), next(Step.Whole, 413, "<html>cloudflare</html>"))
        assertEquals(Next.Failed("You're not allowed to upload here."), next(Step.Whole, 403))
        assertEquals(Next.Failed("The server refused that file."), next(Step.Whole, 422))
        assertEquals(Next.Failed("The upload failed. Try again."), next(Step.Whole, 502))
    }

    @Test fun aServerFromBeforeChunksGetsTheWholeFile() {
        assertEquals(Next.Go(Step.Whole), next(Step.Start, 404))
        assertEquals(Next.Go(Step.Whole), next(Step.Start, 405))
        assertEquals(Next.Go(Step.Whole), next(Step.Start, 200, "<!DOCTYPE html>"))
        assertEquals(Next.Failed("This server can't take files over 250 MB until it is updated."), next(Step.Start, 404, size = 251 * mb))
    }

    @Test fun aRunSendsEveryChunkAndRepeatsALostOne() = runBlocking {
        val sent = mutableListOf<Step>()
        val pauses = mutableListOf<Long>()
        var upload: ChunkedUpload.Started? = null
        val id = ChunkedUpload.run(40 * mb, started = { upload = it }, pause = { pauses += it }) { step ->
            sent += step
            when {
                step == Step.Start -> Answer(200, startedJson)
                step is Step.Chunk && step.number == 2 && sent.size == 3 -> Answer(0)
                step is Step.Finish -> Answer(200, "5Kx")
                else -> Answer(200)
            }
        }
        assertEquals("5Kx", id)
        assertEquals(started, upload)
        assertEquals(listOf(1_000L), pauses)
        assertEquals(listOf(Step.Start) + listOf(1, 2, 2, 3).map { Step.Chunk(started, it) } + Step.Finish(started), sent)
    }
}
