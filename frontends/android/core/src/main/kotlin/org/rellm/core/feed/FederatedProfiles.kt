package org.rellm.core.feed

/**
 * A Rellm person's linked profiles (`User.federated_profiles`) and what a profile page does with them: the web app's `UserProfilePage`
 * federated mode. Anyone can list someone else's account among their own, so a link is only trustworthy when it is mutual -- the linked
 * profile lists the viewed person back ([FederatedProfiles.reciprocated]). The page can read the posts and events of the linked profiles
 * along with the person's own ([FederatedProfiles.isEnabled]), marking the ones that don't link back.
 */
data class FederatedAccountRef(val host: String, val userId: String) {
    /** The key a profile's loaded state is kept under (`userId@host`, as the web app's `federatedKey`). */
    val key: String get() = "$userId@$host"
}

/** What the page knows about one linked profile. */
sealed interface FederatedProfileStatus {
    data object Loading : FederatedProfileStatus
    data class Loaded(val info: FederatedProfileInfo) : FederatedProfileStatus
    data object Failed : FederatedProfileStatus
}

/** A linked profile once its own server has answered: who it is, and who *it* links to. */
data class FederatedProfileInfo(val author: FeedAuthor, val username: String, val realName: String, val federatedProfiles: List<FederatedAccountRef>)

/** One extra Rellm profile a profile page also reads ([FeedAuthorFilter.federated]); `verified` when it links back. */
data class FederatedRellmAuthor(val host: String, val userId: String, val verified: Boolean)

/** The state of a profile's linked profiles: pure, so the rules are tested. */
data class FederatedProfiles(
    /** The person whose profile it is: their server's host and their id on it. */
    val ownHost: String,
    val ownUserId: String,
    /** Their `federated_profiles`, in their order. */
    val accounts: List<FederatedAccountRef> = emptyList(),
    val statuses: Map<String, FederatedProfileStatus> = emptyMap(),
    /** The reader's own choice for "Include events and posts from federated profiles"; none until they touch it. */
    val choice: Boolean? = null,
) {
    fun status(account: FederatedAccountRef): FederatedProfileStatus? = statuses[account.key]

    /** Whether `info` (read from its own server) lists the viewed person back. */
    fun reciprocated(info: FederatedProfileInfo): Boolean = info.federatedProfiles.any { sameHost(it.host, ownHost) && it.userId == ownUserId }

    /** Whether the linked profile has loaded and links back. (Not yet loaded, or failed: no answer either way.) */
    fun isVerified(account: FederatedAccountRef): Boolean? = (status(account) as? FederatedProfileStatus.Loaded)?.let { reciprocated(it.info) }

    /**
     * Whether the linked profiles' posts and events are included: the reader's choice if they made one, else on only once every linked
     * profile has settled (none still loading) and none of the loaded ones fails to link back -- so it turns itself on after the checks
     * finish, and stays off (opt-in) as soon as one profile doesn't link back. A profile that couldn't be read can't be shown at all, so it
     * counts neither way. With nothing linked there is nothing to include.
     */
    val isEnabled: Boolean
        get() {
            choice?.let { return it }
            if (accounts.isEmpty()) return false
            val known = accounts.mapNotNull(::status)
            if (known.size != accounts.size) return false
            return known.all { status ->
                when (status) {
                    FederatedProfileStatus.Loading -> false
                    is FederatedProfileStatus.Loaded -> reciprocated(status.info)
                    FederatedProfileStatus.Failed -> true
                }
            }
        }

    /** The linked profiles the feeds also read while [isEnabled]: the loaded ones (an unloaded one can't be checked, so it waits). */
    val authors: List<FederatedRellmAuthor>
        get() {
            if (!isEnabled) return emptyList()
            return accounts.mapNotNull { account ->
                val loaded = status(account) as? FederatedProfileStatus.Loaded ?: return@mapNotNull null
                FederatedRellmAuthor(account.host, account.userId, reciprocated(loaded.info))
            }
        }

    /** Whether any linked profile that has loaded does not link back (what the page warns about). */
    val hasUnverified: Boolean get() = accounts.any { isVerified(it) == false }

    companion object {
        fun sameHost(a: String, b: String) = a.equals(b, ignoreCase = true)
    }
}
