package org.rellm.core.feed

import rellm.ServerConfigurationOuterClass.ApnsConfig
import rellm.ServerConfigurationOuterClass.ApnsKey
import rellm.ServerConfigurationOuterClass.FcmConfig
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class PushKeysTests {
    private fun saved(team: String, key: String) = ApnsKey.newBuilder().setTeamId(team).setKeyId(key).setPrivateKeySet(true).build()
    private fun configWith(apns: ApnsConfig) = ServerConfiguration.newBuilder().setApnsConfig(apns).build()

    @Test fun anUntouchedApnsFormSendsNothing() {
        val opened = ApnsKeysDraft.of(configWith(ApnsConfig.newBuilder().setShared(saved("ABCDE12345", "KEYID12345")).build()))
        val out = ServerConfiguration.newBuilder()
        opened.apply(out)
        assertFalse(out.hasApnsConfig())
        assertTrue(opened.anySaved)
    }

    @Test fun onlyTheChangedSlotsAreSentTrimmed() {
        val opened = ApnsKeysDraft.of(configWith(ApnsConfig.newBuilder().setShared(saved("ABCDE12345", "KEYID12345")).build()))
        val edited = opened.with(ApnsKeysDraft.Which.SANDBOX, ApnsKeysDraft.Slot(" TEAM123456 ", " SBKEY12345 ", " -----BEGIN-----\n "))
        val out = ServerConfiguration.newBuilder()
        edited.apply(out)
        val apns = out.apnsConfig
        assertFalse(apns.hasShared())
        assertFalse(apns.hasProduction())
        assertEquals("SBKEY12345", apns.sandbox.keyId)
        assertEquals("TEAM123456", apns.sandbox.teamId)
        assertEquals("-----BEGIN-----", apns.sandbox.privateKey)
        assertFalse(apns.sandbox.privateKeySet)
    }

    @Test fun anApnsSaveIsConfirmedOnlyByWhatWasAsked() {
        val opened = ApnsKeysDraft.of(ServerConfiguration.getDefaultInstance())
        val edited = opened.with(ApnsKeysDraft.Which.SHARED, ApnsKeysDraft.Slot("ABCDE12345", "KEYID12345", "pem"))
        assertFalse(edited.isConfirmedBy(ServerConfiguration.getDefaultInstance()), "a server that ignores the setting")
        assertFalse(edited.isConfirmedBy(configWith(ApnsConfig.newBuilder().setShared(saved("ABCDE12345", "OLDKEY1234")).build())), "old IDs kept")
        assertTrue(edited.isConfirmedBy(configWith(ApnsConfig.newBuilder().setShared(saved("ABCDE12345", "KEYID12345")).build())))
        val cleared = ApnsKeysDraft.of(configWith(ApnsConfig.newBuilder().setShared(saved("ABCDE12345", "KEYID12345")).build()))
            .with(ApnsKeysDraft.Which.SHARED, ApnsKeysDraft.Slot())
        assertTrue(cleared.isConfirmedBy(ServerConfiguration.getDefaultInstance()))
        assertFalse(cleared.isConfirmedBy(configWith(ApnsConfig.newBuilder().setShared(saved("ABCDE12345", "KEYID12345")).build())))
    }

    @Test fun anFcmFormSendsOnlyATypedFileNeverAnEcho() {
        val fromServer = ServerConfiguration.newBuilder()
            .setFcmConfig(FcmConfig.newBuilder().setServiceAccountSet(true).setProjectId("p").setClientEmail("e@p")).build()
        val draft = FcmKeyDraft.of(fromServer)
        assertEquals("e@p (project p) — private key saved", draft.summary)
        val out = ServerConfiguration.newBuilder().setFcmConfig(FcmConfig.getDefaultInstance())
        draft.apply(out)
        assertFalse(out.hasFcmConfig())
        val typed = draft.copy(serviceAccountJson = "  {\"type\":\"service_account\"}\n")
        assertTrue(typed.canSave)
        val sent = ServerConfiguration.newBuilder()
        typed.apply(sent)
        assertEquals("{\"type\":\"service_account\"}", sent.fcmConfig.serviceAccountJson)
        assertFalse(sent.fcmConfig.clearServiceAccount)
    }

    @Test fun removingAskedForExplicitlyAndConfirmed() {
        val out = ServerConfiguration.newBuilder()
        FcmKeyDraft.remove(out)
        assertTrue(out.fcmConfig.clearServiceAccount)
        assertEquals("", out.fcmConfig.serviceAccountJson)
        val stillSaved = ServerConfiguration.newBuilder().setFcmConfig(FcmConfig.newBuilder().setServiceAccountSet(true)).build()
        assertFalse(FcmKeyDraft.isRemovalConfirmedBy(stillSaved))
        assertTrue(FcmKeyDraft.isRemovalConfirmedBy(ServerConfiguration.getDefaultInstance()))
        assertTrue(FcmKeyDraft.of(ServerConfiguration.getDefaultInstance()).summary.isEmpty())
    }
}
