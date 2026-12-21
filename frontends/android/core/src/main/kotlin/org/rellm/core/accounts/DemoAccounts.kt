package org.rellm.core.accounts

import kotlinx.serialization.json.Json

/**
 * Made-up accounts for the Play Store images job (`frontends/android/scripts/store`, `AppModel.demo`): a Rellm account on the app's own server
 * and on another, a Mastodon account and a Bluesky one, so the Accounts panel can be photographed with something in it. The job runs against
 * live servers with no real account to sign in to (and none should be created there). The iOS app's `DemoAccounts` is the twin of this.
 *
 * Nothing here is real or reaches a server: the accounts hold no credentials (the placeholders are never sent -- an [AccountService] made with
 * `isDemo` answers every token request with "no session" without marking anyone signed out), the book lives in an [InMemorySecretStore] (never
 * the Keystore, so a device's real accounts are untouched), and the app labels the Accounts panel "Demo accounts" while it is on. Names are
 * plainly fictional.
 */
object DemoAccounts {
    /** The placeholder every demo credential holds. */
    const val PLACEHOLDER = "demo-not-a-real-credential"

    /** Servers a demo book adds beside the app's own, in order: the first two that aren't the app's own server. */
    val otherServers = listOf("rellm.org", "bullcity.social", "oakcity.social", "jonline.io")

    fun book(mainHost: String): AccountBook {
        val others = otherServers.filter { it != mainHost }.take(2)
        val rellm = buildList {
            add(RellmAccount(host = mainHost, userId = "demo-1", username = "demo-dana", displayName = "Demo Dana", refreshToken = PLACEHOLDER))
            others.firstOrNull()?.let { add(RellmAccount(host = it, userId = "demo-2", username = "demo-dana", displayName = "Demo Dana", refreshToken = PLACEHOLDER)) }
        }
        return AccountBook(
            extraServers = others,
            rellm = rellm,
            mastodon = listOf(
                MastodonAccount(instanceHost = "mastodon.social", accountId = "demo-3", username = "demo_dana", displayName = "Demo Dana", accessToken = PLACEHOLDER, clientId = PLACEHOLDER),
            ),
            bluesky = listOf(
                BlueskyAccount(did = "did:plc:demodemodemodemodemodemo", handle = "demo-dana.bsky.social", displayName = "Demo Dana", pdsHost = "bsky.social", accessJwt = PLACEHOLDER, refreshJwt = PLACEHOLDER),
            ),
            // The reader "added" the servers (not recommendations), and what the recommendations would add is already counted as taken up.
            autoAddedServers = emptyList(),
            autoAddedMastodon = emptyList(),
            importedDefaults = others.map { "server:$it" } + listOf("mastodon:mastodon.social", "bluesky:bsky.social"),
        )
    }

    /** The book as the account store holds it (`AccountBook`'s own JSON). */
    fun store(mainHost: String): InMemorySecretStore =
        InMemorySecretStore(Json { ignoreUnknownKeys = true; encodeDefaults = true }.encodeToString(AccountBook.serializer(), book(mainHost)))
}
