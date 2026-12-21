import Foundation

/// Made-up accounts for the App Store screenshot job (`Store/`, `-RellmScreenshotDemo`): a Rellm account on the app's own server and on
/// another, a Mastodon account and a Bluesky one, so the Accounts panel can be photographed with something in it. The job runs against
/// live servers with no real account to sign in to (and none should be created there).
///
/// Nothing here is real or reaches a server: the accounts hold no credentials (the placeholder tokens are never sent -- `AccountService`
/// in demo mode answers every token request with "no session" without marking anyone signed out), the book lives in an
/// `InMemorySecretStore` (never the Keychain, so a device's real accounts are untouched), and the app labels the Accounts panel "Demo
/// accounts" while it is on. Names are plainly fictional.
enum DemoAccounts {
    /// The placeholder every demo credential holds.
    static let placeholder = "demo-not-a-real-credential"

    /// Servers a demo book adds beside the app's own, in order: the first two that aren't the app's own server.
    static let otherServers = ["rellm.org", "bullcity.social", "oakcity.social", "jonline.io"]

    static func book(mainHost: String) -> AccountBook {
        var book = AccountBook()
        let others = otherServers.filter { $0 != mainHost }.prefix(2)
        book.extraServers = Array(others)
        // The reader "added" them: not recommendations, so nothing about them reads as automatic.
        book.autoAddedServers = []
        book.rellm = [
            RellmAccount(host: mainHost, userId: "demo-1", username: "demo-dana", displayName: "Demo Dana", refreshToken: placeholder),
        ]
        if let second = others.first {
            book.rellm.append(
                RellmAccount(host: second, userId: "demo-2", username: "demo-dana", displayName: "Demo Dana", refreshToken: placeholder))
        }
        book.mastodon = [
            MastodonAccount(
                instanceHost: "mastodon.social", accountId: "demo-3", username: "demo_dana", displayName: "Demo Dana",
                accessToken: placeholder, clientId: placeholder),
        ]
        book.bluesky = [
            BlueskyAccount(
                did: "did:plc:demodemodemodemodemodemo", handle: "demo-dana.bsky.social", displayName: "Demo Dana",
                pdsHost: "bsky.social", accessJwt: placeholder, refreshJwt: placeholder),
        ]
        // Everything the demo "recommendations" would add is already in the book, so `importedDefaults` never needs to fire.
        book.importedDefaults = book.extraServers.map { "server:\($0)" } + ["mastodon:mastodon.social", "bluesky:bsky.social"]
        return book
    }

    /// The book as the account store holds it (`AccountBook`'s own JSON).
    static func store(mainHost: String) -> InMemorySecretStore {
        InMemorySecretStore(try? JSONEncoder().encode(book(mainHost: mainHost)))
    }
}
