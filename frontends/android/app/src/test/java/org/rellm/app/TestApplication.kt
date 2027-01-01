package org.rellm.app

import coil3.ColorImage
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.test.FakeImageLoaderEngine
import kotlinx.serialization.json.Json
import org.rellm.core.accounts.AccountBook
import org.rellm.core.accounts.InMemorySecretStore
import org.rellm.core.accounts.RellmAccount

/** The app as it is, except that its server is a [FakeServer], its accounts are in memory and every picture is a gray square. */
class TestApplication : RellmApplication() {
    val server = FakeServer()

    override fun makeModel(): AppModel {
        val book = AccountBook(rellm = if (signedIn) listOf(RellmAccount(FakeServer.HOST, "reader", "riley", "Riley Reader", refreshToken = "refresh")) else emptyList())
        return AppModel(this, server, InMemorySecretStore(Json.encodeToString(AccountBook.serializer(), book)))
    }

    override fun newImageLoader(context: PlatformContext): ImageLoader =
        ImageLoader.Builder(context).components { add(FakeImageLoaderEngine.Builder().default(ColorImage(0xFF888888.toInt(), width = 300, height = 200)).build()) }.build()

    companion object {
        /** Whether the app starts with an account (set before it starts). */
        var signedIn = true
    }
}
