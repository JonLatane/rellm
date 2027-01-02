package org.rellm.app

import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import java.util.Collections

/** The server's `POST /media` routes, answered inside the process (nothing goes on the network). */
class UploadServer {
    class Upload(val path: String, val headers: okhttp3.Headers, val bytes: Long)

    val uploads: MutableList<Upload> = Collections.synchronizedList(mutableListOf())

    /** What a request is answered with: its status and words. */
    @Volatile var answer: (Upload) -> Pair<Int, String> = { 200 to "uploaded" }

    val client = OkHttpClient.Builder().addInterceptor(Interceptor { chain ->
        val request = chain.request()
        val body = Buffer().also { request.body?.writeTo(it) }
        val upload = Upload(request.url.encodedPath, request.headers, body.size).also { uploads += it }
        val (code, words) = answer(upload)
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("test").body(words.toResponseBody("text/plain".toMediaType())).build()
    }).build()
}

/** A document provider that knows its files' names and sizes, as the system's pickers do: `content://test.files/<name>`. */
class TestFiles : android.content.ContentProvider() {
    override fun onCreate() = true
    private fun file(uri: android.net.Uri) = java.io.File(context!!.cacheDir, uri.lastPathSegment!!)
    override fun query(uri: android.net.Uri, projection: Array<String>?, selection: String?, args: Array<String>?, order: String?): android.database.Cursor =
        android.database.MatrixCursor(arrayOf(android.provider.OpenableColumns.DISPLAY_NAME, android.provider.OpenableColumns.SIZE)).apply {
            addRow(arrayOf<Any>(uri.lastPathSegment!!, file(uri).length()))
        }
    override fun getType(uri: android.net.Uri) = "video/mp4"
    override fun openFile(uri: android.net.Uri, mode: String) = android.os.ParcelFileDescriptor.open(file(uri), android.os.ParcelFileDescriptor.MODE_READ_ONLY)
    override fun insert(uri: android.net.Uri, values: android.content.ContentValues?) = null
    override fun delete(uri: android.net.Uri, selection: String?, args: Array<String>?) = 0
    override fun update(uri: android.net.Uri, values: android.content.ContentValues?, selection: String?, args: Array<String>?) = 0
}
