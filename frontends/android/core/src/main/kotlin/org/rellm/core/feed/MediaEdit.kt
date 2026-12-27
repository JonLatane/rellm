package org.rellm.core.feed

import rellm.MediaOuterClass.Media
import rellm.MediaOuterClass.MediaConversion
import rellm.MediaOuterClass.MediaMetadata
import rellm.MediaOuterClass.MediaMetadataOrBuilder
import rellm.VisibilityModeration.Visibility

// What the media editor edits, and how it is saved: the Elm app's `Shared.MediaViewerPanel` editor (`EditState`, `metadataWithEdits`, `fieldErrors`)
// and iOS's `MediaEdit.swift`. Keep the three in step: same fields, same order, same rules.

/** One credit or tag of a media item that can be typed in the editor, in the order the editor lists them. */
enum class MediaCreditField(
    val label: String, val style: Style,
    private val read: (MediaMetadataOrBuilder) -> String,
    private val write: (MediaMetadata.Builder, String?) -> Unit,
) {
    ARTIST("Artist", Style.TEXT, { it.artist }, { m, v -> if (v == null) m.clearArtist() else m.setArtist(v) }),
    ALBUM("Album", Style.TEXT, { it.album }, { m, v -> if (v == null) m.clearAlbum() else m.setAlbum(v) }),
    COMPOSER("Composer", Style.TEXT, { it.composer }, { m, v -> if (v == null) m.clearComposer() else m.setComposer(v) }),
    DIRECTOR("Director", Style.TEXT, { it.director }, { m, v -> if (v == null) m.clearDirector() else m.setDirector(v) }),
    PRODUCER("Producer", Style.TEXT, { it.producer }, { m, v -> if (v == null) m.clearProducer() else m.setProducer(v) }),
    STARRING("Starring", Style.TEXT, { it.starring }, { m, v -> if (v == null) m.clearStarring() else m.setStarring(v) }),
    CAST("Cast", Style.TEXT, { it.cast }, { m, v -> if (v == null) m.clearCast() else m.setCast(v) }),
    CREW("Crew", Style.TEXT, { it.crew }, { m, v -> if (v == null) m.clearCrew() else m.setCrew(v) }),
    NARRATOR("Narrator", Style.TEXT, { it.narrator }, { m, v -> if (v == null) m.clearNarrator() else m.setNarrator(v) }),
    PUBLISHER("Publisher", Style.TEXT, { it.publisher }, { m, v -> if (v == null) m.clearPublisher() else m.setPublisher(v) }),
    START_BPM("Start BPM", Style.BPM, { bpm(it.hasStartBpm(), it.startBpm) }, { m, v -> parsed(v)?.let { m.setStartBpm(it) } ?: m.clearStartBpm() }),
    END_BPM("End BPM", Style.BPM, { bpm(it.hasEndBpm(), it.endBpm) }, { m, v -> parsed(v)?.let { m.setEndBpm(it) } ?: m.clearEndBpm() }),
    MIN_BPM("Min BPM", Style.BPM, { bpm(it.hasMinBpm(), it.minBpm) }, { m, v -> parsed(v)?.let { m.setMinBpm(it) } ?: m.clearMinBpm() }),
    MAX_BPM("Max BPM", Style.BPM, { bpm(it.hasMaxBpm(), it.maxBpm) }, { m, v -> parsed(v)?.let { m.setMaxBpm(it) } ?: m.clearMaxBpm() }),
    START_KEY("Start Key", Style.KEY, { it.startKey }, { m, v -> if (v == null) m.clearStartKey() else m.setStartKey(v) }),
    END_KEY("End Key", Style.KEY, { it.endKey }, { m, v -> if (v == null) m.clearEndKey() else m.setEndKey(v) });

    enum class Style { TEXT, BPM, KEY }

    /** Tempo and key are only offered for audio. */
    val audioOnly: Boolean get() = style != Style.TEXT

    val placeholder: String get() = when (style) { Style.TEXT -> label; Style.BPM -> "BPM"; Style.KEY -> "e.g. F♯m" }

    /** The field's text in [metadata] ("" when it isn't set). */
    fun text(metadata: MediaMetadataOrBuilder): String = read(metadata)

    /** Writes the field's text into [metadata]; blank clears it. */
    fun write(text: String, metadata: MediaMetadata.Builder) = write(metadata, text.trim().ifEmpty { null })

    companion object {
        fun offered(kind: MediaKind): List<MediaCreditField> = entries.filter { kind == MediaKind.AUDIO || !it.audioOnly }
    }
}

private fun bpm(has: Boolean, value: Float) = if (has) MediaDraft.formatBpm(value) else ""
private fun parsed(text: String?) = text?.let(MediaDraft::parseBpm)

/** Who a media item can be shown to. (Media can't be `DIRECT`, and only media can be `LICENSED`, so this isn't [VisibilityChoice].) */
enum class MediaVisibility(val label: String, val summary: String, val proto: Visibility) {
    PRIVATE("Private", "Only you.", Visibility.PRIVATE),
    LIMITED("Limited (followers)", "You and your followers.", Visibility.LIMITED),
    SERVER_PUBLIC("Server Public", "Anyone signed in to this server.", Visibility.SERVER_PUBLIC),
    GLOBAL_PUBLIC("Global Public", "Anyone, including people who aren't signed in.", Visibility.GLOBAL_PUBLIC),
    LICENSED("Licensed", "Full quality only for people with a license; everyone else gets the preview.", Visibility.LICENSED);

    companion object {
        fun of(proto: Visibility): MediaVisibility? = entries.firstOrNull { it.proto == proto }
    }
}

/** One copy of a file the server keeps (the original, or one the conversion job made). */
data class StoredVersion(val conversion: MediaConversion, val bytes: Long) {
    val label: String
        get() = when (conversion) {
            MediaConversion.MEDIA_CONVERSION_ORIGINAL -> "Original"
            MediaConversion.MEDIA_CONVERSION_SMALL -> "Small"
            MediaConversion.MEDIA_CONVERSION_MEDIUM -> "Medium"
            MediaConversion.MEDIA_CONVERSION_LARGE -> "Large"
            MediaConversion.VIDEO_PREVIEW_THUMBNAIL_SMALL -> "Video Preview (Small)"
            MediaConversion.VIDEO_PREVIEW_THUMBNAIL_MEDIUM -> "Video Preview (Medium)"
            MediaConversion.VIDEO_PREVIEW_THUMBNAIL_LARGE -> "Video Preview (Large)"
            MediaConversion.AUDIO_PREVIEW_THUMBNAIL_SMALL -> "Audio Waveform (Small)"
            MediaConversion.AUDIO_PREVIEW_THUMBNAIL_MEDIUM -> "Audio Waveform (Medium)"
            MediaConversion.AUDIO_PREVIEW_THUMBNAIL_LARGE -> "Audio Waveform (Large)"
            MediaConversion.AUDIO_COVER_ART_SMALL -> "Cover Art (Small)"
            MediaConversion.AUDIO_COVER_ART_MEDIUM -> "Cover Art (Medium)"
            MediaConversion.AUDIO_COVER_ART_LARGE -> "Cover Art (Large)"
            MediaConversion.UNLICENSED_PREVIEW_MEDIUM -> "Unlicensed Preview (Medium)"
            else -> "Unknown"
        }

    companion object {
        /** [media]'s stored copies, largest first. */
        fun all(media: Media): List<StoredVersion> = media.sizesList.map { StoredVersion(it.conversion, it.sizeBytes.coerceAtLeast(0)) }.sortedByDescending { it.bytes }

        fun totalBytes(versions: List<StoredVersion>): Long = versions.sumOf { it.bytes }

        /** Each version's share of the size bar (they add up to 1; an empty copy still counts one byte, so it isn't nothing). */
        fun shares(versions: List<StoredVersion>): List<Double> {
            val weights = versions.map { it.bytes.coerceAtLeast(1).toDouble() }
            val total = weights.sum()
            return weights.map { it / total }
        }
    }
}

/** A media item being edited. */
data class MediaDraft(
    /** The item as the server last described it. `UpdateMedia` replaces *all* of the metadata, so what the editor doesn't show is sent back from here. */
    val base: Media,
    val kind: MediaKind,
    val name: String,
    val description: String,
    /** Null when the server says something the editor doesn't offer: it is left as it is. */
    val visibility: MediaVisibility?,
    private val credits: Map<MediaCreditField, String>,
    /** The one credit shown although it has no text: just added, or just emptied. */
    val openBlank: MediaCreditField? = null,
    /** Milliseconds into the file; null is "the server decides" (the `shown...` functions say what that comes to). */
    val videoPreviewTime: Long?,
    val previewStart: Long?,
    val previewEnd: Long?,
    val coverArtMediaId: String?,
) {
    val isVideo: Boolean get() = kind == MediaKind.VIDEO
    val isAudio: Boolean get() = kind == MediaKind.AUDIO
    val isAudioOrVideo: Boolean get() = isAudio || isVideo

    val versions: List<StoredVersion> get() = StoredVersion.all(base)

    /** Takes in what the server says after a stored copy was deleted, keeping what has been typed. */
    fun rebase(media: Media): MediaDraft = copy(base = media)

    // Credits

    fun text(field: MediaCreditField): String = credits[field].orEmpty()

    /** Emptying a field keeps it on screen (as the open blank one); there is only ever one of those. */
    fun with(field: MediaCreditField, text: String): MediaDraft = copy(credits = credits + (field to text), openBlank = if (text.isBlank()) field else openBlank)

    /** Shows a blank field to type into, in place of one that was opened and left blank. */
    fun opening(field: MediaCreditField): MediaDraft = copy(openBlank = field)

    val shownFields: List<MediaCreditField> get() = MediaCreditField.offered(kind).filter { text(it).isNotBlank() || it == openBlank }
    val addableFields: List<MediaCreditField> get() = MediaCreditField.offered(kind).filter { text(it).isBlank() && it != openBlank }

    // Preview times

    fun shownVideoPreviewTime(duration: Long): Long = (videoPreviewTime ?: minOf(1000, duration / 2)).coerceIn(0, duration)
    fun shownPreviewStart(duration: Long): Long = (previewStart ?: 0).coerceIn(0, duration)
    fun shownPreviewEnd(duration: Long): Long = (previewEnd ?: (shownPreviewStart(duration) + 30_000)).coerceIn(0, duration)

    /** Moving the start up to (or past) a chosen end pushes the end a second on. */
    fun withPreviewStart(value: Long, duration: Long): MediaDraft {
        val start = value.coerceIn(0, (duration - STEP).coerceAtLeast(0))
        return copy(previewStart = start, previewEnd = previewEnd?.let { if (start >= it) minOf(duration, start + 1000) else it })
    }

    /** Moving the end down to (or past) a chosen start pulls the start a second back. */
    fun withPreviewEnd(value: Long, duration: Long): MediaDraft {
        val end = value.coerceAtLeast(STEP).coerceAtMost(duration)
        return copy(previewEnd = end, previewStart = previewStart?.let { if (end <= it) (end - 1000).coerceAtLeast(0) else it })
    }

    // Validation (the server refuses the same things)

    val fieldErrors: Map<MediaCreditField, String>
        get() {
            if (!isAudio) return emptyMap()
            val errors = LinkedHashMap<MediaCreditField, String>()
            for (field in MediaCreditField.entries) {
                val value = text(field).trim()
                if (value.isEmpty()) continue
                when (field.style) {
                    MediaCreditField.Style.TEXT -> Unit
                    MediaCreditField.Style.BPM -> if (parseBpm(value) == null) errors[field] = "Enter a number above 0, up to 999"
                    MediaCreditField.Style.KEY -> if (!isValidKey(value)) errors[field] = "A letter A–G, then ♯ or ♭ (or # or b) if needed, then m for minor or M for major (or nothing): F♯m, Bb, C"
                }
            }
            val low = parseBpm(text(MediaCreditField.MIN_BPM))
            val high = parseBpm(text(MediaCreditField.MAX_BPM))
            if (low != null && high != null && low > high) errors[MediaCreditField.MIN_BPM] = "Min BPM can't be above Max BPM"
            return errors
        }

    // Saving

    /** The `UpdateMedia` request: everything the editor changed over what it doesn't show. */
    val request: Media
        get() {
            val request = Media.newBuilder().setId(base.id)
            name.trim().takeIf { it.isNotEmpty() }?.let { request.name = it }
            if (description.isNotBlank()) request.description = description
            // (Unset is "leave it".)
            visibility?.let { request.visibility = it.proto }
            val metadata = base.metadata.toBuilder()
            for (field in MediaCreditField.offered(kind)) field.write(text(field), metadata)
            if (isVideo) { if (videoPreviewTime != null) metadata.videoPreviewTimeMs = videoPreviewTime else metadata.clearVideoPreviewTimeMs() }
            // (The server refuses preview bounds on anything that isn't audio or video.)
            if (isAudioOrVideo && previewStart != null) metadata.unlicensedPreviewStartMs = previewStart else metadata.clearUnlicensedPreviewStartMs()
            if (isAudioOrVideo && previewEnd != null) metadata.unlicensedPreviewEndMs = previewEnd else metadata.clearUnlicensedPreviewEndMs()
            if (isAudioOrVideo) { if (coverArtMediaId != null) metadata.coverArtMediaId = coverArtMediaId else metadata.clearCoverArtMediaId() }
            return request.setMetadata(metadata).build()
        }

    /** Whether saving would change anything (leaving the editor then asks first). */
    val hasChanges: Boolean get() = request != of(base).request

    companion object {
        /** What a slider moves by, in milliseconds. */
        const val STEP = 100L

        fun of(media: Media): MediaDraft {
            val original = media.sizesList.firstOrNull { it.conversion == MediaConversion.MEDIA_CONVERSION_ORIGINAL } ?: media.sizesList.firstOrNull()
            val m = media.metadata
            return MediaDraft(
                base = media, kind = MediaKind.of(original?.contentType.orEmpty()), name = media.name, description = media.description,
                visibility = MediaVisibility.of(media.visibility),
                credits = MediaCreditField.entries.associateWith { it.text(m) }.filterValues { it.isNotBlank() },
                videoPreviewTime = if (m.hasVideoPreviewTimeMs()) m.videoPreviewTimeMs else null,
                previewStart = if (m.hasUnlicensedPreviewStartMs()) m.unlicensedPreviewStartMs else null,
                previewEnd = if (m.hasUnlicensedPreviewEndMs()) m.unlicensedPreviewEndMs else null,
                coverArtMediaId = m.coverArtMediaId.ifEmpty { null },
            )
        }

        /** "0:01.5" */
        fun formatTime(milliseconds: Long): String {
            val tenths = milliseconds.coerceAtLeast(0) / 100
            return "${tenths / 600}:${(tenths / 10 % 60).toString().padStart(2, '0')}.${tenths % 10}"
        }

        /** A tempo: above 0, up to 999. (A decimal comma, which is what some keyboards have, reads as a point.) */
        fun parseBpm(text: String): Float? {
            val value = text.trim().replace(',', '.')
            if (value.isEmpty() || !value.all { it in '0'..'9' || it == '.' }) return null
            return value.toDoubleOrNull()?.takeIf { it > 0 && it <= 999 }?.toFloat()
        }

        /** "127.5", "120": at most three places, no trailing zeros. */
        fun formatBpm(value: Float): String {
            val rounded = Math.round(value.toDouble() * 1000) / 1000.0
            return if (rounded % 1 == 0.0) rounded.toLong().toString() else rounded.toString()
        }

        private val KEY = Regex("[A-G](?:[#b♯♭＃﹟]\uFE0F?)?[mM-]?")

        fun isValidKey(text: String): Boolean = KEY.matches(text)

        /** What the server's refusals mean, in words. */
        fun message(code: String?): String? = when (code) {
            "invalid_start_bpm", "invalid_end_bpm", "invalid_min_bpm", "invalid_max_bpm" -> "A BPM must be a number above 0, up to 999."
            "min_bpm_exceeds_max_bpm" -> "Min BPM can't be above Max BPM."
            "invalid_start_key", "invalid_end_key" -> "That isn't a musical key the server knows. Try F♯m, Bb or C."
            "cover_art_not_found" -> "That cover art isn't on the server any more. Choose another image."
            "cover_art_must_be_image" -> "Cover art must be an image."
            "unlicensed_preview_requires_audio_or_video" -> "Only audio and video can have an unlicensed preview."
            "unlicensed_preview_end_must_be_after_start" -> "The unlicensed preview must end after it starts."
            "invalid_visibility" -> "Media can't have that visibility."
            "would_leave_media_with_no_sizes" -> "This is the only copy left. Delete the whole item instead."
            "media_not_found" -> "This item isn't on the server any more."
            else -> null
        }
    }
}
