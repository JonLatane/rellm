package org.rellm.core.feed

import rellm.ServerConfigurationOuterClass.ApnsConfig
import rellm.ServerConfigurationOuterClass.ApnsKey
import rellm.ServerConfigurationOuterClass.FcmConfig
import rellm.ServerConfigurationOuterClass.ServerConfiguration

// The server's push keys, as the web app's Sign In & Contact tab edits them (`ApnsEdits.elm`, `FcmEdits.elm`) and the iOS app's server settings do
// (`ApnsKeysForm`): Apple Push (APNs) for iPhones and Mac, Firebase Push (FCM) for Android. Each is a write-only secret: the server says only
// whether one is saved, so a form starts blank and a blank secret sent back means "keep what is stored". Neither key is ever put in a log.

/**
 * The Apple Push (APNs) keys: three slots as the server stores them -- `shared` (one key for both Apple environments, or just the team ID the other
 * two share), `production` and `sandbox` (a key of its own for that environment). [apply] sends only the slots *changed* from what the form
 * opened with, so an untouched slot is never written back from a stale snapshot, and nothing at all when nothing changed; a changed slot with every
 * field blank asks for its removal. (The server keeps a saved key's IDs when no private key comes with them, so a key's IDs change only together
 * with a pasted key.)
 */
data class ApnsKeysDraft(
    val shared: Slot = Slot(), val production: Slot = Slot(), val sandbox: Slot = Slot(),
    /** Nothing is saved on the server and its own `APNS_*` environment variables are in use (saving here replaces them). */
    val usingEnvironment: Boolean = false,
    private val original: Map<Which, Slot> = mapOf(Which.SHARED to shared, Which.PRODUCTION to production, Which.SANDBOX to sandbox),
) {
    enum class Which(val label: String) { SHARED("Key for both environments"), PRODUCTION("Production-only key"), SANDBOX("Sandbox-only key") }

    data class Slot(val teamId: String = "", val keyId: String = "", val privateKey: String = "", val privateKeySet: Boolean = false) {
        /** What the slot shows when it isn't being edited ("KEY (team TEAM) — private key saved"). */
        val summary: String get() {
            if (keyId.isEmpty() && !privateKeySet) return if (teamId.isEmpty()) "" else "Team $teamId"
            return keyId + (if (teamId.isEmpty()) "" else " (team $teamId)") + (if (privateKeySet) " — private key saved" else "")
        }
    }

    operator fun get(which: Which): Slot = when (which) { Which.SHARED -> shared; Which.PRODUCTION -> production; Which.SANDBOX -> sandbox }

    fun with(which: Which, slot: Slot): ApnsKeysDraft = when (which) {
        Which.SHARED -> copy(shared = slot); Which.PRODUCTION -> copy(production = slot); Which.SANDBOX -> copy(sandbox = slot)
    }

    /** Whether any slot differs from what the form opened with (a typed key, or changed IDs). */
    val isChanged: Boolean get() = Which.entries.any { this[it] != original[it] }

    /** Whether a private key is saved in any slot. */
    val anySaved: Boolean get() = Which.entries.any { this[it].privateKeySet }

    /** Whether the slots differ from [other]'s. */
    fun differsFrom(other: ApnsKeysDraft): Boolean = Which.entries.any { this[it] != other[it] }

    /** The changed slots onto [configuration]'s `apns_config` (trimmed; the output-only flags are never sent). Nothing changed: no `apns_config` at all, which the server reads as "leave the keys alone". */
    fun apply(configuration: ServerConfiguration.Builder) {
        if (!isChanged) { configuration.clearApnsConfig(); return }
        fun key(slot: Slot) = ApnsKey.newBuilder().setTeamId(slot.teamId.trim()).setKeyId(slot.keyId.trim()).setPrivateKey(slot.privateKey.trim()).build()
        val apns = ApnsConfig.newBuilder()
        if (shared != original[Which.SHARED]) apns.setShared(key(shared))
        if (production != original[Which.PRODUCTION]) apns.setProduction(key(production))
        if (sandbox != original[Which.SANDBOX]) apns.setSandbox(key(sandbox))
        configuration.setApnsConfig(apns.build())
    }

    /**
     * Whether [configuration] -- what the server answered a save with -- shows what this form asked for: each changed slot present with the IDs
     * typed (and a private key stored, if one was sent), or absent if it was cleared. A server that predates the setting accepts the call and
     * ignores it, and one that keeps a saved key's IDs when none is pasted answers with the old IDs; neither must read as saved.
     */
    fun isConfirmedBy(configuration: ServerConfiguration): Boolean {
        val apns = if (configuration.hasApnsConfig()) configuration.apnsConfig else ApnsConfig.getDefaultInstance()
        for (which in Which.entries) {
            if (this[which] == original[which]) continue
            val asked = this[which]
            val team = asked.teamId.trim(); val keyId = asked.keyId.trim(); val typedKey = asked.privateKey.trim().isNotEmpty()
            val (has, answered) = when (which) {
                Which.SHARED -> apns.hasShared() to apns.shared
                Which.PRODUCTION -> apns.hasProduction() to apns.production
                Which.SANDBOX -> apns.hasSandbox() to apns.sandbox
            }
            if (team.isEmpty() && keyId.isEmpty() && !typedKey) { if (has) return false }
            else {
                if (!has || answered.teamId != team || answered.keyId != keyId) return false
                if (typedKey && !answered.privateKeySet) return false
            }
        }
        return true
    }

    companion object {
        fun of(configuration: ServerConfiguration): ApnsKeysDraft {
            val apns = if (configuration.hasApnsConfig()) configuration.apnsConfig else ApnsConfig.getDefaultInstance()
            fun slot(has: Boolean, key: ApnsKey) = if (has) Slot(key.teamId, key.keyId, "", key.privateKeySet) else Slot()
            return ApnsKeysDraft(slot(apns.hasShared(), apns.shared), slot(apns.hasProduction(), apns.production), slot(apns.hasSandbox(), apns.sandbox), apns.usingEnvironment)
        }
    }
}

/**
 * The Firebase Push (FCM) service account: one key file serves every brand's app in its Firebase project. The file is write-only (the server
 * says only that one is saved, and its project and account email); [apply] sends a typed file (trimmed) and otherwise *nothing at all* -- never an
 * echo of what the server returned -- and a saved key is removed only by [remove] (`clear_service_account`).
 */
data class FcmKeyDraft(
    val serviceAccountJson: String = "",
    /** A service account is already saved (the typed file is blank regardless), and whose it is. */
    val serviceAccountSet: Boolean = false,
    val projectId: String = "",
    val clientEmail: String = "",
    /** Nothing is saved on the server and its own `FCM_SERVICE_ACCOUNT_JSON` environment variable is in use (saving here replaces it). */
    val usingEnvironment: Boolean = false,
) {
    /** Something typed to send: saving an empty form changes nothing. */
    val canSave: Boolean get() = serviceAccountJson.isNotBlank()

    /** What the account shows when it isn't being edited ("push@project.iam… (project name) — private key saved"). */
    val summary: String get() = when {
        !serviceAccountSet && !usingEnvironment -> ""
        else -> clientEmail + (if (projectId.isEmpty()) "" else " (project $projectId)") + (if (serviceAccountSet) " — private key saved" else "")
    }

    fun apply(configuration: ServerConfiguration.Builder) {
        if (canSave) configuration.setFcmConfig(FcmConfig.newBuilder().setServiceAccountJson(serviceAccountJson.trim()).build()) else configuration.clearFcmConfig()
    }

    /** Whether [configuration] -- the server's answer to a save of the typed file -- shows a service account saved (a server that predates the setting ignores it). */
    fun isConfirmedBy(configuration: ServerConfiguration): Boolean = configuration.hasFcmConfig() && configuration.fcmConfig.serviceAccountSet

    companion object {
        fun of(configuration: ServerConfiguration): FcmKeyDraft {
            if (!configuration.hasFcmConfig()) return FcmKeyDraft()
            val fcm = configuration.fcmConfig
            return FcmKeyDraft("", fcm.serviceAccountSet, fcm.projectId, fcm.clientEmail, fcm.usingEnvironment)
        }

        /** Removes the saved service account (the server falls back to its `FCM_SERVICE_ACCOUNT_JSON`, if it has one). */
        fun remove(configuration: ServerConfiguration.Builder) {
            configuration.setFcmConfig(FcmConfig.newBuilder().setClearServiceAccount(true).build())
        }

        /** Whether [configuration] -- the server's answer to a removal -- shows no saved service account. */
        fun isRemovalConfirmedBy(configuration: ServerConfiguration): Boolean = !configuration.hasFcmConfig() || !configuration.fcmConfig.serviceAccountSet
    }
}
