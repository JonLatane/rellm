package org.rellm.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.rellm.core.feed.ContactDetail
import org.rellm.core.feed.ContactFields
import org.rellm.core.feed.FeedFailure
import org.rellm.core.feed.MediaChoice
import org.rellm.core.feed.MediaItem
import org.rellm.core.feed.PasswordChangeOutcome
import org.rellm.core.feed.ProfileChange
import org.rellm.core.feed.ProfileDetail
import org.rellm.core.feed.VisibilityChoice

private sealed interface AvatarEdit {
    data object Unchanged : AvatarEdit
    data object Removed : AvatarEdit
    data class Picked(val item: MediaItem) : AvatarEdit
}

/** Edits the signed-in user's own profile: picture, name, username, bio, who sees it, contact methods (with verification), password and account deletion. */
@Composable
fun EditProfilePage(accountId: String) {
    val model = LocalModel.current
    val nav = LocalNav.current
    val book by model.accounts.bookFlow.collectAsState()
    val account = book.rellm.firstOrNull { it.id == accountId }
    val scope = rememberCoroutineScope()
    if (account == null) { EmptyState("Sign in to edit your profile"); return }
    val data = remember(account.id) { model.dataSource(account.host, account.id) }
    var original by remember(accountId) { mutableStateOf<ProfileDetail?>(null) }
    var loadFailed by remember(accountId) { mutableStateOf(false) }
    var realName by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var bio by remember { mutableStateOf("") }
    var visibility by remember { mutableStateOf(VisibilityChoice.SERVER_PUBLIC) }
    var approves by remember { mutableStateOf(false) }
    var tagFreely by remember { mutableStateOf(false) }
    var avatar by remember { mutableStateOf<AvatarEdit>(AvatarEdit.Unchanged) }
    var email by remember { mutableStateOf(ContactFields()) }
    var phone by remember { mutableStateOf(ContactFields()) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    var pickingAvatar by remember { mutableStateOf(false) }
    var changingPassword by remember { mutableStateOf(false) }
    var confirmingDelete by remember { mutableStateOf(false) }

    fun apply(profile: ProfileDetail) {
        original = profile; loadFailed = false
        realName = profile.realName; username = profile.username; bio = profile.bio
        visibility = profile.visibility ?: VisibilityChoice.SERVER_PUBLIC
        approves = profile.approvesFollowers; tagFreely = profile.friendsTagFreely
        avatar = AvatarEdit.Unchanged
        email = ContactFields(profile.email); phone = ContactFields(profile.phone)
    }
    suspend fun load() {
        try { apply(data.ownProfile()) } catch (e: CancellationException) { throw e } catch (e: Exception) { loadFailed = original == null }
    }
    // After a contact is verified the baseline is refreshed. Every field keeps what the reader typed, but one they haven't touched follows the fresh
    // baseline: left at the old value it would read as an edit, and a save would undo what another device changed meanwhile.
    suspend fun reloadContact() {
        try {
            val fresh = data.ownProfile()
            val old = original
            original = fresh
            if (old != null) {
                if (realName == old.realName) realName = fresh.realName
                if (username == old.username) username = fresh.username
                if (bio == old.bio) bio = fresh.bio
                if (visibility == (old.visibility ?: VisibilityChoice.SERVER_PUBLIC)) visibility = fresh.visibility ?: VisibilityChoice.SERVER_PUBLIC
                if (approves == old.approvesFollowers) approves = fresh.approvesFollowers
                if (tagFreely == old.friendsTagFreely) tagFreely = fresh.friendsTagFreely
                // Both contacts, the verified one included: what the reader changed while the code was on its way (its visibility, its consent, even
                // its number) is kept, and what they didn't follows the server.
                email = email.rebased(old.email, fresh.email)
                phone = phone.rebased(old.phone, fresh.phone)
            } else {
                email = ContactFields(fresh.email)
                phone = ContactFields(fresh.phone)
            }
        } catch (e: CancellationException) { throw e } catch (_: Exception) { }
    }
    LaunchedEffect(accountId) { load() }

    val base = original
    /** The picture the editor currently shows (what the chooser highlights): the picked one, none once removed, else the saved one. */
    val currentAvatarMediaId = when (val a = avatar) { is AvatarEdit.Picked -> a.item.mediaId; AvatarEdit.Removed -> null; AvatarEdit.Unchanged -> base?.avatarMediaId }
    val change = if (base == null) ProfileChange() else ProfileChange(
        username = username.takeIf { it != base.username }, realName = realName.takeIf { it != base.realName }, bio = bio.takeIf { it != base.bio },
        visibility = visibility.takeIf { it != base.visibility }, approvesFollowers = approves.takeIf { it != base.approvesFollowers },
        friendsTagFreely = tagFreely.takeIf { it != base.friendsTagFreely },
        avatar = when (val a = avatar) {
            AvatarEdit.Unchanged -> null
            AvatarEdit.Removed -> if (base.avatarMediaId != null) ProfileChange.AvatarChange.Remove else null
            is AvatarEdit.Picked -> if (a.item.mediaId != base.avatarMediaId) a.item.mediaId?.let { ProfileChange.AvatarChange.Set(it) } else null
        },
        email = email.change(base.email), phone = phone.change(base.phone),
    )

    when {
        base == null -> if (loadFailed) ErrorLine("Couldn't load your profile.", onRetry = { loadFailed = false; scope.launch { load() } }) else Loading()
        else -> Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("@${account.username}@${account.host}", color = LocalAppTheme.current.muted)

            SectionHeader("Picture", Modifier)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                val name = realName.ifEmpty { username }
                when (val a = avatar) {
                    is AvatarEdit.Picked -> MediaThumb(a.item, Modifier.size(72.dp).clip(CircleShape))
                    AvatarEdit.Removed -> Avatar(null, name, 72.dp)
                    AvatarEdit.Unchanged -> Avatar(data.avatarUrl(base.raw)?.let { model.authorize(it) }, name, 72.dp)
                }
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    OutlinedButton({ pickingAvatar = true }) { Text("Choose from My Media") }
                    if (avatar != AvatarEdit.Removed && (base.avatarMediaId != null || avatar != AvatarEdit.Unchanged)) {
                        TextButton({ avatar = AvatarEdit.Removed }) { Text("Remove", color = MaterialTheme.colorScheme.error) }
                    }
                }
            }

            SectionHeader("About you", Modifier)
            OutlinedTextField(realName, { realName = it }, Modifier.fillMaxWidth(), label = { Text("Name") }, singleLine = true)
            OutlinedTextField(username, { username = it }, Modifier.fillMaxWidth(), label = { Text("Username") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii))
            OutlinedTextField(bio, { bio = it }, Modifier.fillMaxWidth(), label = { Text("Bio (Markdown)") }, minLines = 3, maxLines = 10)

            SectionHeader("Privacy", Modifier)
            VisibilityField(visibility, "Who can see your profile", VisibilityChoice.entries.filter { it != VisibilityChoice.DIRECT }) { visibility = it }
            ToggleRow("Approve people who follow me", approves) { approves = it }
            ToggleRow("Friends can tag me without asking", tagFreely) { tagFreely = it }

            ContactSection("Email", "mailto:", email, base.email, KeyboardType.Email, data, { email = it }, { notice = it }, { error = it }) { scope.launch { reloadContact() } }
            ContactSection("Phone", "tel:", phone, base.phone, KeyboardType.Phone, data, { phone = it }, { notice = it }, { error = it }) { scope.launch { reloadContact() } }
            notice?.let { Text("✓ $it", fontSize = 13.sp) }
            ReportError(error) { error = null }

            SectionHeader("Security", Modifier)
            OutlinedButton({ changingPassword = true }, Modifier.fillMaxWidth()) { Text("Change Password") }
            OutlinedButton({ nav.push(Route.Sessions) }, Modifier.fillMaxWidth()) { Text("Signed-In Devices") }

            Button(
                onClick = {
                    saving = true; error = null; notice = null
                    scope.launch {
                        // The session this save is made under: a sign-in that replaces it meanwhile keeps its own stored name and picture.
                        val startedUnder = model.accounts.refreshTokenFor(account.id)
                        try { apply(data.updateProfile(change)); model.accounts.noteRellmProfile(account.id, startedUnder, original!!.username, original!!.realName, original!!.avatarMediaId); nav.pop() }
                        catch (e: CancellationException) { throw e } catch (e: Exception) { error = writeFailure(e) } finally { saving = false }
                    }
                },
                enabled = !change.isEmpty && !saving, modifier = Modifier.fillMaxWidth(),
            ) { Text(if (saving) "Saving…" else "Save") }

            HorizontalDivider()
            OutlinedButton({ confirmingDelete = true }, Modifier.fillMaxWidth()) { Text("Delete Account", color = MaterialTheme.colorScheme.error) }
            Text("Deleting your account removes your posts, events and media from ${account.host}. This can't be undone.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
        }
    }

    if (pickingAvatar) {
        // The same chooser a logo or a tab icon uses: tapping an image (or uploading a new one) picks it and closes the dialog.
        MediaChooserDialog(account, MediaChoice.AVATAR, currentAvatarMediaId, onCancel = { pickingAvatar = false }) { item ->
            pickingAvatar = false
            avatar = AvatarEdit.Picked(item)
        }
    }
    if (changingPassword && base != null) PasswordDialog(account.userId, base.hasPassword, data) { changingPassword = false }
    if (confirmingDelete) AlertDialog(
        onDismissRequest = { confirmingDelete = false }, title = { Text("Delete your account?") }, text = { Text("This can't be undone.") },
        confirmButton = {
            TextButton({
                confirmingDelete = false; error = null; notice = null
                scope.launch {
                    try {
                        data.deleteAccount(account.userId)
                        // Back past the profile, which is gone too, before the account goes.
                        val tabs = tabsOf(model.branding.value, model.dynamicTabs.value)
                        nav.leavePagesOfDeleted(account) { tabs.getOrNull(it)?.profile(nav.mainHost)?.isProfileOf(account, nav.mainHost) == true }
                        model.accounts.forgetRellm(account.id)
                    } catch (e: CancellationException) { throw e } catch (e: Exception) { error = writeFailure(e) }
                }
            }) { Text("Delete Account", color = MaterialTheme.colorScheme.error) }
        },
        dismissButton = { TextButton({ confirmingDelete = false }) { Text("Cancel") } },
    )
}

/** One contact method: the value, who sees it, consent, and (once saved) verification and sign-in use. */
@Composable
private fun ContactSection(
    title: String, scheme: String, fields: ContactFields, saved: ContactDetail?, keyboard: KeyboardType, data: org.rellm.core.feed.RellmDataSource,
    onChange: (ContactFields) -> Unit, onNotice: (String?) -> Unit, onError: (String?) -> Unit, onVerified: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var code by remember { mutableStateOf("") }
    var verifying by remember { mutableStateOf(false) }
    SectionHeader(title, Modifier)
    OutlinedTextField(fields.value, { onChange(fields.copy(value = it)) }, Modifier.fillMaxWidth(), label = { Text(title) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = keyboard))
    if (fields.value.isEmpty()) return
    VisibilityField(fields.visibility, "Who can see it", VisibilityChoice.entries.filter { it != VisibilityChoice.DIRECT }) { onChange(fields.copy(visibility = it)) }
    ToggleRow("OK to send me codes and notices here", fields.consent) { onChange(fields.copy(consent = it)) }
    if (saved != null && saved.value == fields.value.trim()) {
        if (saved.verified) {
            Text("✓ Verified", color = androidx.compose.ui.graphics.Color(0xFF2E9E5B), fontWeight = FontWeight.SemiBold)
            ToggleRow("Use to sign in", fields.useForSignIn) { onChange(fields.copy(useForSignIn = it)) }
        } else {
            OutlinedButton(
                onClick = {
                    verifying = true; onError(null); onNotice(null)
                    scope.launch {
                        try { data.startVerification(scheme + saved.value); onNotice("We sent a code to ${saved.value}.") } catch (e: CancellationException) { throw e } catch (e: Exception) { onError(writeFailure(e)) }
                    }
                },
                enabled = saved.consent,
            ) { Text("Send verification code") }
            // The server only sends to an address that has agreed (saved with the switch above on).
            if (!saved.consent) Text("Turn on “OK to send me codes and notices here” and save first.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
            if (verifying) {
                OutlinedTextField(code, { code = it }, Modifier.fillMaxWidth(), label = { Text("Code") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                OutlinedButton(
                    onClick = {
                        onError(null); onNotice(null)
                        scope.launch {
                            try { data.verify(scheme + saved.value, code); code = ""; verifying = false; onVerified() } catch (e: CancellationException) { throw e } catch (e: Exception) { onError(writeFailure(e)) }
                        }
                    },
                    enabled = code.isNotBlank(),
                ) { Text("Verify") }
            }
        }
    } else Text("Save to verify it.", fontSize = 12.sp, color = LocalAppTheme.current.muted)
}

/**
 * Sets a new password. An account that has one proves it with the current one; an account that doesn't confirms a code sent to a
 * verified phone or email.
 */
@Composable
private fun PasswordDialog(userId: String, hasPassword: Boolean, data: org.rellm.core.feed.RellmDataSource, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    var current by remember { mutableStateOf("") }
    var new by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var needsCode by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() }, title = { Text("Change Password") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val hidden = PasswordVisualTransformation()
                if (hasPassword) OutlinedTextField(current, { current = it }, Modifier.fillMaxWidth(), label = { Text("Current password") }, singleLine = true, visualTransformation = hidden)
                OutlinedTextField(new, { new = it }, Modifier.fillMaxWidth(), label = { Text("New password (8+ characters)") }, singleLine = true, visualTransformation = hidden)
                OutlinedTextField(confirm, { confirm = it }, Modifier.fillMaxWidth(), label = { Text("New password again") }, singleLine = true, visualTransformation = hidden)
                if (needsCode) OutlinedTextField(code, { code = it }, Modifier.fillMaxWidth(), label = { Text("Code we sent you") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                val muted = LocalAppTheme.current.muted
                when {
                    needsCode -> Text("To set a first password, enter the code we sent to your verified phone or email.", fontSize = 12.sp, color = muted)
                    !hasPassword -> Text("This account has no password yet. We'll send a code to your verified phone or email to confirm it's you.", fontSize = 12.sp, color = muted)
                }
                message?.let { ErrorLine(it) }
                Text("Changing your password signs out your other devices.", fontSize = 12.sp, color = muted)
            }
        },
        confirmButton = {
            TextButton(
                enabled = !busy && new.length >= 8 && new == confirm && (!hasPassword || current.isNotEmpty()) && (!needsCode || code.isNotEmpty()),
                onClick = {
                    busy = true; message = null
                    scope.launch {
                        try {
                            when (data.changePassword(userId, if (hasPassword) current else null, new, if (needsCode) code else null)) {
                                PasswordChangeOutcome.CHANGED -> onDismiss()
                                PasswordChangeOutcome.NEEDS_CODE -> needsCode = true
                                PasswordChangeOutcome.CODE_COULD_NOT_BE_SENT -> message = "We couldn't send a code. Add and verify a phone or email on your profile first."
                            }
                        } catch (e: CancellationException) { throw e } catch (e: Exception) { message = writeFailure(e) } finally { busy = false }
                    }
                },
            ) { Text(if (needsCode) "Confirm" else "Save") }
        },
        dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("Cancel") } },
    )
}
