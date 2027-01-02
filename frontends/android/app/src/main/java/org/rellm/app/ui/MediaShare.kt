package org.rellm.app.ui

import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.rellm.app.AppModel
import org.rellm.core.feed.MediaItem
import java.io.File
import java.util.UUID

/**
 * Sharing a media file: the app fetches it itself and hands the local copy to the system share sheet (open in another app, save, send). The
 * account's token only ever goes to the server it belongs to -- never into a link given to the browser, where it would sit in the address bar
 * and history -- and each copy lives in the cache for [KEEP_MS] (long enough for the app it was handed to to read it, however many other shares
 * follow), then goes with the next share, so private media doesn't pile up on the device.
 */
object MediaShare {
    private const val KEEP_MS = 60 * 60_000L

    private val client by lazy { org.rellm.core.OkHttpTransport.defaultClient.newBuilder().callTimeout(java.time.Duration.ofMinutes(10)).build() }

    /** The file as a content URI for the share sheet, or null when it couldn't be fetched. */
    suspend fun export(context: Context, app: AppModel, item: MediaItem): android.net.Uri? = withContext(Dispatchers.IO) {
        val url = item.fileUrl ?: return@withContext null
        val root = File(context.cacheDir, "shared_media")
        // What earlier shares left, once their recipients have had their chance (each share has its own folder, so this never touches one still
        // being written or not yet read).
        val now = System.currentTimeMillis()
        root.listFiles()?.filter { share -> now - share.walk().maxOf { it.lastModified() } > KEEP_MS }?.forEach { it.deleteRecursively() }
        val folder = File(root, UUID.randomUUID().toString())
        try {
            folder.mkdirs()
            (app.fileClient ?: client).newCall(Request.Builder().url(app.authorize(item, url)).build()).execute().use { response ->
                if (!response.isSuccessful) { folder.deleteRecursively(); return@withContext null }
                // The title is what the person named it and may carry no extension; the served name says what kind of file it is.
                val served = response.header("Content-Disposition")?.let { Regex("filename=\"?([^\";]+)\"?").find(it)?.groupValues?.get(1) }
                    ?: url.substringBefore('?').substringAfterLast('/')
                val extension = served.substringAfterLast('.', "").takeIf { it.length in 1..8 && it.all(Char::isLetterOrDigit) }
                var name = item.title.replace(Regex("[/\\\\:*?\"<>|]"), "-").trim().ifEmpty { served.ifEmpty { "file" } }.take(100)
                if (extension != null && !name.endsWith(".$extension", ignoreCase = true)) name += ".$extension"
                val file = File(folder, name)
                response.body.byteStream().use { input -> file.outputStream().use { input.copyTo(it) } }
                FileProvider.getUriForFile(context, "${context.packageName}.shared", file)
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            folder.deleteRecursively()
            throw e
        } catch (_: Exception) {
            folder.deleteRecursively()
            null
        }
    }

    fun share(context: Context, uri: android.net.Uri, contentType: String) {
        val send = Intent(Intent.ACTION_SEND).setType(contentType.ifBlank { "*/*" }).putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
    }
}
