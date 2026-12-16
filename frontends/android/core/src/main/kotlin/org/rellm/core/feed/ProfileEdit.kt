package org.rellm.core.feed

import rellm.MediaOuterClass
import rellm.Users
import rellm.VisibilityModeration

/** One contact method (email or phone) as the profile editor holds it. [value] is without the `mailto:`/`tel:` scheme. */
data class ContactDetail(val value: String, val visibility: VisibilityChoice?, val verified: Boolean, val useForSignIn: Boolean, val consent: Boolean) {
    companion object {
        fun of(method: Users.ContactMethod?, scheme: String): ContactDetail? {
            if (method == null || !method.hasValue() || method.value.isEmpty()) return null
            return ContactDetail(
                method.value.removePrefix(scheme), VisibilityChoice.of(method.visibility), method.hasVerifiedAt(),
                method.hasUseForSignIn() && method.useForSignIn, method.consentState == Users.ContactConsentState.CONTACT_CONSENT_GRANTED,
            )
        }
    }
}

/** What the editor holds for one contact method, and the change that turns the saved one into it. */
data class ContactFields(
    val value: String = "", val visibility: VisibilityChoice = VisibilityChoice.PRIVATE, val useForSignIn: Boolean = false, val consent: Boolean = false,
) {
    constructor(detail: ContactDetail?) : this(detail?.value ?: "", detail?.visibility ?: VisibilityChoice.PRIVATE, detail?.useForSignIn ?: false, detail?.consent ?: false)

    /**
     * These fields moved onto a fresh copy of the saved contact (after a verification, say). A contact is one thing: the reader's visibility and
     * consent were chosen for one address, so they never move to another. If the reader typed another address, all of this stays as it is; if
     * the saved address changed under them (another device), all of it follows [fresh]; only when it is still the same address does each setting
     * the reader hasn't touched follow [fresh] on its own (sign-in, say, which the verification may just have switched on).
     */
    fun rebased(old: ContactDetail?, fresh: ContactDetail?): ContactFields {
        val was = ContactFields(old)
        val now = ContactFields(fresh)
        // Compared as `change` does, trimmed: a stray space after the saved address isn't a typed address.
        if (value.trim() != was.value.trim()) return this
        if (was.value.trim() != now.value.trim()) return now
        return ContactFields(
            value = now.value,
            visibility = if (visibility == was.visibility) now.visibility else visibility,
            useForSignIn = if (useForSignIn == was.useForSignIn) now.useForSignIn else useForSignIn,
            consent = if (consent == was.consent) now.consent else consent,
        )
    }

    /** The change that turns [original] into this, if there is one. */
    fun change(original: ContactDetail?): ProfileChange.ContactChange? {
        val trimmed = value.trim()
        if (trimmed.isEmpty()) return if (original == null) null else ProfileChange.ContactChange.Remove
        val valueChanged = trimmed != original?.value
        if (!valueChanged && visibility == (original?.visibility ?: VisibilityChoice.PRIVATE) && useForSignIn == (original?.useForSignIn ?: false) && consent == (original?.consent ?: false)) return null
        // Turning sign-in on or off is only sent for a contact that is already saved (a new value always starts switched off).
        return ProfileChange.ContactChange.Set(trimmed, visibility, if (valueChanged) null else useForSignIn, consent)
    }
}

/** A profile as its editor sees it: the whole `User` it came from (`UpdateUser` replaces every field it is sent) and the parsed bits. */
data class ProfileDetail(val raw: Users.User, val email: ContactDetail?, val phone: ContactDetail?) {
    val username: String get() = raw.username
    val realName: String get() = raw.realName
    val bio: String get() = raw.bio
    val visibility: VisibilityChoice? get() = VisibilityChoice.of(raw.visibility)
    /** People who ask to follow need the owner's approval. */
    val approvesFollowers: Boolean get() = raw.defaultFollowModeration == VisibilityModeration.Moderation.PENDING
    val friendsTagFreely: Boolean get() = raw.friendTagModeration == VisibilityModeration.Moderation.UNMODERATED
    val hasPassword: Boolean get() = raw.hasPassword
    val avatarMediaId: String? get() = if (raw.hasAvatar()) raw.avatar.id else null

    companion object {
        fun of(user: Users.User) = ProfileDetail(
            user, ContactDetail.of(if (user.hasEmail()) user.email else null, "mailto:"), ContactDetail.of(if (user.hasPhone()) user.phone else null, "tel:"),
        )
    }
}

/** The fields of the signed-in user's profile an edit changes; unset ones stay as the server has them. */
data class ProfileChange(
    val username: String? = null, val realName: String? = null, val bio: String? = null, val visibility: VisibilityChoice? = null,
    val approvesFollowers: Boolean? = null, val friendsTagFreely: Boolean? = null,
    /** [AvatarChange.Remove] removes the picture. */
    val avatar: AvatarChange? = null, val email: ContactChange? = null, val phone: ContactChange? = null,
) {
    sealed interface AvatarChange {
        data object Remove : AvatarChange
        data class Set(val mediaId: String) : AvatarChange
    }

    sealed interface ContactChange {
        data object Remove : ContactChange
        /** A changed value starts out unverified. [consent] records whether the person agrees to be sent codes and notices there. */
        data class Set(val value: String, val visibility: VisibilityChoice, val useForSignIn: Boolean?, val consent: Boolean?) : ContactChange
    }

    val isEmpty: Boolean get() = this == ProfileChange()

    /** Puts the change onto a fresh copy of the user (the one `UpdateUser` is sent). */
    fun apply(user: Users.User.Builder) {
        username?.let { user.username = it.trim() }
        realName?.let { user.realName = it.trim() }
        bio?.let { user.bio = it }
        visibility?.let { user.visibility = it.proto }
        approvesFollowers?.let { user.defaultFollowModeration = if (it) VisibilityModeration.Moderation.PENDING else VisibilityModeration.Moderation.UNMODERATED }
        friendsTagFreely?.let { user.friendTagModeration = if (it) VisibilityModeration.Moderation.UNMODERATED else VisibilityModeration.Moderation.PENDING }
        when (avatar) {
            null -> {}
            AvatarChange.Remove -> user.clearAvatar()
            is AvatarChange.Set -> user.avatar = MediaOuterClass.MediaReference.newBuilder().setId(avatar.mediaId).build()
        }
        email?.let { change -> method(change, "mailto:", if (user.hasEmail()) user.email else null)?.let { user.email = it } ?: user.clearEmail() }
        phone?.let { change -> method(change, "tel:", if (user.hasPhone()) user.phone else null)?.let { user.phone = it } ?: user.clearPhone() }
    }

    private fun method(change: ContactChange, scheme: String, current: Users.ContactMethod?): Users.ContactMethod? = when (change) {
        ContactChange.Remove -> null
        is ContactChange.Set -> change.value.trim().takeIf { it.isNotEmpty() }?.let { trimmed ->
            val method = (current?.toBuilder() ?: Users.ContactMethod.newBuilder())
            method.value = if (trimmed.startsWith(scheme)) trimmed else scheme + trimmed
            method.visibility = change.visibility.proto
            change.useForSignIn?.let { method.useForSignIn = it }
            change.consent?.let { method.consentState = if (it) Users.ContactConsentState.CONTACT_CONSENT_GRANTED else Users.ContactConsentState.CONTACT_CONSENT_REVOKED }
            method.build()
        }
    }
}

enum class PasswordChangeOutcome { CHANGED, NEEDS_CODE, CODE_COULD_NOT_BE_SENT }

/** How the viewer and a person are connected. */
enum class FollowState {
    NONE,
    /** The viewer asked to follow; the person hasn't approved yet. */
    REQUESTED,
    FOLLOWING,
    /** Both follow each other. */
    FRIENDS,
    /** The person follows the viewer, not the other way round. */
    FOLLOWED_BY,
    /** The viewer is looking at their own profile. */
    SELF;

    val isFollowing: Boolean get() = this == FOLLOWING || this == FRIENDS

    companion object {
        private val APPROVED = setOf(VisibilityModeration.Moderation.APPROVED, VisibilityModeration.Moderation.UNMODERATED)

        fun of(user: Users.User, viewerId: String?): FollowState {
            if (viewerId != null && viewerId == user.id) return SELF
            val following = user.hasCurrentUserFollow() && user.currentUserFollow.targetUserModeration in APPROVED
            val requested = user.hasCurrentUserFollow() && user.currentUserFollow.targetUserModeration == VisibilityModeration.Moderation.PENDING
            val followedBy = user.hasTargetCurrentUserFollow() && user.targetCurrentUserFollow.targetUserModeration in APPROVED
            return when {
                following -> if (followedBy) FRIENDS else FOLLOWING
                requested -> REQUESTED
                followedBy -> FOLLOWED_BY
                else -> NONE
            }
        }
    }
}
