package org.rellm.core.accounts

import com.google.protobuf.Timestamp
import rellm.ServerConfigurationOuterClass.ServerConfiguration
import rellm.ServerConfigurationOuterClass.ServerInfo
import rellm.Users
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class PolicyUpdateTests {
    private val account = RellmAccount(host = "bullcity.social", userId = "u1", username = "jon", displayName = null, avatarMediaId = null, refreshToken = "r")
    private fun at(seconds: Long) = Timestamp.newBuilder().setSeconds(seconds).build()
    private val configuration = ServerConfiguration.newBuilder()
        .setServerInfo(
            ServerInfo.newBuilder().setPrivacyPolicy("Private.").setPrivacyPolicyUpdatedAt(at(10))
                .setMediaPolicy("Media.").setMediaPolicyUpdatedAt(at(20)),
        ).build()

    @Test
    fun showsOnlyThePendingPoliciesAndTheirVersions() {
        val pending = Users.PendingPolicies.newBuilder().setMediaPolicyUpdatedAt(at(20)).build()
        val update = assertNotNull(PolicyUpdate.of(account, pending, configuration))
        assertEquals(listOf("Media Policy"), update.sections.map { it.title })
        assertNull(update.privacyVersion)
        assertEquals(at(20), update.mediaVersion)
        assertEquals("bullcity.social", update.serverName)
    }

    @Test
    fun nothingPendingIsNoPrompt() {
        assertNull(PolicyUpdate.of(account, Users.PendingPolicies.getDefaultInstance(), configuration))
    }
}
