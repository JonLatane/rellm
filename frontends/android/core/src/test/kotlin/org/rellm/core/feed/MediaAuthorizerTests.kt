package org.rellm.core.feed

import kotlin.test.Test
import kotlin.test.assertEquals

class MediaAuthorizerTests {
    private val authorizer = MediaAuthorizer(mapOf("Rellm.org" to "tok en"))

    @Test fun addsTheTokenToThatServersMediaOnly() {
        assertEquals("https://rellm.org/media/abc?authorization=tok%20en", authorizer.authorize("https://rellm.org/media/abc"))
        assertEquals("https://rellm.org/media/abc?size=small&authorization=tok%20en", authorizer.authorize("https://rellm.org/media/abc?size=small"))
        assertEquals("https://other.org/media/abc", authorizer.authorize("https://other.org/media/abc"))
        assertEquals("https://rellm.org/post/abc", authorizer.authorize("https://rellm.org/post/abc"))
        assertEquals("http://rellm.org/media/abc", authorizer.authorize("http://rellm.org/media/abc"))
    }

    @Test fun neverAddsItTwice() {
        val once = authorizer.authorize("https://rellm.org/media/abc")
        assertEquals(once, authorizer.authorize(once))
    }

    @Test fun anItemListedWithAnAccountOpensWithThatAccountsTokenOnly() {
        val url = "https://x.example/media/1"
        val tokens = MediaTokens.of(listOf(MediaTokens.Token("off", "x.example", "t-off", active = false), MediaTokens.Token("on", "x.example", "t-on", active = true)))
        assertEquals("$url?authorization=t-on", tokens.authorize(url, null))
        assertEquals("$url?authorization=t-off", tokens.authorize(url, "off"))
        assertEquals("$url?authorization=t-on", tokens.authorize(url, "on"))
        // Signed out since: no token rather than someone else's.
        assertEquals(url, tokens.authorize(url, "gone"))
        assertEquals("https://other.example/media/1", tokens.authorize("https://other.example/media/1", "off"))
    }
}
