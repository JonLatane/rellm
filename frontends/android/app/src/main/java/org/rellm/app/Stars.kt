package org.rellm.app

import android.content.Context
import androidx.compose.runtime.mutableStateListOf
import org.json.JSONArray
import org.json.JSONObject
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.SourceKind

/** A post starred on this device (kept as a small snapshot so the Starred panel can show it without loading anything). */
data class StarredPost(
    val key: String, val kind: SourceKind, val host: String, val sourceId: String,
    val author: String, val title: String?, val text: String, val permalink: String?, val savedAt: Long,
)

/** Stars live on the device, as on the web: a list of posts the reader marked, newest first. */
class Stars(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("stars", Context.MODE_PRIVATE)
    val items = mutableStateListOf<StarredPost>().also { list ->
        runCatching {
            val array = JSONArray(prefs.getString("items", "[]"))
            for (i in 0 until array.length()) {
                val o = array.getJSONObject(i)
                list += StarredPost(
                    o.getString("key"), SourceKind.valueOf(o.getString("kind")), o.getString("host"), o.getString("sourceId"), o.optString("author"),
                    o.optString("title").ifEmpty { null }, o.optString("text"), o.optString("permalink").ifEmpty { null }, o.optLong("savedAt"),
                )
            }
        }
    }

    fun isStarred(post: FeedPost) = items.any { it.key == post.id }

    fun toggle(post: FeedPost) {
        val existing = items.indexOfFirst { it.key == post.id }
        if (existing >= 0) items.removeAt(existing)
        else items.add(0, StarredPost(post.id, post.source.kind, post.source.host, post.sourceId, post.author.name, post.title, post.content.joinToString("\n") { it.plainText }.take(280), post.permalink, System.currentTimeMillis()))
        save()
    }

    fun remove(key: String) { items.removeAll { it.key == key }; save() }

    private fun save() {
        val array = JSONArray()
        for (s in items) array.put(JSONObject().put("key", s.key).put("kind", s.kind.name).put("host", s.host).put("sourceId", s.sourceId).put("author", s.author)
            .put("title", s.title ?: "").put("text", s.text).put("permalink", s.permalink ?: "").put("savedAt", s.savedAt))
        prefs.edit().putString("items", array.toString()).apply()
    }
}
