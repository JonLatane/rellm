package org.rellm.core.accounts

import kotlinx.serialization.Serializable
import org.rellm.core.feed.FeedSource
import org.rellm.core.feed.SourceKind
import org.rellm.core.FederationDefaults
import org.rellm.core.ServerEndpoint

/** A signed-in Rellm account on one server. The refresh token is the secret; short-lived access tokens are minted from it. */
@Serializable
data class RellmAccount(
    val host: String,
    val userId: String,
    val username: String,
    val displayName: String? = null,
    val avatarMediaId: String? = null,
    val refreshToken: String,
    val accessToken: String? = null,
    /** When the access token stops working, in epoch milliseconds. */
    val accessTokenExpiresAt: Long? = null,
    val enabled: Boolean = true,
    /** The refresh token is gone or expired (only `AccessToken` failing `not_authorized` says so): ask for the password again. */
    val needsPassword: Boolean = false,
) {
    val id: String get() = idOf(host, userId)
    val shownName: String get() = displayName?.takeIf { it.isNotEmpty() } ?: username

    /** The account's profile picture, as the small rendition every account row and the Accounts button draw. */
    val avatarUrl: String? get() = avatarMediaId?.let { org.rellm.core.ServerEndpoint(host)?.mediaUrl(it, "small") }

    companion object {
        fun idOf(host: String, userId: String) = "rellm:$host:$userId"
    }
}

@Serializable
data class MastodonAccount(
    val instanceHost: String,
    val accountId: String? = null,
    val username: String,
    val displayName: String? = null,
    val avatarUrl: String? = null,
    val accessToken: String,
    val refreshToken: String? = null,
    val clientId: String,
    val clientSecret: String? = null,
    val enabled: Boolean = true,
    val needsReauth: Boolean = false,
    /** When the tokens were last issued ([AccountService.keepSessionsAlive]), in epoch milliseconds; null in an older book. */
    val refreshedAt: Long? = null,
) {
    val id: String get() = "mastodon:$instanceHost:${username.lowercase()}"
    val handle: String get() = "@$username@$instanceHost"
}

@Serializable
data class BlueskyAccount(
    val did: String,
    val handle: String,
    val displayName: String? = null,
    val avatarUrl: String? = null,
    val pdsHost: String,
    val accessJwt: String,
    val refreshJwt: String,
    val enabled: Boolean = true,
    val needsReauth: Boolean = false,
    /** When the session was last issued ([AccountService.keepSessionsAlive]), in epoch milliseconds; null in an older book. */
    val refreshedAt: Long? = null,
) {
    val id: String get() = "bluesky:$did"
}

/** Everything the reader has connected, kept in secure storage: accounts on every network, servers they added, and their switches. */
@Serializable
data class AccountBook(
    val version: Int = 1,
    /** Rellm servers added besides the app's own. */
    val extraServers: List<String> = emptyList(),
    val rellm: List<RellmAccount> = emptyList(),
    val mastodon: List<MastodonAccount> = emptyList(),
    val bluesky: List<BlueskyAccount> = emptyList(),
    /** Mastodon instances read without an account (the admin's recommendations, or added by hand). */
    val browsedMastodon: List<String> = emptyList(),
    /** The Bluesky AppView read without an account. */
    val browsedBluesky: String? = null,
    /** Sources switched off in the Accounts panel (ids of [FeedSource]). */
    val pausedSources: List<String> = emptyList(),
    /** Federation recommendations already applied once, so a server or instance the reader removed stays removed. */
    val importedDefaults: List<String> = emptyList(),
    val serverOrder: List<String> = emptyList(),
    val accountOrder: List<String> = emptyList(),
    /**
     * Of [extraServers], the ones the server's recommendations added ([applying]) rather than the reader: they are no approval to contact a
     * private address ([approvedRellmServers]) until the reader signs in to them. Null in a book saved before this was recorded: see [autoAdded].
     */
    val autoAddedServers: List<String>? = null,
    /**
     * Of [browsedMastodon], the ones the server's recommendations added rather than the reader: no approval to contact a private address
     * ([approvedNetworkHosts]) until the reader adds one themself or signs in there. Null in a book saved before this was recorded: see
     * [autoAddedInstances].
     */
    val autoAddedMastodon: List<String>? = null,
) {
    /**
     * [autoAddedServers], or for a book saved before they were recorded (which can't tell the servers the reader added from those the
     * recommendations did) the ones that were ever recommended: kept, but no approval to contact a private address until the reader signs in.
     */
    val autoAdded: List<String> get() = autoAddedServers ?: extraServers.filter { "server:$it" in importedDefaults }

    /**
     * The Rellm servers the reader has approved contacting even at a private address (`DestinationPolicy`): the app's own, and those they added or
     * signed in to that are switched on -- not one the server's recommendations added, however it is pinned.
     */
    fun approvedRellmServers(main: String): List<String> {
        val auto = autoAdded
        return rellmServers(main).filter { host ->
            when {
                host == main -> true
                isPaused(FeedSource(SourceKind.RELLM, host)) -> false
                else -> host !in auto || rellm.any { it.host == host && !it.needsPassword }
            }
        }
    }

    /** [autoAddedMastodon], or for an older book (as for servers) every browsed instance a recommendation ever added. */
    val autoAddedInstances: List<String> get() = autoAddedMastodon ?: browsedMastodon.filter { "mastodon:$it" in importedDefaults }

    /**
     * The other hosts the reader configured themselves, which may be on their network (`DestinationTrust.setNetworkHosts`): their Mastodon accounts'
     * instances and the instances they added to read, and their Bluesky accounts' PDS -- not an instance only the server's recommendations added.
     */
    val approvedNetworkHosts: List<String>
        get() {
            val auto = autoAddedInstances
            return mastodon.map { it.instanceHost } + browsedMastodon.filter { it !in auto } + bluesky.map { it.pdsHost }
        }

    /**
     * The Mastodon instances whose logo (`/api/v2/instance`) the app may ask for: those of the reader's accounts, and the ones they read anonymously
     * that are switched on or that they added themselves -- not a recommendation they have never switched on, which gets no request at all.
     */
    val mastodonLogoHosts: List<String>
        get() {
            val auto = autoAddedInstances
            return (mastodon.map { it.instanceHost } + browsedMastodon.filter { it !in auto || !isPaused(FeedSource(SourceKind.MASTODON, it)) }).distinct()
        }

    /** The reader adding a Mastodon instance to read: approval, even for one a recommendation had added before; switched on, even if they paused it. */
    fun withMastodonBrowsed(host: String): AccountBook {
        val already = host in browsedMastodon || enabledMastodon.any { it.instanceHost == host }
        return (if (already) this else copy(browsedMastodon = browsedMastodon + host))
            .copy(autoAddedMastodon = autoAddedInstances - host).withPaused(false, FeedSource(SourceKind.MASTODON, host))
    }

    /** Stops reading an instance anonymously (and forgets that it was recommended). */
    fun withMastodonBrowsingStopped(host: String): AccountBook =
        copy(browsedMastodon = browsedMastodon - host, autoAddedMastodon = autoAddedInstances - host).withPaused(false, FeedSource(SourceKind.MASTODON, host))

    /** The reader adding [host] themself: that is approval, even for one a recommendation had added before. */
    fun withServerAdded(host: String): AccountBook =
        copy(extraServers = if (host in extraServers) extraServers else extraServers + host, autoAddedServers = autoAdded - host)

    /** Lists a server a login or sign-up just reached, without approving it: a recommended one keeps its mark (approved only while signed in there). */
    fun withServerRemembered(host: String): AccountBook = if (host in extraServers) this else copy(extraServers = extraServers + host)

    /** Forgets an added server (and that it was recommended); it shows again if it is ever re-added. */
    fun withServerRemoved(host: String): AccountBook =
        copy(extraServers = extraServers - host, autoAddedServers = autoAdded - host).withPaused(false, FeedSource(SourceKind.RELLM, host))

    /** Changes whenever what the feeds read changes (a switch, an account, a server). */
    val feedContext: List<String>
        get() = buildList {
            extraServers.forEach { add("server:$it") }
            // What is approved changes what may be read (a recommended private server the reader then adds), so it reloads too.
            autoAdded.forEach { add("recommended:$it") }
            autoAddedInstances.forEach { add("recommended:mastodon:$it") }
            browsedMastodon.forEach { add("browse:mastodon:$it") }
            browsedBluesky?.let { add("browse:bluesky:$it") }
            pausedSources.forEach { add("paused:$it") }
            rellm.forEach { add("${it.id}:${it.enabled}:${it.needsPassword}") }
            mastodon.forEach { add("${it.id}:${it.enabled}:${it.needsReauth}") }
            bluesky.forEach { add("${it.id}:${it.enabled}:${it.needsReauth}") }
        }

    /**
     * The part of [feedContext] that decides how one source is read, and as whom. A feed that merges several sources compares these
     * source by source, so that switching accounts on one server reloads that server's items only. (Sorted, so reordering the
     * accounts isn't a change.)
     */
    fun context(source: FeedSource): List<String> = buildList {
        if (isPaused(source)) add("paused")
        when (source.kind) {
            SourceKind.RELLM -> {
                if (source.host in extraServers) add("server")
                if (source.host in autoAdded) add("recommended")
                addAll(rellm.filter { it.host == source.host }.map { "${it.id}:${it.enabled}:${it.needsPassword}" }.sorted())
            }
            SourceKind.MASTODON -> {
                if (source.host in autoAddedInstances) add("recommended")
                if (source.host in browsedMastodon) add("browse")
                addAll(mastodon.filter { it.instanceHost == source.host }.map { "${it.id}:${it.enabled}:${it.needsReauth}" }.sorted())
            }
            SourceKind.BLUESKY -> {
                browsedBluesky?.let { add("browse:$it") }
                addAll(bluesky.map { "${it.id}:${it.enabled}:${it.needsReauth}" }.sorted())
            }
        }
    }

    /** [context] of each of [sources]. */
    fun contexts(sources: List<FeedSource>): Map<FeedSource, List<String>> = sources.associateWith { context(it) }

    val isEmpty: Boolean get() = rellm.isEmpty() && mastodon.isEmpty() && bluesky.isEmpty()

    fun rellmAccounts(host: String) = rellm.filter { it.host == host }

    /** The account to act as on a server: the first that is switched on and still signed in. */
    fun activeRellmAccount(host: String): RellmAccount? = rellm.firstOrNull { it.host == host && it.enabled && !it.needsPassword }

    /**
     * The reader's own signed-in, enabled account when [userId] on [host] is them -- known from the book alone, so "this is my profile" never
     * waits on (or depends on) a read from the server. (Hosts compare case-insensitively.)
     */
    fun ownRellmAccount(host: String, userId: String): RellmAccount? =
        rellm.firstOrNull { it.userId == userId && it.host.equals(host, ignoreCase = true) && it.enabled && !it.needsPassword }

    /**
     * Brings a Rellm account's stored name and picture up to date with what the server says now (the profile editor saved a new one): the Accounts
     * button and panel draw the account from this record, which is otherwise written only at sign-in. A cleared name or a removed picture is stored as
     * absent, never as an empty string. Null when nothing changed (or there is no such account).
     */
    fun withRellmIdentity(accountId: String, username: String, displayName: String?, avatarMediaId: String?): AccountBook? {
        val current = rellm.firstOrNull { it.id == accountId } ?: return null
        val name = displayName?.ifEmpty { null }
        val avatar = avatarMediaId?.ifEmpty { null }
        if (current.username == username && current.displayName == name && current.avatarMediaId == avatar) return null
        return copy(rellm = rellm.map { if (it.id == accountId) it.copy(username = username, displayName = name, avatarMediaId = avatar) else it })
    }

    val enabledMastodon: List<MastodonAccount> get() = mastodon.filter { it.enabled && !it.needsReauth }
    val enabledBluesky: List<BlueskyAccount> get() = bluesky.filter { it.enabled && !it.needsReauth }

    /** The Rellm servers the app reads: its own first, then the ones added. */
    fun rellmServers(main: String): List<String> = (listOf(main) + extraServers).distinct()

    fun isPaused(source: FeedSource) = source.id in pausedSources

    fun withPaused(paused: Boolean, source: FeedSource): AccountBook =
        copy(pausedSources = pausedSources.filter { it != source.id } + if (paused) listOf(source.id) else emptyList())

    fun sourceOfAccount(id: String): FeedSource? {
        rellm.firstOrNull { it.id == id }?.let { return FeedSource(SourceKind.RELLM, it.host) }
        mastodon.firstOrNull { it.id == id }?.let { return FeedSource(SourceKind.MASTODON, it.instanceHost) }
        if (bluesky.any { it.id == id }) return FeedSource.BLUESKY
        return null
    }

    /**
     * Switches an account on or off. Turning one on also shows its server and switches off the server's other accounts (one account per
     * Rellm server or Mastodon instance is on at a time, as in the web app); a Bluesky account is also a server -- every Bluesky source reads
     * the same network, so one is on at a time (as in the web app): enabling one turns the others (and the bsky.app server) off.
     */
    fun withEnabled(enabled: Boolean, accountId: String): AccountBook {
        val host = rellm.firstOrNull { it.id == accountId }?.host
        val instance = mastodon.firstOrNull { it.id == accountId }?.instanceHost
        var book = copy(
            rellm = rellm.map {
                if (it.id == accountId) it.copy(enabled = enabled) else if (enabled && it.host == host) it.copy(enabled = false) else it
            },
            mastodon = mastodon.map {
                if (it.id == accountId) it.copy(enabled = enabled) else if (enabled && it.instanceHost == instance) it.copy(enabled = false) else it
            },
        )
        if (bluesky.any { it.id == accountId }) {
            book = book.copy(bluesky = bluesky.map { if (it.id == accountId) it.copy(enabled = enabled) else if (enabled) it.copy(enabled = false) else it })
            if (!enabled && book.enabledBluesky.isEmpty()) book = book.withPaused(true, FeedSource.BLUESKY)
        }
        if (enabled) book.sourceOfAccount(accountId)?.let { book = book.withPaused(false, it) }
        return book
    }

    /**
     * Brings a book saved when several accounts on one server could be on down to one each ([withEnabled]), keeping the one that was being
     * acted as: the first that is on and signed in, else the first that is on.
     */
    fun withOneAccountPerServer(): AccountBook {
        val on = rellm.filter { it.enabled }.sortedBy { it.needsPassword }.distinctBy { it.host }.map { it.id }.toSet()
        val instances = mastodon.filter { it.enabled }.sortedBy { it.needsReauth }.distinctBy { it.instanceHost }.map { it.id }.toSet()
        return copy(
            rellm = rellm.map { if (it.enabled && it.id !in on) it.copy(enabled = false) else it },
            mastodon = mastodon.map { if (it.enabled && it.id !in instances) it.copy(enabled = false) else it },
        )
    }

    /** Whether the bsky.app AppView is the Bluesky source being read: shown, and no Bluesky account is on. */
    val blueskyAppViewOn: Boolean get() = !isPaused(FeedSource.BLUESKY) && enabledBluesky.isEmpty()

    fun withBlueskyAppView(on: Boolean): AccountBook {
        val book = if (on) copy(bluesky = bluesky.map { it.copy(enabled = false) }) else this
        return book.withPaused(!on, FeedSource.BLUESKY)
    }

    /** Switching a server off switches its accounts off too (and on from the accounts' side, [withEnabled]). */
    fun withServerShown(shown: Boolean, source: FeedSource): AccountBook {
        val book = withPaused(!shown, source)
        if (shown) return book
        return book.copy(
            rellm = book.rellm.map { if (source.kind == SourceKind.RELLM && it.host == source.host) it.copy(enabled = false) else it },
            mastodon = book.mastodon.map { if (source.kind == SourceKind.MASTODON && it.instanceHost == source.host) it.copy(enabled = false) else it },
            bluesky = book.bluesky.map { if (source.kind == SourceKind.BLUESKY) it.copy(enabled = false) else it },
        )
    }

    /**
     * Applies the admin's federation recommendations, once per entry: servers added by default are added (paused unless pinned);
     * Mastodon instances and one Bluesky AppView are browsed. Returns the new book (same instance when nothing changed).
     */
    fun applying(defaults: FederationDefaults, main: String): AccountBook {
        var book = this
        fun take(key: String): Boolean {
            if (key in book.importedDefaults) return false
            book = book.copy(importedDefaults = book.importedDefaults + key)
            return true
        }
        for (entry in defaults.servers) {
            if (!entry.added || entry.host == main || !take("server:${entry.host}")) continue
            // A server the reader already added keeps whatever state they gave it: only a new one starts switched off.
            if (entry.host !in book.extraServers) {
                book = book.copy(extraServers = book.extraServers + entry.host, autoAddedServers = book.autoAdded + entry.host)
                if (!entry.pinned) book = book.withPaused(true, FeedSource(SourceKind.RELLM, entry.host))
            }
        }
        for (entry in defaults.mastodon) {
            if (!entry.added || !take("mastodon:${entry.host}")) continue
            // An instance the reader is already signed in to needs no separate entry; one they already browse keeps its state.
            if (entry.host !in book.browsedMastodon && book.mastodon.none { it.instanceHost == entry.host }) {
                book = book.copy(browsedMastodon = book.browsedMastodon + entry.host, autoAddedMastodon = book.autoAddedInstances + entry.host)
                // As the web app does (`enabled = pinned_by_default`): a `configured` instance that isn't `pinned` is added but starts switched
                // off, for the reader to opt into.
                if (!entry.pinned) book = book.withPaused(true, FeedSource(SourceKind.MASTODON, entry.host))
            }
        }
        // One Bluesky source shows at a time: the first pinned AppView, else the first configured one.
        val choice = defaults.bluesky.firstOrNull { it.pinned } ?: defaults.bluesky.firstOrNull { it.added }
        if (choice != null && take("bluesky:${choice.host}") && book.browsedBluesky == null) {
            book = book.copy(browsedBluesky = choice.host)
            if (!choice.pinned) book = book.withPaused(true, FeedSource.BLUESKY)
        }
        return book
    }

    // The Accounts panel's reorderable strips: one row of server chips (the app's own server always first and fixed) and a list of accounts.

    fun serverChips(main: String): List<ServerChip> {
        val present = rellmServers(main).map { ServerChip.Rellm(it) } + browsedMastodon.map { ServerChip.Mastodon(it) } +
            (if (browsedBluesky != null) listOf(ServerChip.Bluesky) else emptyList())
        val byKey = present.associateBy { it.key }
        val seen = HashSet<String>()
        val ordered = mutableListOf<ServerChip>()
        for (key in serverOrder) byKey[key]?.let { if (seen.add(key)) ordered += it }
        for (chip in present) if (seen.add(chip.key)) ordered += chip
        // The app's own server is pinned to the front.
        val index = ordered.indexOf(ServerChip.Rellm(main))
        if (index > 0) ordered.add(0, ordered.removeAt(index))
        return ordered
    }

    fun movingServer(key: String, delta: Int, main: String): AccountBook? {
        val keys = serverChips(main).map { it.key }.toMutableList()
        val index = keys.indexOf(key)
        if (index < 0 || !canMove(index, delta, keys.size, firstFixed = true)) return null
        keys[index] = keys[index + delta].also { keys[index + delta] = keys[index] }
        return copy(serverOrder = keys)
    }

    fun movingServerOnto(key: String, target: String, main: String): AccountBook? {
        val keys = serverChips(main).map { it.key }.toMutableList()
        val from = keys.indexOf(key)
        val to = keys.indexOf(target)
        if (key == target || from <= 0 || to < 0) return null
        keys.removeAt(from)
        keys.add(maxOf(1, to), key)
        return copy(serverOrder = keys)
    }

    val accountRows: List<AccountRow>
        get() {
            val present = rellm.map { AccountRow.Rellm(it.id) } + mastodon.map { AccountRow.Mastodon(it.id) } + bluesky.map { AccountRow.Bluesky(it.id) }
            val byKey = present.associateBy { it.key }
            val seen = HashSet<String>()
            val ordered = mutableListOf<AccountRow>()
            for (key in accountOrder) byKey[key]?.let { if (seen.add(key)) ordered += it }
            for (row in present) if (seen.add(row.key)) ordered += row
            return ordered
        }

    /** The accounts shown as avatars on the Accounts button: switched on and signed in. */
    val menuAccounts: List<AccountRow>
        get() = accountRows.filter { row ->
            when (row) {
                is AccountRow.Rellm -> rellm.firstOrNull { it.id == row.key }?.let { it.enabled && !it.needsPassword } ?: false
                is AccountRow.Mastodon -> mastodon.firstOrNull { it.id == row.key }?.let { it.enabled && !it.needsReauth } ?: false
                is AccountRow.Bluesky -> bluesky.firstOrNull { it.id == row.key }?.let { it.enabled && !it.needsReauth } ?: false
            }
        }

    fun movingAccount(key: String, delta: Int): AccountBook? {
        val keys = accountRows.map { it.key }.toMutableList()
        val index = keys.indexOf(key)
        if (index < 0 || !canMove(index, delta, keys.size, firstFixed = false)) return null
        keys[index] = keys[index + delta].also { keys[index + delta] = keys[index] }
        return copy(accountOrder = keys)
    }

    fun movingAccountOnto(key: String, target: String): AccountBook? {
        val keys = accountRows.map { it.key }.toMutableList()
        val from = keys.indexOf(key)
        val to = keys.indexOf(target)
        if (key == target || from < 0 || to < 0) return null
        keys.removeAt(from)
        keys.add(to, key)
        return copy(accountOrder = keys)
    }

    companion object {
        fun canMove(index: Int, delta: Int, count: Int, firstFixed: Boolean): Boolean {
            val lowest = if (firstFixed) 1 else 0
            if (index < lowest) return false
            val target = index + delta
            return target in lowest until count
        }
    }
}

sealed interface ServerChip {
    val key: String

    data class Rellm(val host: String) : ServerChip { override val key get() = "rellm:$host" }
    data class Mastodon(val host: String) : ServerChip { override val key get() = "mastodon:$host" }
    data object Bluesky : ServerChip { override val key get() = "bluesky" }
}

sealed interface AccountRow {
    val key: String

    data class Rellm(override val key: String) : AccountRow
    data class Mastodon(override val key: String) : AccountRow
    data class Bluesky(override val key: String) : AccountRow
}

/** Where the account book lives. The app's is Android Keystore-backed; tests use [InMemorySecretStore]. */
interface SecretStore {
    fun read(): String?
    fun write(value: String?)
}

class InMemorySecretStore(private var value: String? = null) : SecretStore {
    @Synchronized override fun read() = value
    @Synchronized override fun write(value: String?) { this.value = value }
}

internal fun hostOf(input: String): String? = ServerEndpoint(input)?.host
