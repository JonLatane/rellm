package org.rellm.app.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.rellm.core.RpcException
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.RellmAccount
import org.rellm.core.feed.ByteFormat
import org.rellm.core.feed.MediaAdapter
import org.rellm.core.feed.MediaAuthorizer
import org.rellm.core.feed.MediaChoice
import org.rellm.core.feed.MediaCreditField
import org.rellm.core.feed.MediaDraft
import org.rellm.core.feed.MediaKind
import org.rellm.core.feed.MediaVisibility
import org.rellm.core.feed.SourceKind
import org.rellm.core.feed.StoredVersion
import org.rellm.core.feed.MediaItem as RellmMedia

/** A media item to edit, and the account to edit it as. */
data class MediaEditTarget(val item: RellmMedia, val account: RellmAccount)

/** Who can edit [item]: its owner's account, or an admin of its server. Null: nobody signed in here can. */
fun mediaEditTarget(book: AccountBook, adminAccountIds: Set<String>, item: RellmMedia): MediaEditTarget? {
    // (A file known only by its address -- another network's, a federated one -- isn't in any library of ours.)
    if (item.source.kind != SourceKind.RELLM || item.id.startsWith("attachment/")) return null
    val usable = book.rellm.filter { it.enabled && !it.needsPassword && it.host.equals(item.source.host, ignoreCase = true) }
    return (usable.firstOrNull { it.userId == item.authorId } ?: usable.firstOrNull { it.id in adminAccountIds })?.let { MediaEditTarget(item, it) }
}

@Composable
fun mediaEditTarget(item: RellmMedia): MediaEditTarget? {
    val model = LocalModel.current
    val book by model.accounts.bookFlow.collectAsState()
    val admins by model.adminAccountIds.collectAsState()
    return remember(book, admins, item) { mediaEditTarget(book, admins, item) }
}

private fun editFailure(e: Throwable): String = (e as? RpcException)?.let { MediaDraft.message(it.serverMessage) } ?: writeFailure(e)

/** Plays bits of the file being edited: how long it is, the frame at a time, and what a preview range sounds like. */
private class ClipPlayer(context: android.content.Context) {
    var durationMs by mutableLongStateOf(0L)
        private set
    /** The range that is playing (null: none). */
    var range by mutableStateOf<LongRange?>(null)
        private set
    val player: ExoPlayer = ExoPlayer.Builder(context)
        .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(context, OkHttpDataSource.Factory(org.rellm.core.OkHttpTransport.defaultClient))))
        .setAudioAttributes(AudioAttributes.Builder().setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).setUsage(C.USAGE_MEDIA).build(), true)
        .setHandleAudioBecomingNoisy(true)
        .build()

    init {
        player.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_READY) player.duration.takeIf { it > 0 }?.let { durationMs = it }
                if (state == Player.STATE_ENDED) stop()
            }
            override fun onPlayerError(error: androidx.media3.common.PlaybackException) { stop() }
        })
    }

    /** Opens the file, once. */
    fun load(url: String) {
        if (player.mediaItemCount > 0) return
        player.setMediaItem(androidx.media3.common.MediaItem.fromUri(url))
        player.prepare()
    }

    fun show(ms: Long) { stop(); player.seekTo(ms) }
    fun play(from: Long, to: Long) { if (to > from) { player.seekTo(from); player.play(); range = from..to } }
    fun stop() { player.pause(); range = null }
}

/** Adds [account]'s own token to its server's media addresses, so its private files open whichever account the app shows media as. Null until
 * the token is here; asked for again (it lasts 15 minutes) when [key] changes. Without one, public files still open. */
@Composable
private fun accountAuthorizer(account: RellmAccount, key: Any? = null): MediaAuthorizer? {
    val model = LocalModel.current
    return produceState<MediaAuthorizer?>(null, account.id, key) {
        value = try {
            MediaAuthorizer(mapOf(account.host to model.accounts.accessToken(account.id)))
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            MediaAuthorizer()
        }
    }.value
}

/**
 * Everything the owner (or an admin) can change about a media item: its name and description, credits and tags, who can see it, its preview times and
 * cover art, and the copies the server stores of it -- the web app's media editor as a full-screen dialog. [onChanged] gets the item as it is now,
 * after a save or a stored copy's deletion.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MediaEditorDialog(target: MediaEditTarget, onChanged: (RellmMedia) -> Unit = {}, onClose: () -> Unit) {
    val model = LocalModel.current
    val theme = LocalAppTheme.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val data = remember(target) { model.dataSource(target.account.host, target.account.id) }
    var draft by remember { mutableStateOf<MediaDraft?>(null) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var attempt by remember { mutableStateOf(0) }
    var saveError by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    // One write at a time: the server reads an item's stored versions and writes the list back for a save and for a version's deletion alike, so
    // the two at once could bring a deleted file's entry back.
    var deleting by remember { mutableStateOf<StoredVersion?>(null) }
    var discarding by remember { mutableStateOf(false) }
    val clipUrl = target.item.fileUrl?.takeIf { target.item.kind == MediaKind.AUDIO || target.item.kind == MediaKind.VIDEO }
    val clip = remember { clipUrl?.let { ClipPlayer(context) } }
    val authorizer = accountAuthorizer(target.account)
    LaunchedEffect(authorizer) { if (authorizer != null && clipUrl != null) clip?.load(authorizer.authorize(clipUrl)) }
    DisposableEffect(Unit) { onDispose { clip?.player?.release() } }
    LaunchedEffect(clip?.range) {
        val range = clip?.range ?: return@LaunchedEffect
        while (clip.player.currentPosition < range.last) delay(100)
        clip.stop()
    }
    LaunchedEffect(attempt) {
        loadError = null
        try {
            val media = data.mediaToEdit(target.item.mediaId)
            if (media == null) loadError = "This item isn't on the server any more." else draft = MediaDraft.of(media)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            loadError = editFailure(e)
        }
    }

    fun changed(media: rellm.MediaOuterClass.Media) {
        val item = MediaAdapter(data.endpoint).item(media)
        model.playback.itemUpdated(item)
        onChanged(item)
    }
    fun leave() { if (saving || deleting != null) return; if (draft?.hasChanges == true) discarding = true else onClose() }
    fun save() {
        val request = draft?.request ?: return
        if (saving || deleting != null) return
        clip?.stop()
        saving = true; saveError = null
        scope.launch {
            try {
                changed(data.updateMedia(request))
                saving = false
                onClose()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                saveError = editFailure(e)
                saving = false
            }
        }
    }

    Dialog(onDismissRequest = ::leave, properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false, decorFitsSystemWindows = false)) {
        Scaffold(
            containerColor = theme.background, contentColor = theme.text,
            topBar = {
                TopAppBar(
                    title = { Text("Edit Details") },
                    navigationIcon = { IconButton(::leave, enabled = !saving && deleting == null) { Icon(Icons.Filled.Close, "Close") } },
                    actions = {
                        if (saving) CircularProgressIndicator(Modifier.padding(end = 16.dp).size(24.dp), strokeWidth = 2.dp)
                        else TextButton(::save, enabled = deleting == null && draft?.fieldErrors?.isEmpty() == true) { Text("Save") }
                    },
                    colors = TopAppBarDefaults.topAppBarColors(containerColor = theme.background, titleContentColor = theme.text, navigationIconContentColor = theme.text),
                )
            },
        ) { padding ->
            val shown = draft
            Box(Modifier.padding(padding).imePadding().fillMaxSize()) {
                when {
                    shown != null -> Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                        saveError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                        EditorFields(shown, target, clip, enabled = !saving, update = { change -> draft = draft?.let(change) })
                        StoredVersions(shown.versions, deleting, { deleting = it }, enabled = !saving) { version ->
                            val media = data.deleteMediaVersion(target.item.mediaId, version.conversion)
                            draft = draft?.rebase(media)
                            changed(media)
                        }
                    }
                    loadError != null -> ErrorLine(loadError!!, onRetry = { attempt++ })
                    else -> Loading(Modifier.fillMaxSize())
                }
            }
        }
        if (discarding) AlertDialog(
            onDismissRequest = { discarding = false }, title = { Text("Discard your changes?") },
            confirmButton = { TextButton({ discarding = false; onClose() }) { Text("Discard") } },
            dismissButton = { TextButton({ discarding = false }) { Text("Keep Editing") } },
        )
    }
}

@Composable
private fun SectionTitle(text: String) = Text(text, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.semantics { heading() })

@Composable
private fun Note(text: String) = Text(text, style = MaterialTheme.typography.bodySmall, color = LocalAppTheme.current.muted)

@Composable
private fun EditorFields(draft: MediaDraft, target: MediaEditTarget, clip: ClipPlayer?, enabled: Boolean, update: ((MediaDraft) -> MediaDraft) -> Unit) {
    val model = LocalModel.current
    OutlinedTextField(draft.name, { text -> update { it.copy(name = text) } }, Modifier.fillMaxWidth(), label = { Text("Name") }, singleLine = true, enabled = enabled)
    Credits(draft, enabled, update)
    OutlinedTextField(draft.description, { text -> update { it.copy(description = text) } }, Modifier.fillMaxWidth(), label = { Text("Description") }, minLines = 3, maxLines = 10, enabled = enabled)
    VisibilityField(draft, enabled, update)
    if (draft.isAudio) CoverArt(draft, target, enabled, update)
    val duration = clip?.durationMs ?: 0
    if (clip == null || duration <= MediaDraft.STEP) return
    if (draft.isVideo) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle("Video Preview")
        val time = draft.shownVideoPreviewTime(duration)
        LaunchedEffect(clip) { clip.show(time) }
        VideoSurface(clip.player, Modifier.fillMaxWidth().aspectRatio(16f / 9f).clip(RoundedCornerShape(10.dp)).background(Color.Black))
        TimeSlider("Preview Frame", time, duration, enabled) { value -> update { it.copy(videoPreviewTime = value) }; clip.show(value) }
        Note("The still shown before the video plays.")
    }
    if (draft.isAudioOrVideo) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle("Unlicensed Preview")
        val start = draft.shownPreviewStart(duration)
        val end = draft.shownPreviewEnd(duration)
        TimeSlider("Start", start, duration, enabled) { value -> update { it.withPreviewStart(value, duration) }; clip.show(value) }
        TimeSlider("End", end, duration, enabled) { value -> update { it.withPreviewEnd(value, duration) }; clip.show(value) }
        val playing = clip.range != null
        OutlinedButton({ if (playing) clip.stop() else { model.playback.pause(); clip.play(start, end) } }) {
            Icon(if (playing) Icons.Filled.Stop else Icons.Filled.PlayArrow, null, Modifier.size(18.dp)); Text(if (playing) "  Stop" else "  Play This Part")
        }
        Note("What people without a license hear or see when the visibility is Licensed.")
    }
}

@Composable
private fun Credits(draft: MediaDraft, enabled: Boolean, update: ((MediaDraft) -> MediaDraft) -> Unit) {
    val errors = draft.fieldErrors
    /** The field just added, which takes the keyboard. */
    var added by remember { mutableStateOf<MediaCreditField?>(null) }
    var menu by remember { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle("Credits")
        for (field in draft.shownFields) androidx.compose.runtime.key(field) {
            val focus = remember { FocusRequester() }
            LaunchedEffect(added) { if (added == field) { focus.requestFocus(); added = null } }
            OutlinedTextField(
                draft.text(field), { text -> update { it.with(field, text) } }, Modifier.fillMaxWidth().focusRequester(focus), label = { Text(field.label) }, singleLine = true, enabled = enabled,
                placeholder = if (field.style == MediaCreditField.Style.TEXT) null else ({ Text(field.placeholder) }),
                isError = field in errors, supportingText = errors[field]?.let { { Text(it) } },
                keyboardOptions = when (field.style) {
                    MediaCreditField.Style.BPM -> KeyboardOptions(keyboardType = KeyboardType.Decimal)
                    MediaCreditField.Style.KEY -> KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, autoCorrectEnabled = false)
                    MediaCreditField.Style.TEXT -> KeyboardOptions(capitalization = KeyboardCapitalization.Words, autoCorrectEnabled = false)
                },
            )
        }
        if (draft.addableFields.isNotEmpty()) Box {
            OutlinedButton({ menu = true }, enabled = enabled) { Icon(Icons.Filled.Add, null, Modifier.size(18.dp)); Text("  Add Credit") }
            DropdownMenu(menu, { menu = false }) {
                for (field in draft.addableFields) DropdownMenuItem({ Text(field.label) }, { menu = false; update { it.opening(field) }; added = field })
            }
        }
    }
}

@Composable
private fun VisibilityField(draft: MediaDraft, enabled: Boolean, update: ((MediaDraft) -> MediaDraft) -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        SectionTitle("Visibility")
        Box {
            OutlinedButton({ menu = true }, enabled = enabled) { Text(draft.visibility?.label ?: "Unchanged"); Icon(Icons.Filled.ExpandMore, null, Modifier.size(18.dp)) }
            DropdownMenu(menu, { menu = false }) {
                for (choice in MediaVisibility.entries) DropdownMenuItem({ Column { Text(choice.label); Note(choice.summary) } }, { menu = false; update { it.copy(visibility = choice) } })
            }
        }
        draft.visibility?.let { Note(it.summary) }
    }
}

@Composable
private fun CoverArt(draft: MediaDraft, target: MediaEditTarget, enabled: Boolean, update: ((MediaDraft) -> MediaDraft) -> Unit) {
    var choosing by remember { mutableStateOf(false) }
    val id = draft.coverArtMediaId
    // (A cover may be a private image of the owner's.)
    val authorizer = accountAuthorizer(target.account, id)
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle("Cover Art")
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            if (id != null) MediaIdImage(target.account.host, id, Modifier.size(96.dp).clip(RoundedCornerShape(12.dp)), size = "medium", description = "Cover art", authorizer = authorizer)
            Column {
                OutlinedButton({ choosing = true }, enabled = enabled) { Text(if (id == null) "Choose Image…" else "Choose Another Image…") }
                if (id != null) TextButton({ update { it.copy(coverArtMediaId = null) } }, enabled = enabled) { Text("Remove Cover Art") }
            }
        }
    }
    if (choosing) MediaChooserDialog(target.account, MediaChoice.COVER_ART, id, onCancel = { choosing = false }) { chosen -> choosing = false; update { it.copy(coverArtMediaId = chosen.mediaId) } }
}

@Composable
private fun TimeSlider(label: String, value: Long, duration: Long, enabled: Boolean, set: (Long) -> Unit) = Column {
    Row(Modifier.clearAndSetSemantics { }) { Text(label, Modifier.weight(1f)); Text(MediaDraft.formatTime(value), color = LocalAppTheme.current.muted) }
    Slider(
        value.toFloat(), { raw -> val time = (raw.toLong() / MediaDraft.STEP * MediaDraft.STEP); if (time != value) set(time) },
        Modifier.semantics { contentDescription = label; stateDescription = MediaDraft.formatTime(value) }, enabled = enabled, valueRange = 0f..duration.toFloat(),
    )
}

/** The copies the server keeps: one bar cut in proportion to their bytes, and a list to delete them from. */
@Composable
private fun StoredVersions(versions: List<StoredVersion>, deleting: StoredVersion?, setDeleting: (StoredVersion?) -> Unit, enabled: Boolean, delete: suspend (StoredVersion) -> Unit) {
    if (versions.isEmpty()) return
    val theme = LocalAppTheme.current
    val scope = rememberCoroutineScope()
    var open by remember { mutableStateOf(false) }
    var asking by remember { mutableStateOf<StoredVersion?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    // The web app's two alternating colors.
    fun color(index: Int) = if (index % 2 == 0) theme.anchor else theme.navAnchor
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle("Stored Versions")
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable(onClickLabel = if (open) "Hide the versions" else "Show the versions") { open = !open }.padding(vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(if (versions.size == 1) "1 version" else "${versions.size} versions", Modifier.weight(1f))
                Text(ByteFormat.string(StoredVersion.totalBytes(versions)), color = theme.muted)
                Icon(if (open) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore, null)
            }
            Row(Modifier.fillMaxWidth().height(12.dp).clip(CircleShape)) {
                StoredVersion.shares(versions).forEachIndexed { index, share -> Box(Modifier.weight(share.toFloat().coerceAtLeast(0.0001f)).fillMaxHeight().background(color(index))) }
            }
        }
        AnimatedVisibility(open) {
            Column {
                versions.forEachIndexed { index, version ->
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Box(Modifier.size(10.dp).background(color(index), CircleShape))
                        Text(version.label, Modifier.weight(1f))
                        Text(ByteFormat.string(version.bytes), color = theme.muted)
                        if (deleting == version) Box(Modifier.size(48.dp), Alignment.Center) { CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp) }
                        // (The server keeps the last copy: deleting that is deleting the item.)
                        else IconButton({ asking = version }, enabled = enabled && versions.size > 1 && deleting == null) { Icon(Icons.Filled.Delete, "Delete ${version.label}") }
                    }
                }
            }
        }
        error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        Note("Every copy counts toward the owner's storage.")
    }
    asking?.let { version ->
        AlertDialog(
            onDismissRequest = { asking = null }, title = { Text("Delete ${version.label} (${ByteFormat.string(version.bytes)})?") },
            text = {
                Text(
                    if (version.conversion == rellm.MediaOuterClass.MediaConversion.MEDIA_CONVERSION_ORIGINAL) "This is the file as it was uploaded. Only the smaller copies will be left. This can't be undone."
                    else "It's deleted from the server right away. This can't be undone.",
                )
            },
            confirmButton = {
                TextButton({
                    asking = null; setDeleting(version); error = null
                    scope.launch {
                        try { delete(version) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = editFailure(e) }
                        setDeleting(null)
                    }
                }) { Text("Delete") }
            },
            dismissButton = { TextButton({ asking = null }) { Text("Cancel") } },
        )
    }
}
