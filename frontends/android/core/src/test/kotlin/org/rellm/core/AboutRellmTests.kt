package org.rellm.core

import org.rellm.core.content.MarkdownParser
import org.rellm.core.content.RichBlock
import org.rellm.core.content.RichInline
import kotlin.test.Test
import kotlin.test.assertEquals

/** The iOS app's `AboutRellmTests`, for the Android port. */
class AboutRellmTests {
    @Test fun theBlurbsLinks() {
        val blocks = MarkdownParser("https://bullcity.social").parse(AboutRellm.markdown)
        val urls = blocks.filterIsInstance<RichBlock.Paragraph>().flatMap { it.inlines }.filterIsInstance<RichInline.Link>().map { it.url }
        val repo = "https://github.com/JonLatane/rellm"
        assertEquals(
            listOf(
                "https://rellm.org", "https://bullcity.social/docs",
                "$repo/tree/main/backend", "$repo/tree/main/frontends/elm-spa",
                "$repo/tree/main/frontends/ios", "$repo/tree/main/frontends/android", repo,
                "$repo#2-minute-startup-with-homebrew", "$repo#3-minute-startup-on-linux",
            ),
            urls,
        )
    }
}
