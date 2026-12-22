package org.rellm.core.accounts

import kotlin.test.Test
import kotlin.test.assertEquals
import rellm.ServerConfigurationOuterClass

class SignUpTermsTests {
    private fun configuration(name: String, description: String, privacy: String, media: String) =
        ServerConfigurationOuterClass.ServerConfiguration.newBuilder().apply {
            setServerInfo(ServerConfigurationOuterClass.ServerInfo.newBuilder().setName(name).setDescription(description).setPrivacyPolicy(privacy).setMediaPolicy(media))
        }.build()

    @Test
    fun showsDescriptionAndPoliciesInTheWebAppsOrder() {
        val terms = SignUpTerms.of(configuration("Bull City", " Hello ", "Private.", "Media."), "bullcity.social")
        assertEquals("Bull City", terms.serverName)
        assertEquals(
            listOf(SignUpTerms.Section("", "Hello"), SignUpTerms.Section("Privacy Policy", "Private."), SignUpTerms.Section("Media Policy", "Media.")),
            terms.sections,
        )
    }

    @Test
    fun leavesOutBlankSectionsAndFallsBackToTheHost() {
        val terms = SignUpTerms.of(configuration("", "", "  \n", "Media."), "bullcity.social")
        assertEquals("bullcity.social", terms.serverName)
        assertEquals(listOf(SignUpTerms.Section("Media Policy", "Media.")), terms.sections)
    }
}
