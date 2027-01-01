package org.rellm.app.ui

import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okio.BufferedSink
import okio.buffer
import okio.source
import org.rellm.app.AppModel
import org.rellm.core.ServerEndpoint
import org.rellm.core.accounts.AccountException
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.ChunkedUpload
import org.rellm.core.feed.MediaUpload
import org.rellm.core.feed.UploadProgress
import java.io.IOException
import kotlin.coroutines.resume

/** Uploads files to the signed-in account's server, one at a time, large ones in chunks ([ChunkedUpload]), from the picker's content addresses (never held in memory). */
class MediaUploader(private val app: AppModel) {
    sealed interface State {
        data object Idle : State
        /** `fraction` is 0..1 across the whole batch. */
        data class Uploading(val name: String, val remaining: Int, val fraction: Double) : State
        data class Failed(val message: String) : State
    }

    var state by mutableStateOf<State>(State.Idle)
        private set

    private val client = org.rellm.core.OkHttpTransport.defaultClient.newBuilder().callTimeout(java.time.Duration.ZERO).readTimeout(java.time.Duration.ofMinutes(2)).writeTimeout(java.time.Duration.ofMinutes(2)).build()

    private class Picked(val uri: Uri, val name: String, val size: Long, val type: String)

    private fun describe(uri: Uri): Picked {
        val resolver = app.appContext.contentResolver
        var name = uri.lastPathSegment?.substringAfterLast('/') ?: "upload"
        var size = -1L
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 }?.let { cursor.getString(it)?.let { n -> name = n } }
                cursor.getColumnIndex(OpenableColumns.SIZE).takeIf { it >= 0 && !cursor.isNull(it) }?.let { size = cursor.getLong(it) }
            }
        }
        return Picked(uri, name, size, resolver.getType(uri) ?: "application/octet-stream")
    }

    /** Uploads [files] as [account] and answers the IDs the server gave them (`POST /media` replies with the new media's ID), so a caller can pick out exactly its own uploads. */
    suspend fun upload(files: List<Uri>, account: RellmAccount): List<String> = withContext(Dispatchers.IO) {
        val endpoint = ServerEndpoint(account.host)
        if (endpoint == null) { state = State.Failed("That server's address isn't valid."); return@withContext emptyList() }
        // A document provider may refuse or fail while describing a file: that is a failed upload, not a crash.
        val picked = try { files.map(::describe) } catch (e: CancellationException) { throw e } catch (e: Exception) {
            state = State.Failed("Couldn't read the file you picked. Try picking it again.")
            return@withContext emptyList()
        }
        val progress = UploadProgress(picked.map { it.size })
        val uploaded = mutableListOf<String>()
        for ((index, file) in picked.withIndex()) {
            state = State.Uploading(file.name, picked.size - index, progress.fraction(index, 0))
            try {
                val id = uploadFile(file, account, endpoint) { sent ->
                    val shown = (state as? State.Uploading)?.fraction ?: 0.0
                    state = State.Uploading(file.name, picked.size - index, maxOf(shown, progress.fraction(index, sent)))
                }
                if (id.isNotEmpty()) uploaded += id
            } catch (e: CancellationException) {
                state = State.Idle
                throw e
            } catch (e: ChunkedUpload.Refused) {
                state = State.Failed(e.message)
                return@withContext uploaded
            } catch (e: Exception) {
                state = State.Failed("The upload didn't finish. Check your connection and try again.")
                return@withContext uploaded
            }
        }
        state = State.Idle
        uploaded
    }

    /** Sends one file and answers its media ID. [report] hears how many of its bytes are there. */
    private suspend fun uploadFile(file: Picked, account: RellmAccount, endpoint: ServerEndpoint, report: (Long) -> Unit): String {
        var underway: ChunkedUpload.Started? = null
        try {
            return ChunkedUpload.run(file.size, started = { underway = it }) { step ->
                val token = try { app.accounts.accessToken(account.id) } catch (e: CancellationException) { throw e } catch (e: AccountException) {
                    throw ChunkedUpload.Refused("Sign in again to upload.")
                } catch (e: Exception) { return@run ChunkedUpload.Answer(0) }
                // A file that can't be read is no lost connection: trying again wouldn't help.
                var unreadable: IOException? = null
                try {
                    val request = Request.Builder().url(endpoint.url(ChunkedUpload.path(step)))
                        .header("Authorization", token)
                        .post(body(file, step, { unreadable = it }) { report(ChunkedUpload.bytesSent(step, file.size, it)) })
                    if (step == ChunkedUpload.Step.Whole || step == ChunkedUpload.Step.Start) {
                        request.header("Filename", MediaUpload.headerSafe(file.name)).header("Content-Type", file.type)
                    }
                    if (step == ChunkedUpload.Step.Start) request.header("Upload-Length", file.size.toString())
                    client.newCall(request.build()).await().use { ChunkedUpload.Answer(it.code, it.body.string()) }
                        .also { if (it.status == 401) app.accounts.refreshAfterRejection(account.id) }
                } catch (e: IOException) {
                    unreadable?.let { throw ChunkedUpload.Refused("Couldn't read the file you picked. Try picking it again.") }
                    ChunkedUpload.Answer(0)
                }
            }
        } catch (e: Exception) {
            underway?.let { cancel(it, account, endpoint) }
            throw e
        }
    }

    /** What [step] sends: the file, its chunk, or nothing for one that only asks something. */
    private fun body(file: Picked, step: ChunkedUpload.Step, unreadable: (IOException) -> Unit, report: (Long) -> Unit): RequestBody {
        val (offset, length) = when (step) {
            ChunkedUpload.Step.Whole -> 0L to file.size
            is ChunkedUpload.Step.Chunk -> ChunkedUpload.offset(step.upload, step.number) to ChunkedUpload.length(step.upload, file.size, step.number)
            else -> return ByteArray(0).toRequestBody(null)
        }
        return object : RequestBody() {
            override fun contentType() = file.type.toMediaTypeOrNull()
            override fun contentLength() = length
            override fun writeTo(sink: BufferedSink) {
                fun <T> reading(read: () -> T): T = try { read() } catch (e: IOException) { unreadable(e); throw e }
                val stream = reading { app.appContext.contentResolver.openInputStream(file.uri) ?: throw IOException("Can't read the file") }
                stream.source().buffer().use { source ->
                    reading { source.skip(offset) }
                    var sent = 0L
                    while (length < 0 || sent < length) {
                        val read = reading { source.read(sink.buffer, if (length < 0) 64 * 1024L else minOf(64 * 1024L, length - sent)) }
                        if (read < 0) break
                        sink.emitCompleteSegments()
                        sent += read
                        report(sent)
                    }
                }
            }
        }
    }

    /** Lets the server drop what it has of an upload that was given up. Best effort: it sweeps up by itself in the end. */
    private suspend fun cancel(upload: ChunkedUpload.Started, account: RellmAccount, endpoint: ServerEndpoint) = withContext(NonCancellable) {
        try {
            val request = Request.Builder().url(endpoint.url(ChunkedUpload.cancelPath(upload))).header("Authorization", app.accounts.accessToken(account.id))
                .post(ByteArray(0).toRequestBody(null)).build()
            client.newCall(request).enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) {}
                override fun onResponse(call: Call, response: Response) = response.close()
            })
        } catch (_: Exception) {}
    }

    fun clear() { state = State.Idle }

    private suspend fun Call.await(): Response = suspendCancellableCoroutine { cont ->
        cont.invokeOnCancellation { cancel() }
        enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) { if (cont.isActive) cont.resumeWith(Result.failure(e)) }
            override fun onResponse(call: Call, response: Response) { cont.resume(response) }
        })
    }
}

/** A determinate progress bar for the uploader's current state ("Uploading photo.jpg (+2 more) · 42%"); nothing when idle. */
@Composable
fun UploadStatus(uploader: MediaUploader, modifier: Modifier = Modifier) {
    when (val state = uploader.state) {
        MediaUploader.State.Idle -> {}
        is MediaUploader.State.Uploading -> Column(modifier.fillMaxWidth().semantics { contentDescription = "Uploading ${state.name}, ${UploadProgress.percent(state.fraction)}" }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            LinearProgressIndicator(progress = { state.fraction.toFloat() }, modifier = Modifier.fillMaxWidth())
            Row {
                Text("Uploading ${state.name}${if (state.remaining > 1) " (+${state.remaining - 1} more)" else ""}", Modifier.weight(1f), fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, color = LocalAppTheme.current.muted)
                Text(UploadProgress.percent(state.fraction), fontSize = 12.sp, color = LocalAppTheme.current.muted)
            }
        }
        is MediaUploader.State.Failed -> Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(state.message, Modifier.weight(1f), color = MaterialTheme.colorScheme.error, fontSize = 13.sp)
            TextButton(onClick = uploader::clear) { Text("OK") }
        }
    }
}
