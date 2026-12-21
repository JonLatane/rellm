import XCTest

@testable import RellmCore

final class TabLinkTests: XCTestCase {
    private let hosts: Set<String> = ["bullcity.social", "rellm.org"]
    private let defaults = NavigationTabs()  // the server didn't customize: Events, Posts, People, About

    private func page(_ page: PredefinedPage, path: String? = nil) -> NavigationTab {
        NavigationTab(target: .page(page), path: path ?? page.defaultPath)
    }

    private func resolve(_ text: String, _ tabs: NavigationTabs? = nil) -> TabLink.Resolution? {
        URL(string: text).flatMap { TabLink.resolve(url: $0, knownHosts: hosts, tabs: tabs ?? defaults) }
    }

    private func dynamicTab(_ text: String) -> NavigationTab? {
        if case .dynamic(let tab)? = resolve(text) { return tab }
        return nil
    }

    func testAPageTheServerHasATabForSelectsIt() {
        XCTAssertEqual(resolve("https://bullcity.social/events"), .existing(page(.events)))
        XCTAssertEqual(resolve("https://bullcity.social/posts/"), .existing(page(.posts)))
    }

    func testALinkThatSelectsSomethingInAPageStaysInTheBrowser() {
        for text in [
            "https://bullcity.social/events?display=calendar&search_text=jam", "https://bullcity.social/posts?search_text=x",
            "https://bullcity.social/people#top", "https://bullcity.social/audio?x=1", "https://bullcity.social/?x=1",
        ] {
            XCTAssertNil(resolve(text), text)
        }
    }

    func testAnotherServersPagesAreNotThisServersTabs() {
        // The app passes only its own server's host: a link to another signed-in server's page isn't one of these tabs.
        XCTAssertNil(TabLink.resolve(url: URL(string: "https://rellm.org/events")!, knownHosts: ["bullcity.social"], tabs: defaults))
        XCTAssertNil(TabLink.resolve(url: URL(string: "https://rellm.org/audio")!, knownHosts: ["bullcity.social"], tabs: defaults))
    }

    func testAPageWithNoTabGetsADynamicOneNamedAfterTheAddress() {
        let audio = dynamicTab("https://bullcity.social/audio")
        XCTAssertEqual(audio?.resolvedTitle, "Audio")
        XCTAssertEqual(audio?.target, .page(.audio))
        XCTAssertEqual(audio?.id, "tab:/audio")
        XCTAssertEqual(audio?.systemImage, "music.note")
        let videos = dynamicTab("https://bullcity.social/videos")
        XCTAssertEqual(videos?.resolvedTitle, "Videos")
        XCTAssertEqual(videos?.target, .page(.video))
        XCTAssertEqual(dynamicTab("https://bullcity.social/video")?.resolvedTitle, "Video")
    }

    func testVideosAndVideoAreOnePageSoAVideoTabCoversBoth() {
        let tabs = NavigationTabs(tabs: [page(.video)])
        XCTAssertEqual(resolve("https://bullcity.social/videos", tabs), .existing(page(.video)))
    }

    func testACustomPathOfTheServersOwnWinsAndThePageItShowsStillWorks() {
        let music = page(.audio, path: "music")
        XCTAssertEqual(resolve("https://bullcity.social/music", NavigationTabs(tabs: [music])), .existing(music))
        XCTAssertEqual(resolve("https://bullcity.social/audio", NavigationTabs(tabs: [music])), .existing(music))
        let pinned = NavigationTab(target: .post("p1"), path: "visit-us")
        XCTAssertEqual(resolve("https://bullcity.social/visit-us", NavigationTabs(tabs: [pinned])), .existing(pinned))
    }

    func testTheRootAndHomeAreTheHomeTab() {
        XCTAssertEqual(resolve("https://bullcity.social"), .home)
        XCTAssertEqual(resolve("https://bullcity.social/"), .home)
        XCTAssertEqual(resolve("https://bullcity.social/home"), .home)
    }

    func testOtherHostsDeeperPathsAndUnknownAddressesAreNotTabLinks() {
        XCTAssertNil(resolve("https://evil.example/audio"))
        XCTAssertNil(resolve("https://bullcity.social/post/abc"))
        XCTAssertNil(resolve("https://bullcity.social/audio/extra"))
        XCTAssertNil(resolve("https://bullcity.social/some-user"))
        XCTAssertNil(resolve("ftp://bullcity.social/audio"))
    }

    func testAKnownOtherServerOpensTheSamePageTabAndAPortIsPartOfTheHost() {
        XCTAssertNotNil(dynamicTab("https://rellm.org/audio"))
        let local = TabLink.resolve(url: URL(string: "http://localhost:8080/audio")!, knownHosts: ["localhost:8080"], tabs: defaults)
        XCTAssertEqual(local, .dynamic(NavigationTab(target: .page(.audio), path: "audio", title: "Audio")))
        XCTAssertNil(TabLink.resolve(url: URL(string: "http://localhost:9999/audio")!, knownHosts: ["localhost:8080"], tabs: defaults))
    }

    func testTitlesComeFromTheLastSegment() {
        XCTAssertEqual(TabLink.title(for: "audio"), "Audio")
        XCTAssertEqual(TabLink.title(for: "live-music"), "Live Music")
        XCTAssertEqual(TabLink.title(for: "/a/open_mic_night/"), "Open Mic Night")
        XCTAssertEqual(TabLink.title(for: ""), "Page")
    }

    func testDynamicTabsAreBoundedMostRecentLastAndDroppedOnceTheServerCoversThem() throws {
        func dyn(_ name: String) throws -> NavigationTab { try XCTUnwrap(dynamicTab("https://bullcity.social/\(name)")) }
        var list: [NavigationTab] = []
        for name in ["audio", "videos", "images", "market"] { list = TabLink.adding(try dyn(name), to: list) }
        XCTAssertEqual(list.map(\.id), ["tab:/videos", "tab:/images", "tab:/market"])
        list = TabLink.adding(try dyn("videos"), to: list)  // seen again: moved to the end, not duplicated
        XCTAssertEqual(list.map(\.id), ["tab:/images", "tab:/market", "tab:/videos"])
        let served = NavigationTabs(tabs: [page(.market, path: "shop"), page(.events)])
        XCTAssertEqual(TabLink.stillNeeded(list, tabs: served).map(\.id), ["tab:/images", "tab:/videos"])
    }

    func testTwoAddressesOfOnePageAreOneTab() throws {
        func dyn(_ name: String) throws -> NavigationTab { try XCTUnwrap(dynamicTab("https://bullcity.social/\(name)")) }
        var list = TabLink.adding(try dyn("video"), to: [])
        list = TabLink.adding(try dyn("videos"), to: list)
        XCTAssertEqual(list.map(\.id), ["tab:/videos"], "the address asked for last names the one tab")
        list = TabLink.adding(try dyn("video"), to: list)
        XCTAssertEqual(list.map(\.id), ["tab:/video"])
    }
}
