package org.rellm.core.feed

import org.rellm.core.ServerEndpoint
import rellm.MediaOuterClass.Author
import rellm.MediaOuterClass.Media
import rellm.MediaOuterClass.MediaConversion
import rellm.MediaOuterClass.MediaMetadata
import rellm.MediaOuterClass.MediaReference
import rellm.MediaOuterClass.MediaSize
import rellm.VisibilityModeration.Visibility
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** The media editor's rules (the Elm `MediaViewerPanelTests`, iOS's `MediaEditTests`). */
class MediaEditTests {
    private val original = MediaConversion.MEDIA_CONVERSION_ORIGINAL
    private val small = MediaConversion.MEDIA_CONVERSION_SMALL

    private fun media(type: String, sizes: List<Pair<MediaConversion, Long>> = listOf(original to 100L), metadata: MediaMetadata.Builder.() -> Unit = {}): Media =
        Media.newBuilder().setId("m1").setVisibility(Visibility.SERVER_PUBLIC)
            .addAllSizes(sizes.map { (c, b) -> MediaSize.newBuilder().setConversion(c).setContentType(type).setSizeBytes(b).build() })
            .setMetadata(MediaMetadata.newBuilder().apply(metadata)).build()

    @Test fun musicalKeys() {
        for (key in listOf("C#m", "DbM", "Db", "F", "Am", "B♭-", "F♯m", "E♭\uFE0FM", "C＃", "D﹟m", "B", "Bb")) assertTrue(MediaDraft.isValidKey(key), key)
        for (key in listOf("", "H", "am", "db", "C##", "Cbb", "C♮", "A𝄪", "G𝄫m", "Dbb", "F♯♯", "Cmm", "C minor", " C", "C ", "Cx", "H#", "#C", "m", "C#M7")) assertFalse(MediaDraft.isValidKey(key), key)
    }

    @Test fun tempos() {
        assertEquals(127.5f, MediaDraft.parseBpm(" 127.5 "))
        assertEquals(127.5f, MediaDraft.parseBpm("127,5"))
        assertEquals(999f, MediaDraft.parseBpm("999"))
        for (bad in listOf("0", "-5", "1000", "fast", "", "0x10", "NaN", "1e2", "1.2.3")) assertNull(MediaDraft.parseBpm(bad), bad)
        assertEquals("120", MediaDraft.formatBpm(120f))
        assertEquals("127.5", MediaDraft.formatBpm(127.5f))
        assertEquals("93.333", MediaDraft.formatBpm(93.33333f))
    }

    @Test fun fieldErrorsAreForAudioOnly() {
        val bad = MediaDraft.of(media("audio/mpeg")).with(MediaCreditField.START_BPM, "fast").with(MediaCreditField.START_KEY, "H")
            .with(MediaCreditField.MIN_BPM, "130").with(MediaCreditField.MAX_BPM, "120")
        assertEquals(setOf(MediaCreditField.START_BPM, MediaCreditField.START_KEY, MediaCreditField.MIN_BPM), bad.fieldErrors.keys)
        assertTrue(bad.with(MediaCreditField.START_BPM, "").with(MediaCreditField.START_KEY, " F♯m ").with(MediaCreditField.MIN_BPM, "110").fieldErrors.isEmpty())
        assertTrue(MediaDraft.of(media("video/mp4")).fieldErrors.isEmpty())
    }

    @Test fun onlyOneBlankCreditIsShown() {
        val photo = MediaDraft.of(media("image/png") { artist = "Ada" })
        assertEquals(listOf(MediaCreditField.ARTIST), photo.shownFields)
        assertFalse(MediaCreditField.START_BPM in photo.addableFields)
        val album = photo.opening(MediaCreditField.COMPOSER).opening(MediaCreditField.ALBUM)
        assertEquals(listOf(MediaCreditField.ARTIST, MediaCreditField.ALBUM), album.shownFields)
        assertEquals(listOf(MediaCreditField.ARTIST, MediaCreditField.ALBUM), album.with(MediaCreditField.ALBUM, "Notes").with(MediaCreditField.ARTIST, "").shownFields)
        assertTrue(MediaCreditField.END_KEY in MediaDraft.of(media("audio/mpeg")).addableFields)
    }

    @Test fun aRequestKeepsWhatTheEditorDoesNotShow() {
        val photo = MediaDraft.of(media("image/png") { coverArtMediaId = "c1"; startBpm = 120f; unlicensedPreviewStartMs = 5; artist = "Ada" })
        assertFalse(photo.hasChanges)
        val edited = photo.copy(name = "  Sunset ").with(MediaCreditField.ARTIST, " ").with(MediaCreditField.DIRECTOR, " Grace ")
        assertTrue(edited.hasChanges)
        val request = edited.request
        assertEquals("m1", request.id)
        assertEquals("Sunset", request.name)
        assertFalse(request.hasDescription())
        assertEquals(Visibility.SERVER_PUBLIC, request.visibility)
        assertEquals("c1", request.metadata.coverArtMediaId)
        assertEquals(120f, request.metadata.startBpm)
        assertFalse(request.metadata.hasUnlicensedPreviewStartMs())
        assertFalse(request.metadata.hasArtist())
        assertEquals("Grace", request.metadata.director)
        assertEquals(0, request.sizesCount)
    }

    @Test fun everyCreditIsReadAndWritten() {
        var track = MediaDraft.of(media("audio/mpeg"))
        for (field in MediaCreditField.entries) track = track.with(field, when (field.style) { MediaCreditField.Style.TEXT -> field.label; MediaCreditField.Style.BPM -> "121.5"; MediaCreditField.Style.KEY -> "Bb" })
        val saved = MediaDraft.of(media("audio/mpeg").toBuilder().setMetadata(track.request.metadata).build())
        for (field in MediaCreditField.entries) assertEquals(track.text(field), saved.text(field), field.label)
        for (field in MediaCreditField.entries) track = track.with(field, "")
        assertEquals(MediaMetadata.getDefaultInstance(), track.request.metadata)
    }

    @Test fun aVisibilityTheEditorDoesNotKnowIsLeftAlone() {
        val odd = MediaDraft.of(media("image/png").toBuilder().setVisibility(Visibility.DIRECT).build())
        assertNull(odd.visibility)
        assertEquals(Visibility.VISIBILITY_UNKNOWN, odd.request.visibility)
        assertEquals(Visibility.LICENSED, odd.copy(visibility = MediaVisibility.LICENSED).request.visibility)
    }

    @Test fun previewTimes() {
        val clip = MediaDraft.of(media("video/mp4"))
        assertEquals(600, clip.shownVideoPreviewTime(1200))
        assertEquals(1000, clip.shownVideoPreviewTime(60_000))
        assertEquals(20_000, clip.shownPreviewEnd(20_000))
        assertEquals(30_000, clip.shownPreviewEnd(90_000))
        assertFalse(clip.request.metadata.hasUnlicensedPreviewEndMs())
        val pushed = clip.withPreviewEnd(10_000, 60_000).withPreviewStart(12_000, 60_000)
        assertEquals(13_000, pushed.previewEnd)
        val pulled = pushed.withPreviewEnd(500, 60_000)
        assertEquals(0, pulled.previewStart)
        val late = pulled.withPreviewStart(60_000, 60_000)
        assertEquals(59_900, late.previewStart)
        assertEquals(60_000, late.previewEnd)
        assertEquals(2500, late.copy(videoPreviewTime = 2500).request.metadata.videoPreviewTimeMs)
        assertEquals("0:01.5", MediaDraft.formatTime(1500))
        assertEquals("12:34.3", MediaDraft.formatTime(754_321))
    }

    @Test fun coverArt() {
        val track = MediaDraft.of(media("audio/mpeg") { coverArtMediaId = "c1" })
        assertFalse(track.copy(coverArtMediaId = null).request.metadata.hasCoverArtMediaId())
        assertEquals("c2", track.copy(coverArtMediaId = "c2").request.metadata.coverArtMediaId)
    }

    @Test fun storedVersionsAreLargestFirstWithTheirShares() {
        val versions = StoredVersion.all(media("audio/mpeg", listOf(small to 100L, original to 700L, MediaConversion.UNLICENSED_PREVIEW_MEDIUM to 200L)))
        assertEquals(listOf("Original", "Unlicensed Preview (Medium)", "Small"), versions.map { it.label })
        assertEquals(1000, StoredVersion.totalBytes(versions))
        assertEquals(listOf(0.7, 0.2, 0.1), StoredVersion.shares(versions))
        assertEquals(listOf(1.0), StoredVersion.shares(listOf(StoredVersion(small, 0))))
    }

    @Test fun deletingACopyKeepsWhatWasTyped() {
        val track = MediaDraft.of(media("audio/mpeg", listOf(original to 700L, small to 100L))).copy(name = "Typed").rebase(media("audio/mpeg", listOf(small to 100L)))
        assertEquals(1, track.versions.size)
        assertEquals("Typed", track.request.name)
    }

    @Test fun aPostsAttachmentKnowsWhoOwnsIt() {
        val reference = MediaReference.newBuilder().setId("m1").addAllSizes(media("image/png").sizesList).setAuthor(Author.newBuilder().setUserId("u9")).build()
        val attachment = RellmAdapter(ServerEndpoint("rellm.example")!!).feedMedia(reference)!!
        assertEquals("u9", MediaItem.ofAttachment(attachment, FeedSource(SourceKind.RELLM, "rellm.example")).authorId)
    }
}
