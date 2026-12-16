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
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.Response
import okio.BufferedSink
import okio.source
import org.rellm.app.AppModel
import org.rellm.core.ServerEndpoint
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.MediaUpload
import org.rellm.core.feed.UploadProgress
import java.io.IOException
import kotlin.coroutines.resume

/** Uploads files to the signed-in account's server (`POST /media`), one at a time, from the picker's content addresses (never held in memory). */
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
                val token = app.accounts.accessToken(account.id)
                val body = object : RequestBody() {
                    override fun contentType() = file.type.toMediaTypeOrNull()
                    override fun contentLength() = file.size
                    override fun writeTo(sink: BufferedSink) {
                        val stream = app.appContext.contentResolver.openInputStream(file.uri) ?: throw IOException("Can't read ${file.name}")
                        stream.source().use { source ->
                            var sent = 0L
                            while (true) {
                                val read = source.read(sink.buffer, 64 * 1024)
                                if (read < 0) break
                                sink.emitCompleteSegments()
                                sent += read
                                val shown = (state as? State.Uploading)?.fraction ?: 0.0
                                state = State.Uploading(file.name, picked.size - index, maxOf(shown, progress.fraction(index, sent)))
                            }
                        }
                    }
                }
                val request = Request.Builder().url(endpoint.url("/media")).post(body)
                    .header("Authorization", token).header("Filename", MediaUpload.headerSafe(file.name)).header("Content-Type", file.type).build()
                val response = client.newCall(request).await()
                response.use {
                    if (!it.isSuccessful) { state = State.Failed(MediaUpload.failureMessage(it.code)); return@withContext uploaded }
                    val id = it.body.string().trim()
                    if (id.isNotEmpty()) uploaded += id
                }
            } catch (e: CancellationException) {
                state = State.Idle
                throw e
            } catch (e: Exception) {
                state = State.Failed("The upload didn't finish. Check your connection and try again.")
                return@withContext uploaded
            }
        }
        state = State.Idle
        uploaded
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
