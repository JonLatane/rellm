package org.rellm.core.federation

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import java.time.Instant
import java.time.OffsetDateTime

/** A thin reading layer over `kotlinx.serialization`'s tree: `json["a"]?.get("b")?.text`. Missing or null reads as null. */
typealias JSON = JsonElement

private val lenient = Json { ignoreUnknownKeys = true; isLenient = true }

/** Every answer read here is an object or a list: anything else (a captive portal's HTML page, which the lenient reader takes for a bare word) is refused. */
fun parseJson(bytes: ByteArray): JSON = lenient.parseToJsonElement(bytes.toString(Charsets.UTF_8))
    .also { require(it is JsonObject || it is JsonArray) { "not a JSON object or list" } }

operator fun JSON?.get(key: String): JSON? = (this as? JsonObject)?.get(key)?.takeIf { it !is JsonNull }

operator fun JSON?.get(index: Int): JSON? = (this as? JsonArray)?.getOrNull(index)?.takeIf { it !is JsonNull }

/** The string, even if empty. */
val JSON?.string: String? get() = (this as? JsonPrimitive)?.takeIf { it.isString }?.content

/** The string, null if empty. */
val JSON?.text: String? get() = string?.takeIf { it.isNotEmpty() }

/** Mastodon IDs and counts are sometimes strings. */
val JSON?.double: Double? get() = (this as? JsonPrimitive)?.let { it.doubleOrNull ?: it.content.toDoubleOrNull() }

val JSON?.int: Int? get() = double?.takeIf { it.isFinite() && kotlin.math.abs(it) < 1e15 }?.toInt()

val JSON?.bool: Boolean? get() = (this as? JsonPrimitive)?.booleanOrNull

val JSON?.array: List<JSON> get() = (this as? JsonArray) ?: emptyList()

val JSON?.date: Instant? get() = string?.let(::parseDate)

fun parseDate(text: String): Instant? = runCatching { OffsetDateTime.parse(text).toInstant() }.getOrNull()
    ?: runCatching { Instant.parse(text) }.getOrNull()

fun jsonObject(vararg fields: Pair<String, JSON>) = JsonObject(mapOf(*fields))
fun jsonString(value: String): JSON = JsonPrimitive(value)
