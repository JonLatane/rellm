import XCTest

@testable import RellmCore

final class ServerBrandingTests: XCTestCase {
    func testDecodesNameLogoAndColorsAndSkipsUnknownFields() throws {
        let bytes = PB.serverConfiguration(
            primary: 0xFF11_2233, navigation: 0x00FF_EEDD, squareLogo: "logo-id", darkLogo: "dark-id")
        let branding = try ServerBranding.decode(serverConfiguration: bytes)
        XCTAssertEqual(branding.name, "Rellm")
        XCTAssertEqual(branding.shortName, "short")
        XCTAssertEqual(branding.description, "A description")
        XCTAssertEqual(branding.logo.squareMediaId, "logo-id")
        XCTAssertEqual(branding.logo.squareMediaIdDark, "dark-id")
        XCTAssertEqual(branding.primary.hex, "#112233")  // the alpha byte is ignored
        XCTAssertEqual(branding.navigation.hex, "#ffeedd")
        XCTAssertTrue(branding.tabs.tabs.isEmpty)
    }

    func testReadsWhetherTheServerStreamsItsVideos() throws {
        XCTAssertEqual(try ServerBranding.decode(serverConfiguration: PB.bytes(24, PB.uint(22, 1))).streamsVideo, true)
        // Off is the proto's zero value: not sent.
        XCTAssertEqual(try ServerBranding.decode(serverConfiguration: PB.bytes(24, PB.uint(1, 1))).streamsVideo, false)
        XCTAssertNil(try ServerBranding.decode(serverConfiguration: []).streamsVideo)
    }

    func testReadsTheEventsCalendarsDefaultView() throws {
        func span(_ mode: UInt64?) throws -> CalendarSpan? {
            let settings = mode.map { PB.uint(8, $0) } ?? PB.uint(9, 1)
            return try ServerBranding.decode(serverConfiguration: PB.bytes(23, settings)).calendarSpan
        }
        XCTAssertEqual(try span(1), .month)
        XCTAssertEqual(try span(3), .day)
        // WEEK is the proto's zero value, so a server that chose it sends no field at all.
        XCTAssertEqual(try span(nil), .week)
        // A server that sent no event settings hasn't said.
        XCTAssertNil(try ServerBranding.decode(serverConfiguration: []).calendarSpan)
    }

    func testReadsTheEventsFilterDefaultAndLookbackAndThePostsDefaultSort() throws {
        // Unset: nothing said.
        let none = try ServerBranding.decode(serverConfiguration: [])
        XCTAssertNil(none.showStartedOrLongEventsByDefault)
        XCTAssertNil(none.calendarLookbackDays)
        XCTAssertNil(none.defaultPostsSort)
        // Event settings with neither field: the flag's proto3 default is false (the filter starts on).
        let plain = try ServerBranding.decode(serverConfiguration: PB.bytes(23, PB.uint(8, 1)))
        XCTAssertEqual(plain.showStartedOrLongEventsByDefault, false)
        XCTAssertNil(plain.calendarLookbackDays)
        let set = try ServerBranding.decode(serverConfiguration: PB.bytes(23, PB.uint(7, 30) + PB.uint(9, 1)))
        XCTAssertEqual(set.showStartedOrLongEventsByDefault, true)
        XCTAssertEqual(set.calendarLookbackDays, 30)
        XCTAssertEqual(try ServerBranding.decode(serverConfiguration: PB.bytes(22, PB.uint(7, 2))).defaultPostsSort, .following)
        XCTAssertEqual(try ServerBranding.decode(serverConfiguration: PB.bytes(22, PB.uint(7, 1))).defaultPostsSort, .popular)
        // RECENT is the zero value: a block with no `default_sort` still says "recent".
        XCTAssertEqual(try ServerBranding.decode(serverConfiguration: PB.bytes(22, PB.uint(1, 1))).defaultPostsSort, .recent)
    }

    func testUnsetColorsFallBackToTheServersDefaults() throws {
        let branding = try ServerBranding.decode(serverConfiguration: PB.serverConfiguration())
        XCTAssertNil(branding.primaryColor)
        XCTAssertEqual(branding.primary.hex, "#424242")
        XCTAssertEqual(branding.navigation.hex, "#ffffff")
    }

    func testEmptyConfigurationDecodes() throws {
        let branding = try ServerBranding.decode(serverConfiguration: [])
        XCTAssertEqual(branding, .fallback)
        XCTAssertEqual(branding.displayName(fallback: "My App"), "My App")
    }

    func testDisplayNamePrefersNameThenShortName() {
        var branding = ServerBranding()
        branding.shortName = " Short "
        XCTAssertEqual(branding.displayName(fallback: "App"), "Short")
        branding.name = "Full Name"
        XCTAssertEqual(branding.displayName(fallback: "App"), "Full Name")
        branding.name = "   "
        branding.shortName = ""
        XCTAssertEqual(branding.displayName(fallback: "App"), "App")
    }

    func testShortDisplayNamePrefersShortNameThenNameThenFallback() {
        var branding = ServerBranding()
        XCTAssertEqual(branding.shortDisplayName(fallback: "App"), "App")
        branding.name = "Full Name"
        XCTAssertEqual(branding.shortDisplayName(fallback: "App"), "Full Name")
        branding.shortName = " Short "
        XCTAssertEqual(branding.shortDisplayName(fallback: "App"), "Short")
        branding.shortName = "  "
        XCTAssertEqual(branding.shortDisplayName(fallback: "App"), "Full Name")
    }

    func testLogoChoosesByAppearanceAndFallsBackToTheOther() {
        var branding = ServerBranding()
        branding.logo.squareMediaId = "light"
        XCTAssertEqual(branding.squareLogoMediaId(dark: false), "light")
        XCTAssertEqual(branding.squareLogoMediaId(dark: true), "light")
        branding.logo.squareMediaIdDark = "dark"
        XCTAssertEqual(branding.squareLogoMediaId(dark: true), "dark")
        branding.logo.squareMediaId = ""
        XCTAssertEqual(branding.squareLogoMediaId(dark: false), "dark")
    }

    func testDefaultTabsWhenServerCustomizesNothing() {
        let tabs = NavigationTabs()
        XCTAssertEqual(tabs.effectiveTabs.map(\.webPath), ["/events", "/posts", "/people", "/about"])
        XCTAssertEqual(tabs.effectiveTabs.map(\.resolvedTitle), ["Events", "Posts", "People", "About"])
    }

    func testDecodesCustomTabs() throws {
        let bytes = PB.serverConfiguration(tabs: [
            PB.tab(page: 10, emoji: "🎪", title: "Gigs", path: "gigs"),
            PB.tab(postId: "abc123", iconMediaId: "icon-1", path: "weddings-and-more"),
            PB.tab(profile: true, path: "jon"),
            PB.tab(page: 16, path: ""),
            PB.tab(page: 99, path: "from-the-future"),  // a page this app doesn't know: dropped
            PB.tab(page: 0, path: ""),  // Home: the app always shows it first anyway
            PB.tab(postId: "orphan", path: ""),  // nowhere to go
        ])
        let tabs = try ServerBranding.decode(serverConfiguration: bytes).tabs.effectiveTabs
        XCTAssertEqual(tabs.map(\.webPath), ["/gigs", "/weddings-and-more", "/jon", "/market"])
        XCTAssertEqual(tabs[0].target, .page(.events))
        XCTAssertEqual(tabs[0].emoji, "🎪")
        XCTAssertEqual(tabs[0].resolvedTitle, "Gigs")
        XCTAssertEqual(tabs[1].target, .post("abc123"))
        XCTAssertEqual(tabs[1].iconMediaId, "icon-1")
        XCTAssertEqual(tabs[1].resolvedTitle, "Weddings and more")
        XCTAssertEqual(tabs[2].target, .profile)
        XCTAssertEqual(tabs[3].resolvedTitle, "Market")
        XCTAssertEqual(Set(tabs.map(\.id)).count, tabs.count)
    }

    func testOutOfRangeEnumValuesDropTheTabInsteadOfTrapping() throws {
        // -1 as a protobuf enum is a 10-byte varint (UInt64.max); 2^63 doesn't fit an Int either.
        let bytes = PB.serverConfiguration(tabs: [
            PB.uint(1, UInt64.max) + PB.string(13, "negative"),
            PB.uint(1, UInt64(Int.max) + 1) + PB.string(13, "huge"),
            PB.tab(page: 11, path: "posts"),
        ])
        let tabs = try ServerBranding.decode(serverConfiguration: bytes).tabs.effectiveTabs
        XCTAssertEqual(tabs.map(\.webPath), ["/posts"])
    }

    func testTruncatedConfigurationThrows() {
        let bytes = PB.serverConfiguration(primary: 0xFF11_2233)
        XCTAssertThrowsError(try ServerBranding.decode(serverConfiguration: Array(bytes.prefix(12))))
    }

    func testCodableRoundTrip() throws {
        let bytes = PB.serverConfiguration(
            primary: 0x112233, navigation: 0xFFFFFF, squareLogo: "a",
            tabs: [PB.tab(page: 11, path: "posts"), PB.tab(postId: "p", path: "x")])
        let branding = try ServerBranding.decode(serverConfiguration: bytes)
        let data = try JSONEncoder().encode(branding)
        XCTAssertEqual(try JSONDecoder().decode(ServerBranding.self, from: data), branding)
    }
}

final class FederationDefaultsTests: XCTestCase {
    func testDecodesAllThreeLists() throws {
        let info = PB.federationInfo(
            servers: [("Jonline.io", true, true), ("oakcity.social", true, false), ("quiet.example", false, false)],
            mastodon: [("mastodon.social", true, false)],
            bluesky: [("public.api.bsky.app", false, true, "https://example.com/logo.png"), ("bad.example", true, false, "http://insecure/logo.png")])
        let defaults = try ServerBranding.decode(serverConfiguration: PB.serverConfiguration(federation: info)).federation
        XCTAssertEqual(defaults.servers.map(\.host), ["jonline.io", "oakcity.social", "quiet.example"])
        XCTAssertEqual(defaults.servers.map(\.pinned), [true, false, false])
        XCTAssertEqual(defaults.servers.map(\.added), [true, true, false])
        XCTAssertEqual(defaults.mastodon.map(\.host), ["mastodon.social"])
        XCTAssertEqual(defaults.bluesky.map(\.host), ["public.api.bsky.app", "bad.example"])
        XCTAssertEqual(defaults.bluesky[0].logoURL, "https://example.com/logo.png")
        XCTAssertNil(defaults.bluesky[1].logoURL, "only https logos are kept")
    }

    func testDropsHostsThatAreNotHostsAndRepeats() throws {
        let info = PB.federationInfo(servers: [("", true, true), ("a b", true, true), ("ok.example", true, false), ("OK.example", false, true)])
        let defaults = try FederationDefaults.decode(federationInfo: info)
        XCTAssertEqual(defaults.servers.map(\.host), ["ok.example"])
    }

    func testMalformedFederationBlockDoesNotCostTheBranding() throws {
        let bytes = PB.serverConfiguration(name: "Kept", federation: [0x0A, 0x05, 0x01])  // a truncated message
        let branding = try ServerBranding.decode(serverConfiguration: bytes)
        XCTAssertEqual(branding.name, "Kept")
        XCTAssertTrue(branding.federation.isEmpty)
    }

    func testApplyAddsRecommendedServersOnce() {
        let defaults = FederationDefaults(
            servers: [.init(host: "pinned.example", configured: false, pinned: true), .init(host: "quiet.example", configured: true), .init(host: "main.example", configured: true, pinned: true), .init(host: "no.example")],
            mastodon: [.init(host: "mastodon.social", configured: true), .init(host: "pinned.social", pinned: true)],
            bluesky: [.init(host: "first.example", configured: true), .init(host: "pinned.example", pinned: true)])
        var book = AccountBook()
        XCTAssertTrue(book.apply(defaults, main: "main.example"))
        XCTAssertEqual(book.extraServers, ["pinned.example", "quiet.example"], "the main server and unrecommended ones aren't added")
        XCTAssertFalse(book.isPaused(FeedSource(kind: .rellm, host: "pinned.example")))
        XCTAssertTrue(book.isPaused(FeedSource(kind: .rellm, host: "quiet.example")), "configured but not pinned: added, not shown")
        XCTAssertEqual(book.browsedMastodon, ["mastodon.social", "pinned.social"])
        XCTAssertTrue(book.isPaused(FeedSource(kind: .mastodon, host: "mastodon.social")), "configured but not pinned: added, not shown")
        XCTAssertFalse(book.isPaused(FeedSource(kind: .mastodon, host: "pinned.social")))
        XCTAssertEqual(book.browsedBluesky, "pinned.example", "the pinned AppView wins")

        // The reader removes one; the next launch must not bring it back.
        book.extraServers.removeAll { $0 == "pinned.example" }
        XCTAssertFalse(book.apply(defaults, main: "main.example"))
        XCTAssertEqual(book.extraServers, ["quiet.example"])

        // A newly recommended server does arrive.
        var more = defaults
        more.servers.append(.init(host: "new.example", pinned: true))
        XCTAssertTrue(book.apply(more, main: "main.example"))
        XCTAssertEqual(book.extraServers, ["quiet.example", "new.example"])
    }

    func testARecommendationDoesNotSwitchOffAServerTheReaderAlreadyAdded() {
        var book = AccountBook()
        book.extraServers = ["quiet.example"]
        book.apply(FederationDefaults(servers: [.init(host: "quiet.example", configured: true)]), main: "main.example")
        XCTAssertFalse(book.isPaused(FeedSource(kind: .rellm, host: "quiet.example")), "the reader's own server keeps its state")
        XCTAssertEqual(book.extraServers, ["quiet.example"])
    }

    func testARecommendationDoesNotSwitchOffAMastodonInstanceTheReaderAlreadyBrowses() {
        var book = AccountBook()
        book.browsedMastodon = ["mastodon.social"]
        book.apply(FederationDefaults(mastodon: [.init(host: "mastodon.social", configured: true)]), main: "main.example")
        XCTAssertFalse(book.isPaused(FeedSource(kind: .mastodon, host: "mastodon.social")), "the reader's own instance keeps its state")
        XCTAssertEqual(book.browsedMastodon, ["mastodon.social"])
    }

    func testAMastodonInstanceTheReaderIsSignedInToIsNotAlsoBrowsed() {
        var book = AccountBook()
        book.mastodon = [MastodonAccount(instanceHost: "mastodon.social", accountId: "1", username: "me", accessToken: "t", clientId: "c")]
        book.apply(FederationDefaults(mastodon: [.init(host: "mastodon.social", configured: true)]), main: "main.example")
        XCTAssertTrue(book.browsedMastodon.isEmpty)
    }

    func testFeedSourcesFollowTheBook() {
        var book = AccountBook()
        book.extraServers = ["a.example", "paused.example"]
        book.browsedMastodon = ["mastodon.social", "off.example"]
        book.browsedBluesky = "public.api.bsky.app"
        book.setPaused(true, FeedSource(kind: .rellm, host: "paused.example"))
        book.setPaused(true, FeedSource(kind: .mastodon, host: "off.example"))
        let recent = FeedLoader.sources(book: book, mainHost: "main.example", mode: .recent).map(\.id)
        XCTAssertEqual(recent, ["rellm:main.example", "rellm:a.example", "mastodon:mastodon.social", "bluesky:bsky.app"])
        // Following has no anonymous timeline.
        XCTAssertEqual(FeedLoader.sources(book: book, mainHost: "main.example", mode: .following).map(\.id), [])
        book.setPaused(true, .bluesky)
        XCTAssertFalse(FeedLoader.sources(book: book, mainHost: "main.example", mode: .popular).contains(.bluesky))
    }

    func testBooksSavedBeforeTheseFieldsStillLoad() throws {
        let old = #"{"version":1,"extraServers":["a.example"],"rellm":[],"mastodon":[],"bluesky":[]}"#
        let book = try JSONDecoder().decode(AccountBook.self, from: Data(old.utf8))
        XCTAssertEqual(book.extraServers, ["a.example"])
        XCTAssertTrue(book.pausedSources.isEmpty)
        // And the new fields survive a round trip.
        var next = book
        next.browsedBluesky = "x.example"
        next.importedDefaults = ["server:a.example"]
        XCTAssertEqual(try JSONDecoder().decode(AccountBook.self, from: JSONEncoder().encode(next)), next)
    }
}

final class HomeConfigTests: XCTestCase {
    private func home(_ bytes: [UInt8]) throws -> HomeConfig? {
        try ServerBranding.decode(serverConfiguration: PB.serverConfiguration(home: bytes)).tabs.home
    }

    func testUnsetMeansDefaultFeedWithStrip() throws {
        XCTAssertNil(try ServerBranding.decode(serverConfiguration: PB.serverConfiguration()).tabs.home)
        let home = try XCTUnwrap(try home([]))
        XCTAssertEqual(home.target, .feed)
        XCTAssertTrue(home.showsEventsStrip)
        XCTAssertEqual(home.stripCalendarSpan, .week)
        XCTAssertFalse(home.stripAsRow)
    }

    func testTargetsAndStripRules() throws {
        XCTAssertEqual(try home(PB.homePage(tab: 10))?.target, .events)
        XCTAssertEqual(try home(PB.homePage(tab: 11))?.target, .posts)
        XCTAssertEqual(try home(PB.homePage(tab: 12))?.target, .feed, "People and About aren't valid home targets")
        XCTAssertFalse(try XCTUnwrap(home(PB.homePage(tab: 10, strip: true))).showsEventsStrip, "Events already is the strip's content")
        let post = try XCTUnwrap(try home(PB.homePage(postId: "p1")))
        XCTAssertEqual(post.target, .post("p1"))
        XCTAssertFalse(post.showsEventsStrip)
        XCTAssertFalse(post.searchable, "a single post has nothing to search")
        XCTAssertTrue(try XCTUnwrap(home(PB.homePage(postId: "p1", strip: true))).showsEventsStrip)
        XCTAssertTrue(try XCTUnwrap(home(PB.homePage(postId: "p1", strip: true))).searchable, "the strip over it can be searched")
        XCTAssertTrue(try XCTUnwrap(home(PB.homePage(tab: 11))).searchable)
    }

    func testPinnedPostsAndStripLook() throws {
        let home = try XCTUnwrap(try home(PB.homePage(pinned: ["a", "", "b"], row: true, span: 1)))
        XCTAssertEqual(home.pinnedPostIds, ["a", "b"])
        XCTAssertTrue(home.stripAsRow)
        XCTAssertEqual(home.stripCalendarSpan, .month)
        XCTAssertEqual(try XCTUnwrap(self.home(PB.homePage(span: 3))).stripCalendarSpan, .day)
        XCTAssertEqual(try XCTUnwrap(self.home(PB.homePage(span: 99))).stripCalendarSpan, .week, "an unknown mode falls back to the week")
    }

    func testMalformedHomeKeepsTheTabs() throws {
        let tab = PB.tab(page: 11, path: "posts")
        var bytes = PB.serverConfiguration(tabs: [tab], home: [0x0A, 0x09, 0x01])
        bytes += []
        let branding = try ServerBranding.decode(serverConfiguration: bytes)
        XCTAssertEqual(branding.tabs.tabs.count, 1)
        XCTAssertNil(branding.tabs.home)
    }

    func testInfoGlyphEmojiIconsUseTheAppleInfoSymbol() {
        func tab(_ emoji: String?) -> NavigationTab { NavigationTab(target: .page(.about), path: "about", emoji: emoji) }
        for glyph in ["i", " i ", "I", "\u{2139}", "\u{2139}\u{FE0F}", "\u{24D8}"] {
            XCTAssertEqual(tab(glyph).emojiSymbol, "info.circle", "\(glyph.unicodeScalars.map(\.value))")
        }
        // Anything else is drawn as itself (or, with no emoji, by its page's symbol).
        // (Accented letters -- precomposed or with a combining accent -- are not the plain "i".)
        for other in ["\u{1F4C5}", "info", "ii", "", "\u{ED}", "i\u{301}", nil] as [String?] { XCTAssertNil(tab(other).emojiSymbol) }
        XCTAssertEqual(tab(nil).systemImage, "info.circle")
    }
}
