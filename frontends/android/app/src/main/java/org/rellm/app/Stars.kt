package org.rellm.app

import android.content.Context
import androidx.compose.runtime.mutableStateListOf
import org.json.JSONArray
import org.json.JSONObject
import org.rellm.core.feed.FeedPost
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind

/** A post starred on this device (kept as a small snapshot so the Starred panel can show it without loading anything). */
data class StarredPost(
    val key: String, val kind: SourceKind, val host: String, val sourceId: String,
    val author: String, val title: String?, val text: String, val permalink: String?, val savedAt: Long,
)

/** The posts starred on this device, newest first: what a reader with no account to star with has (an account's stars are its server's, `StarredModel`). */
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

    /**
     * Whether [saved] is this post: the same key, or -- for Mastodon, whose status ID means something only to the instance that served it --
     * the same address (the same status starred through another instance, e.g. an account's favourites, has another ID there).
     */
    private fun matches(saved: StarredPost, source: FeedSource, sourceId: String, permalink: String?): Boolean =
        saved.kind == source.kind && (saved.key == key(source, sourceId) || (source.kind == SourceKind.MASTODON && permalink != null && saved.permalink == permalink))

    private fun key(source: FeedSource, sourceId: String) = "${source.id}/$sourceId"

    fun isStarred(source: FeedSource, sourceId: String, permalink: String?): Boolean = items.any { matches(it, source, sourceId, permalink) }

    /** Stars or unstars a post here. [post]: what to remember of it, for when it can't be read. */
    fun set(starred: Boolean, source: FeedSource, sourceId: String, post: FeedPost?) {
        if (isStarred(source, sourceId, post?.permalink) == starred) return
        if (!starred) items.removeAll { matches(it, source, sourceId, post?.permalink) }
        else items.add(0, StarredPost(
            key(source, sourceId), source.kind, source.host, sourceId, post?.author?.name.orEmpty(), post?.title,
            post?.content.orEmpty().joinToString("\n") { it.plainText }.take(280), post?.permalink, System.currentTimeMillis(),
        ))
        save()
    }

    private fun save() {
        val array = JSONArray()
        for (s in items) array.put(JSONObject().put("key", s.key).put("kind", s.kind.name).put("host", s.host).put("sourceId", s.sourceId).put("author", s.author)
            .put("title", s.title ?: "").put("text", s.text).put("permalink", s.permalink ?: "").put("savedAt", s.savedAt))
        prefs.edit().putString("items", array.toString()).apply()
    }
}
