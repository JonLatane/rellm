import XCTest

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

import SwiftProtobuf

@testable import RellmCore

final class DestinationPolicyTests: XCTestCase {
    func testPublicNamesArePublic() {
        for host in ["rellm.org", "Backend.Rellm.org:27707", "a.example", "social.example.co.uk", "xn--bcher-kva.example", "rellm.org."] {
            XCTAssertTrue(DestinationPolicy.isPublic(host), host)
        }
    }

    func testLocalPrivateAndNonNamesAreNot() {
        let refused = [
            "localhost", "localhost:8000", "api.localhost", "printer.local", "nas.lan", "router.home", "x.internal", "wiki.corp",
            "host.home.arpa", "intranet", "myserver",
            "127.0.0.1", "10.0.0.5", "192.168.1.1", "172.16.0.9", "169.254.169.254", "100.64.0.1", "0.0.0.0", "8.8.8.8:443",
            "2130706433", "0x7f.0x0.0x0.0x1", "0x7f000001.1", "017700000001.0",
            "[::1]", "::1", "[fd00::1]:443", "", " ", "a..b", ".rellm.org",
        ]
        for host in refused { XCTAssertFalse(DestinationPolicy.isPublic(host), host) }
    }

    func testAServerTheReaderTrustsIsAllowedAtThatPortOnly() {
        XCTAssertFalse(DestinationPolicy.allows("192.168.1.5:8000", trusted: ["rellm.org"]))
        XCTAssertTrue(DestinationPolicy.allows("192.168.1.5:8000", trusted: ["rellm.org", "192.168.1.5:8000"]))
        XCTAssertFalse(DestinationPolicy.allows("192.168.1.5:9000", trusted: ["192.168.1.5:8000"]), "another port of the same machine is another service")
        XCTAssertFalse(DestinationPolicy.allows("192.168.1.5", trusted: ["192.168.1.5:8000"]))
        XCTAssertTrue(DestinationPolicy.allows("192.168.1.5:443", trusted: ["192.168.1.5"]), "no port means 443")
        XCTAssertTrue(DestinationPolicy.allows("LOCALHOST", trusted: ["localhost"]), "names compare case-insensitively")
        XCTAssertTrue(DestinationPolicy.allows("rellm.org", trusted: [String]()))
    }

    func testARedirectMayNotLeadToAPrivateAddressUnlessItStaysOnTheSameHostAndPort() {
        XCTAssertTrue(DestinationPolicy.allowsRedirect(from: "rellm.org:443", to: "www.rellm.org:443"))
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "rellm.org:443", to: "169.254.169.254:443"))
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "rellm.org:443", to: "localhost:443"))
        XCTAssertTrue(DestinationPolicy.allowsRedirect(from: "localhost:8000", to: "LOCALHOST:8000"), "a development server stays where it is")
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "localhost:8000", to: "localhost:22"), "not another port")
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "", to: "localhost:8000"), "an unknown origin fails closed")
        // private -> public -> back to the private host: the second hop is issued by the public server, so it inherits nothing.
        XCTAssertFalse(DestinationPolicy.allowsRedirect(from: "public.example:443", to: "localhost:8000"))
    }

    func testAPublicServerCannotPointTheAppAtAPrivateBackend() async {
        for named in ["169.254.169.254", "localhost:27707", "router.local", "10.0.0.2:443"] {
            let transport = FakeTransport { _ in (Data(named.utf8), 200, [:]) }
            let host = await RellmServerClient(transport: transport).backendHost(for: ServerEndpoint("rellm.org")!)
            XCTAssertEqual(host, "rellm.org", "\(named) is not taken as the backend")
        }
        let own = FakeTransport { _ in (Data("backend.rellm.org".utf8), 200, [:]) }
        let ok = await RellmServerClient(transport: own).backendHost(for: ServerEndpoint("rellm.org")!)
        XCTAssertEqual(ok, "backend.rellm.org")
    }

    func testAPrivateServerTheReaderApprovedMayNameASiblingBackendButAnUnapprovedOneMayNot() async {
        let trust = DestinationTrust(["192.168.1.5:8000", "localhost:8000"])
        let split = FakeTransport { _ in (Data("192.168.1.9:27707".utf8), 200, [:]) }
        let host = await RellmServerClient(transport: split, trust: trust).backendHost(for: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertEqual(host, "192.168.1.9:27707", "a split LAN/dev deployment the reader approved keeps working")
        let dev = FakeTransport { _ in (Data("localhost:27707".utf8), 200, [:]) }
        let same = await RellmServerClient(transport: dev, trust: trust).backendHost(for: ServerEndpoint("localhost:8000")!)
        XCTAssertEqual(same, "localhost:27707")
        // a recommendation-only (unapproved) private frontend answering directly doesn't get to choose a destination
        let unapproved = await RellmServerClient(transport: split, trust: DestinationTrust()).backendHost(for: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertEqual(unapproved, "192.168.1.5:8000")
    }

    func testAProfileDoesNotMakeTheFeedsReadAPrivateServerItNames() {
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [
            FederatedRellmAuthor(host: "192.168.1.5:8000", userId: "u1", verified: true),
            FederatedRellmAuthor(host: "b.example", userId: "u2", verified: true),
            FederatedRellmAuthor(host: "dev.local", userId: "u3", verified: true),
        ]
        var book = AccountBook()
        book.extraServers = ["a.example", "dev.local"]
        let sources = FeedLoader.sources(book: book, mainHost: "a.example", mode: .recent, filter: filter)
        XCTAssertEqual(sources.map(\.id), ["rellm:a.example", "rellm:b.example", "rellm:dev.local"], "the reader's own dev.local stays; the named 192.168 host goes")
    }

    func testTheProfileTheReaderOpenedIsReadWhereverItIs() {
        let filter = FeedAuthorFilter(rellmHost: "192.168.1.5:8000", rellmUserId: "me")
        let sources = FeedLoader.sources(book: AccountBook(), mainHost: "a.example", mode: .recent, filter: filter)
        XCTAssertEqual(sources.map(\.id), ["rellm:192.168.1.5:8000"])
    }

    func testARecommendationTheReaderNeverSwitchedOnDoesNotCountAsApproval() {
        var filter = FeedAuthorFilter(rellmHost: "a.example", rellmUserId: "me")
        filter.federated = [FederatedRellmAuthor(host: "dev.local", userId: "u3", verified: true)]
        var book = AccountBook()
        book.extraServers = ["a.example", "dev.local"]
        book.setPaused(true, FeedSource(kind: .rellm, host: "dev.local"))
        let sources = FeedLoader.sources(book: book, mainHost: "a.example", mode: .recent, filter: filter)
        XCTAssertEqual(sources.map(\.id), ["rellm:a.example"], "dev.local was added switched off, so a profile can't make the app read it")
        book.setPaused(false, FeedSource(kind: .rellm, host: "dev.local"))
        XCTAssertEqual(FeedLoader.sources(book: book, mainHost: "a.example", mode: .recent, filter: filter).map(\.id), ["rellm:a.example", "rellm:dev.local"])
    }

    /// A transport whose answers claim to come from `from` (as after a redirect).
    private struct RedirectedTransport: HTTPTransport {
        let from: String
        let body: String
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            (Data(body.utf8), HTTPURLResponse(url: URL(string: "https://\(from)/backend_host")!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!)
        }
    }

    func testOnlyTheFrontendItselfDelegatesItsNetworkToABackend() async {
        let trust = DestinationTrust(["rellm.lan"])
        // the approved LAN frontend's lookup was redirected to a public server, which names a public-looking backend
        let redirected = await RellmServerClient(transport: RedirectedTransport(from: "public.example", body: "backend.public.example"), trust: trust)
            .discover(ServerEndpoint("rellm.lan")!)
        XCTAssertEqual(redirected, RellmServerClient.Discovery(backend: "backend.public.example", delegated: false))
        XCTAssertFalse(RellmServerClient.mayUsePrivateAddresses(backend: redirected.backend, frontend: "rellm.lan", trust: trust, delegated: redirected.delegated),
                       "so its addresses are checked like any name's")
        let itself = await RellmServerClient(transport: RedirectedTransport(from: "rellm.lan", body: "backend.public.example"), trust: trust)
            .discover(ServerEndpoint("rellm.lan")!)
        XCTAssertEqual(itself, RellmServerClient.Discovery(backend: "backend.public.example", delegated: true))
    }

    func testBehindASystemProxyOnlyALiteralIsJudged() {
        let addressGuard = PrivateAddressGuard(trust: DestinationTrust(["192.168.1.5:8000"]), resolve: { _ in nil })
        XCTAssertNil(addressGuard.literalDecision(host: "proxy-only.example", port: 443), "a name is the proxy's to resolve")
        XCTAssertEqual(addressGuard.literalDecision(host: "192.168.1.5", port: 443), .refused)
        XCTAssertEqual(addressGuard.literalDecision(host: "192.168.1.5", port: 8000), .connect([[192, 168, 1, 5]]))
        XCTAssertEqual(addressGuard.literalDecision(host: "[::1]", port: 443), .refused)
        XCTAssertEqual(addressGuard.literalDecision(host: "8.8.8.8", port: 443), .connect([[8, 8, 8, 8]]))
    }

    func testBehindASystemProxyANameThatResolvesPrivatelyIsStillRefused() async {
        // A proxy exclusion or a PAC file's DIRECT can send the request straight out, so a name that resolves into the reader's network
        // is refused whether or not a proxy is configured; one that doesn't resolve here is the proxy's to resolve.
        let addressGuard = PrivateAddressGuard(trust: DestinationTrust(["approved.example"])) { name in
            switch name {
            case "rebind.example", "approved.example": return [[192, 168, 1, 1]]
            case "public.example": return [[93, 184, 216, 34]]
            default: return nil
            }
        }
        let refused = await addressGuard.proxiedCheck(host: "rebind.example", port: 443)
        XCTAssertEqual(refused, .refused)
        let approved = await addressGuard.proxiedCheck(host: "approved.example", port: 443)
        XCTAssertEqual(approved, .connect([[192, 168, 1, 1]]))
        let proxyOnly = await addressGuard.proxiedCheck(host: "proxy-only.example", port: 443)
        XCTAssertEqual(proxyOnly, .connect([]), "not resolvable here: left to the proxy")
        let literal = await addressGuard.proxiedCheck(host: "10.0.0.1", port: 443)
        XCTAssertEqual(literal, .refused)
    }

    func testASlowLookupBeforeSendingEndsAtTheRequestsDeadline() async {
        let done = DispatchSemaphore(value: 0)
        let addressGuard = PrivateAddressGuard(trust: DestinationTrust()) { _ in
            _ = done.wait(timeout: .now() + 10)
            return nil
        }
        defer { done.signal() }
        let transport = URLSessionTransport(session: .shared, guard: addressGuard)
        do {
            _ = try await transport.send(URLRequest(url: URL(string: "https://slow.example/")!, timeoutInterval: 0.2))
            XCTFail("the lookup never answered")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
    }

    func testOnlyAnAnonymousReadIsAskedAgainWhereAnApprovedServerRedirects() {
        let get = URLRequest(url: URL(string: "https://old.example/backend_host")!)
        func response(_ status: Int, _ location: String, from url: URL = URL(string: "https://old.example/backend_host")!) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Location": location])!
        }
        // A server that moved still answers discovery and branding...
        let moved = URLSessionTransport.crossAuthorityRedirect(get, response(308, "https://new.example/backend_host"))
        XCTAssertEqual(moved?.url?.absoluteString, "https://new.example/backend_host")
        XCTAssertEqual(moved?.httpMethod, "GET")
        XCTAssertNotNil(URLSessionTransport.crossAuthorityRedirect(get, response(302, "https://old.example:8443/x")), "another port is another authority")
        // ...but credentials stay with the server they were addressed to: a sign-in's body, a signed-in call's token.
        var login = URLRequest(url: URL(string: "https://old.example/rellm.Rellm/Login")!)
        login.httpMethod = "POST"
        login.httpBody = Data([1, 2, 3])
        for status in [301, 302, 303, 307, 308] {
            XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(login, response(status, "https://new.example/rellm.Rellm/Login")))
        }
        var signedIn = get
        signedIn.setValue("token", forHTTPHeaderField: "Authorization")
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(signedIn, response(307, "https://new.example/backend_host")))
        // The anonymous branding call (a POST of the empty gRPC-Web message) follows a 307/308 too, as the same call; any other body doesn't.
        var branding = URLRequest(url: URL(string: "https://old.example:27707/rellm.Rellm/GetServerConfiguration")!)
        branding.httpMethod = "POST"
        branding.httpBody = GrpcWeb.requestBody(message: [])
        let brandingURL = branding.url!
        let movedBranding = URLSessionTransport.crossAuthorityRedirect(branding, response(308, "https://new.example/rellm.Rellm/GetServerConfiguration", from: brandingURL))
        XCTAssertEqual(movedBranding?.httpMethod, "POST")
        XCTAssertEqual(movedBranding?.httpBody, GrpcWeb.requestBody(message: []))
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(branding, response(303, "https://new.example/x", from: brandingURL)), "a 303 would turn it into a GET: not the call")
        // Not when an earlier hop already changed the call (a same-authority 303 made it a GET), nor for another RPC with an empty request.
        let hop = URL(string: "https://old.example:27707/elsewhere")!
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(branding, response(307, "https://new.example/x", from: hop)))
        var posts = branding
        posts.url = URL(string: "https://old.example:27707/rellm.Rellm/GetPosts")!
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(posts, response(307, "https://new.example/x", from: posts.url!)))
        var notEmpty = branding
        notEmpty.httpBody = GrpcWeb.requestBody(message: [1, 2, 3])
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(notEmpty, response(308, "https://new.example/x", from: brandingURL)))
        var signedBranding = branding
        signedBranding.setValue("token", forHTTPHeaderField: "Authorization")
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(signedBranding, response(308, "https://new.example/x", from: brandingURL)))
        // A hop is judged from the URL that issued it: another authority's private name is refused (whatever approval it has of its
        // own), and so is a downgrade to http.
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(get, response(307, "https://nas.local/backend_host")))
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(get, response(307, "https://192.168.1.9/backend_host")))
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(get, response(307, "http://new.example/backend_host")))
        let devServer = URLRequest(url: URL(string: "http://nas.local:8000/backend_host")!)
        XCTAssertNotNil(URLSessionTransport.crossAuthorityRedirect(devServer, response(302, "http://new.example/x", from: devServer.url!)))
        // After a same-authority hop the redirect comes from where that hop landed.
        let landed = URL(string: "https://old.example:8443/elsewhere")!
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(get, response(307, "next", from: landed)), "relative: same authority as the issuer")
        XCTAssertEqual(URLSessionTransport.crossAuthorityRedirect(get, response(307, "https://old.example/x", from: landed))?.url?.absoluteString,
            "https://old.example/x", "back to the first URL's authority is another authority than the issuer's")
        // ...and a redirect within the same authority, or a non-redirect, is not one.
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(get, response(307, "/elsewhere")))
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(get, response(307, "https://old.example:443/x")))
        XCTAssertNil(URLSessionTransport.crossAuthorityRedirect(get, response(200, "https://new.example/")))
    }

    func testAScopedIPv6AddressIsJudgedByItsAddress() {
        let linkLocal: [UInt8] = [0xfe, 0x80] + Array(repeating: 0, count: 13) + [1] + [0, 0, 0, 3]
        XCTAssertFalse(DestinationPolicy.isPublicAddress(linkLocal))
        let global: [UInt8] = [0x26, 0x06, 0x47, 0] + Array(repeating: 0, count: 12) + [0, 0, 0, 3]
        XCTAssertTrue(DestinationPolicy.isPublicAddress(global))
    }

    func testAPublicHopCannotHandAPrivateFrontendsLookupToAnotherPrivateBackend() async {
        // the private frontend's lookup was redirected to a public server, which names a different private backend
        let trust = DestinationTrust(["192.168.1.5:8000"])
        let hijacked = RedirectedTransport(from: "public.example", body: "192.168.1.99:27707")
        let host = await RellmServerClient(transport: hijacked, trust: trust).backendHost(for: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertEqual(host, "192.168.1.5:8000", "the answer didn't come from the approved frontend")
        let direct = RedirectedTransport(from: "192.168.1.5:8000", body: "192.168.1.9:27707")
        let ok = await RellmServerClient(transport: direct, trust: trust).backendHost(for: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertEqual(ok, "192.168.1.9:27707", "an answer from the frontend itself still delegates")
        let publicName = RedirectedTransport(from: "public.example", body: "backend.public.example")
        let named = await RellmServerClient(transport: publicName, trust: trust).backendHost(for: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertEqual(named, "backend.public.example", "a public backend is always fine")
    }

    func testAnUnapprovedPrivateHostIsSentNothingButAnApprovedOneKeepsTheUsualPorts() async {
        let none = FakeTransport { _ in (Data(), 404, [:]) }
        _ = try? await RellmServerClient(transport: none, trust: DestinationTrust()).fetchBranding(for: ServerEndpoint("192.168.1.5")!)
        XCTAssertTrue(none.requests.isEmpty, "not even at 443: a pinned private recommendation reads nothing until the reader adds it or signs in")
        let approved = FakeTransport { _ in (Data(), 404, [:]) }
        _ = try? await RellmServerClient(transport: approved, trust: DestinationTrust(["192.168.1.5"])).fetchBranding(for: ServerEndpoint("192.168.1.5")!)
        XCTAssertTrue(approved.requests.contains { $0.url?.port == 27707 }, "a private TLS deployment the reader approved still uses its gRPC port")
        let open = FakeTransport { _ in (Data(), 404, [:]) }
        _ = try? await RellmServerClient(transport: open, trust: DestinationTrust()).fetchBranding(for: ServerEndpoint("public.example")!)
        XCTAssertTrue(open.requests.contains { $0.url?.port == 27707 }, "a public server is probed as always")
    }

    func testAnAddressIsJudgedAsTheEndpointItBecomes() {
        for sneaky in ["192.168.1.5#.example.com", "192.168.1.5/.example.com", "192.168.1.5?x=.example.com", "https://192.168.1.5#.example.com"] {
            XCTAssertFalse(DestinationPolicy.allows(sneaky, trusted: [String]()), sneaky)
        }
        XCTAssertFalse(DestinationPolicy.allows("user@rellm.org", trusted: [String]()), "an address ServerEndpoint refuses is refused")
        XCTAssertTrue(DestinationPolicy.allows("https://rellm.org/about", trusted: [String]()))
    }

    func testABookSavedBeforeProvenanceWasRecordedTreatsRecommendedServersAsUnapproved() throws {
        let old = #"{"version":1,"extraServers":["dev.local","mine.example"],"importedDefaults":["server:dev.local"],"rellm":[],"mastodon":[],"bluesky":[]}"#
        let book = try JSONDecoder().decode(AccountBook.self, from: Data(old.utf8))
        XCTAssertEqual(book.autoAddedServers, ["dev.local"])
        XCTAssertEqual(book.approvedRellmServers(main: "a.example"), ["a.example", "mine.example"])
    }

    func testApprovingARecommendedServerChangesWhatTheFeedsWatch() {
        // The feeds reload on `feedContext`: a recommended server the reader then adds (clearing its mark) must change it, or a source
        // refused while it was only recommended would stay failed until something else reloaded.
        var book = AccountBook()
        book.extraServers = ["192.168.1.5:8000"]
        book.autoAddedServers = ["192.168.1.5:8000"]
        let before = book.feedContext
        XCTAssertFalse(book.approvedRellmServers(main: "rellm.org").contains("192.168.1.5:8000"))
        book.autoAddedServers.removeAll()
        XCTAssertTrue(book.approvedRellmServers(main: "rellm.org").contains("192.168.1.5:8000"))
        XCTAssertNotEqual(book.feedContext, before)
    }

    func testAServerOnlyTheRecommendationsAddedIsNoApprovalToContactAPrivateAddress() {
        var defaults = FederationDefaults()
        defaults.servers = [FederationDefaults.Entry(host: "dev.local", configured: true, pinned: true), FederationDefaults.Entry(host: "b.example", configured: true, pinned: true)]
        var book = AccountBook()
        book.apply(defaults, main: "a.example")
        XCTAssertEqual(book.rellmServers(main: "a.example"), ["a.example", "dev.local", "b.example"])
        XCTAssertEqual(book.approvedRellmServers(main: "a.example"), ["a.example"], "pinned or not, recommendations don't count")
        // the reader adding a server of their own does
        book.extraServers.append("nas.local")
        XCTAssertEqual(book.approvedRellmServers(main: "a.example"), ["a.example", "nas.local"])
        // ... and so does signing in to a recommended one (account row from the app's own types)
        let account = RellmAccount(host: "dev.local", userId: "u", username: "me", refreshToken: "r")
        book.rellm.append(account)
        XCTAssertEqual(book.approvedRellmServers(main: "a.example"), ["a.example", "dev.local", "nas.local"])
        // a switched-off server is never approval
        book.setPaused(true, FeedSource(kind: .rellm, host: "nas.local"))
        XCTAssertEqual(book.approvedRellmServers(main: "a.example"), ["a.example", "dev.local"])
    }

    // MARK: Fourth review round

    func testAPublicServerTheReaderTrustsStillCannotNameAPrivateBackend() async {
        // trust includes the app's own (public) server: that is no licence to delegate inside the reader's network
        let trust = DestinationTrust(["rellm.org"])
        let transport = FakeTransport { _ in (Data("192.168.1.9:27707".utf8), 200, [:]) }
        let host = await RellmServerClient(transport: transport, trust: trust).backendHost(for: ServerEndpoint("rellm.org")!)
        XCTAssertEqual(host, "rellm.org")
        XCTAssertFalse(DestinationPolicy.allowsBackend(frontend: "rellm.org", named: "10.0.0.2", frontendTrusted: true))
        XCTAssertTrue(DestinationPolicy.allowsBackend(frontend: "192.168.1.5:8000", named: "10.0.0.2", frontendTrusted: true))
    }

    func testAnUnapprovedPrivateAddressIsNeverSentARequestAtAnExplicitPort() async {
        let none = FakeTransport { _ in (Data(), 404, [:]) }
        _ = try? await RellmServerClient(transport: none, trust: DestinationTrust()).fetchBranding(for: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertTrue(none.requests.isEmpty, "no discovery and no branding at an unapproved port")
        let rpc = FakeTransport { _ in (Data(), 404, [:]) }
        do {
            let _: Rellm_RefreshTokenResponse = try await RellmRPC(transport: rpc, trust: DestinationTrust()).call("Login", Rellm_LoginRequest(), on: ServerEndpoint("192.168.1.5:8000")!)
            XCTFail("expected a refusal")
        } catch {}
        XCTAssertTrue(rpc.requests.isEmpty)
        // 443 spelled out is the default, and an approved server keeps its port
        XCTAssertFalse(RellmServerClient.permits(backend: "192.168.1.5:443", frontend: "192.168.1.5", trust: DestinationTrust()), "443 is no exception")
        XCTAssertTrue(RellmServerClient.permits(backend: "192.168.1.5:8000", frontend: "192.168.1.5:8000", trust: DestinationTrust(["192.168.1.5:8000"])))
    }

    func testWhatWasLearnedIsDroppedWhenTheApprovalChanges() async {
        let trust = DestinationTrust()
        let said = FakeTransport { request in
            request.url?.path == "/backend_host" ? (Data(), 404, [:]) : (Data(), 200, ["grpc-status": "16", "grpc-message": "invalid_auth_token"])
        }
        let rpc = RellmRPC(transport: said, trust: trust)
        let endpoint = ServerEndpoint("192.168.1.5")!
        func ask() async { let _: Rellm_RefreshTokenResponse? = try? await rpc.call("Login", Rellm_LoginRequest(), on: endpoint) }
        await ask()
        XCTAssertTrue(said.requests.isEmpty, "unapproved: nothing at all")
        trust.set(["192.168.1.5"])  // approval gained: the gRPC port is tried, not the remembered fallback
        await ask()
        XCTAssertTrue(said.requests.contains { $0.url?.port == 27707 })
        let before = said.requests.count
        await ask()  // remembered under this approval: one request, to the port that answered
        XCTAssertEqual(said.requests.count, before + 1)
        trust.set([])  // approval revoked: nothing is sent, the remembered 27707 isn't used
        let revoked = said.requests.count
        await ask()
        XCTAssertEqual(said.requests.count, revoked)
    }

    func testSigningInToARecommendedPrivateServerMayUseItsGrpcPort() async {
        let transport = FakeTransport { _ in (Data(), 404, [:]) }
        let rpc = RellmRPC(transport: transport, trust: DestinationTrust())
        let endpoint = ServerEndpoint("192.168.1.5")!
        let _: Rellm_RefreshTokenResponse? = try? await rpc.call("Login", Rellm_LoginRequest(), on: endpoint, approving: true)
        XCTAssertTrue(transport.requests.contains { $0.url?.port == 27707 }, "the reader is signing in there: that approves it for this call")
        let plain = FakeTransport { _ in (Data(), 404, [:]) }
        let _: Rellm_RefreshTokenResponse? = try? await RellmRPC(transport: plain, trust: DestinationTrust()).call("Login", Rellm_LoginRequest(), on: endpoint)
        XCTAssertFalse(plain.requests.contains { $0.url?.port == 27707 })
    }

    func testAddingARecommendedServerYourselfApprovesIt() async {
        var defaults = FederationDefaults()
        defaults.servers = [FederationDefaults.Entry(host: "dev.local", configured: true, pinned: true)]
        var book = AccountBook()
        book.apply(defaults, main: "a.example")
        XCTAssertEqual(book.autoAddedServers, ["dev.local"])
        let service = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: FakeTransport { _ in (Data(), 404, [:]) }))
        let seeded = book
        await service.update { $0 = seeded }
        await service.addServer("dev.local")
        let after = await service.book
        XCTAssertEqual(after.autoAddedServers, [])
        XCTAssertTrue(after.approvedRellmServers(main: "a.example").contains("dev.local"))
    }

    func testOneFrontendsApprovalNeverDecidesAnotherFrontendsPort() async {
        // an approved frontend names the private sibling `shared.lan`, which also is a frontend of its own, unapproved, whose
        // backend is itself: both calls resolve to the same backend name
        let said = FakeTransport { request in
            request.url?.path == "/backend_host" ? (Data("shared.lan".utf8), 200, [:]) : (Data(), 200, ["grpc-status": "16", "grpc-message": "x"])
        }
        let rpc = RellmRPC(transport: said, trust: DestinationTrust(["192.168.1.5"]))
        func ask(_ host: String) async { let _: Rellm_RefreshTokenResponse? = try? await rpc.call("Login", Rellm_LoginRequest(), on: ServerEndpoint(host)!) }
        await ask("192.168.1.5")  // approved: its backend answers on 27707, which is remembered
        XCTAssertTrue(said.requests.contains { $0.url?.host == "shared.lan" && $0.url?.port == 27707 }, "the approved frontend reached the backend's gRPC port")
        let before = said.requests.count
        await ask("shared.lan")  // not approved: nothing, whatever the other learned
        XCTAssertEqual(said.requests.count, before, "an unapproved private frontend is sent nothing")
    }

    func testSigningOutReachesThePausedServerForThatCallOnly() async {
        let said = FakeTransport { _ in (Data(), 200, ["grpc-status": "0"]) }
        let rpc = RellmRPC(transport: said, trust: DestinationTrust())
        let _: Rellm_RefreshTokenResponse? = try? await rpc.call("DeleteRefreshToken", Rellm_DeleteRefreshTokenRequest(), on: ServerEndpoint("192.168.1.5:8000")!, approving: true)
        XCTAssertTrue(said.requests.contains { $0.url?.port == 8000 }, "the reader's own sign-out is sent")
        let plain = FakeTransport { _ in (Data(), 200, [:]) }
        let _: Rellm_RefreshTokenResponse? = try? await RellmRPC(transport: plain, trust: DestinationTrust()).call("X", Rellm_LoginRequest(), on: ServerEndpoint("192.168.1.5:8000")!)
        XCTAssertTrue(plain.requests.isEmpty, "and nothing else is")
    }

    func testSigningInKeepsARecommendationsMarkSoSigningOutRevokesApproval() async {
        var defaults = FederationDefaults()
        defaults.servers = [FederationDefaults.Entry(host: "dev.local", configured: true, pinned: true)]
        var book = AccountBook()
        book.apply(defaults, main: "a.example")
        let service = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: FakeTransport { _ in (Data(), 404, [:]) }))
        let seeded = book
        await service.update { $0 = seeded }
        await service.rememberServer("dev.local")
        let remembered = await service.book
        XCTAssertEqual(remembered.autoAddedServers, ["dev.local"], "a login's server note doesn't approve a recommendation for good")
        await service.rememberServer("mine.example")
        let after = await service.book
        XCTAssertTrue(after.extraServers.contains("mine.example"))
    }

    /// Answers every request from a closure, counting the ones for `path`.
    func testSigningOutKeepsTheNormalRouteWhenDiscoveryFailsAndAsksAgainOnlyWhenTheFirstTryNeverArrived() async {
        // a server that answers the revocation: one request is enough, and nothing probes with approval
        // (an empty message frame, then the OK trailers)
        let trailers = Array("grpc-status: 0\r\n".utf8)
        let reply = Data([0, 0, 0, 0, 0, 0x80, 0, 0, 0, UInt8(trailers.count)] + trailers)
        let ok = FakeTransport { request in
            request.url?.path.hasSuffix("DeleteRefreshToken") == true ? (reply, 200, [:]) : (Data(), 404, [:])
        }
        let service = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: ok, trust: DestinationTrust()))
        var book = AccountBook()
        var account = RellmAccount(host: "public.example", userId: "u", username: "me", refreshToken: "r")
        account.accessToken = "t"
        account.accessTokenExpiresAt = Date().addingTimeInterval(3600)
        book.rellm = [account]
        let seeded = book
        await service.update { $0 = seeded }
        await service.signOut(accountId: account.id)
        let after = await service.book
        XCTAssertTrue(after.rellm.isEmpty)
        XCTAssertEqual(ok.requests.filter { $0.url?.path.hasSuffix("DeleteRefreshToken") == true }.count, 1, "sent once, on the normal route")
    }

    func testSigningOutOfAPausedPrivateServerStillReachesItOnce() async {
        let trailers = Array("grpc-status: 0\r\n".utf8)
        let reply = Data([0, 0, 0, 0, 0, 0x80, 0, 0, 0, UInt8(trailers.count)] + trailers)
        let transport = FakeTransport { request in request.url?.path.hasSuffix("DeleteRefreshToken") == true ? (reply, 200, [:]) : (Data(), 404, [:]) }
        let service = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: transport, trust: DestinationTrust()))
        var account = RellmAccount(host: "192.168.1.5:8000", userId: "u", username: "me", refreshToken: "r")
        account.accessToken = "t"
        account.accessTokenExpiresAt = Date().addingTimeInterval(3600)
        var book = AccountBook()
        book.rellm = [account]
        let seeded = book
        await service.update { $0 = seeded }
        await service.signOut(accountId: account.id)
        let sent = transport.requests.filter { $0.url?.path.hasSuffix("DeleteRefreshToken") == true }
        XCTAssertEqual(sent.count, 1, "the ordinary route sent nothing; the one-call approval sent the revocation")
        XCTAssertEqual(sent.first?.url?.port, 8000)
        let after = await service.book
        XCTAssertTrue(after.rellm.isEmpty)
    }

    func testSigningOutWhileAnOrdinaryRefreshFailsStillRevokesTheSession() async throws {
        // An ordinary refresh is in flight (held up, then both of its attempts fail) when the reader signs out. Whether the
        // sign-out joined it or came after it, the session must be revoked: the approving refresh succeeds (the 3rd
        // `AccessToken` request) and `DeleteRefreshToken` is sent once.
        let gate = DispatchSemaphore(value: 0)
        let accessRequests = Counter()
        var token = Rellm_AccessTokenResponse()
        token.accessToken.token = "new"
        token.accessToken.expiresAt = SwiftProtobuf.Google_Protobuf_Timestamp(date: Date().addingTimeInterval(900))
        let tokenBytes: [UInt8] = try token.serializedBytes()
        func frame(_ message: [UInt8]) -> Data {
            let trailers = Array("grpc-status: 0\r\n".utf8)
            let length = message.count
            let head: [UInt8] = [0, UInt8((length >> 24) & 255), UInt8((length >> 16) & 255), UInt8((length >> 8) & 255), UInt8(length & 255)]
            return Data(head + message + [0x80, 0, 0, 0, UInt8(trailers.count)] + trailers)
        }
        let accessOK = frame(tokenBytes)
        let emptyOK = frame([])
        let transport = FakeTransport { request in
            if request.url?.path.hasSuffix("AccessToken") == true {
                let n = accessRequests.next()
                if n == 1 { _ = gate.wait(timeout: .now() + 2) }
                if n <= 2 { throw URLError(.cannotConnectToHost) }
                return (accessOK, 200, [:])
            }
            return (emptyOK, 200, [:])
        }
        let service = AccountService(store: InMemorySecretStore(), rpc: RellmRPC(transport: transport, trust: DestinationTrust()))
        var account = RellmAccount(host: "public.example", userId: "u", username: "me", refreshToken: "r")
        account.accessToken = "old"
        account.accessTokenExpiresAt = Date().addingTimeInterval(-60)
        var book = AccountBook()
        book.rellm = [account]
        let seeded = book
        await service.update { $0 = seeded }
        let accountId = account.id
        let refreshing = Task { try? await service.accessToken(for: accountId) }
        // the refresh is under way once its first request has arrived
        for _ in 0..<200 where accessRequests.value == 0 { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(accessRequests.value, 1)
        let signingOut = Task { await service.signOut(accountId: accountId) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        gate.signal()
        _ = await refreshing.value
        await signingOut.value
        let after = await service.book
        XCTAssertTrue(after.rellm.isEmpty, "the sign-out finished and forgot the account")
        XCTAssertEqual(transport.requests.filter { $0.url?.path.hasSuffix("DeleteRefreshToken") == true }.count, 1, "the session was revoked on the server")
        XCTAssertEqual(accessRequests.value, 3, "the ordinary refresh's two attempts failed, then one approving refresh succeeded")
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
        var value: Int { lock.withLock { count } }
    }

    // MARK: Addresses a name resolves to

    func testAnAddressIsPublicOnlyOutsidePrivateLoopbackAndReservedRanges() {
        func v4(_ text: String) -> [UInt8] { text.split(separator: ".").map { UInt8($0)! } }
        func v6(_ groups: [UInt16]) -> [UInt8] { groups.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] } }
        for address in ["127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.0.10", "169.254.169.254", "100.64.0.1", "0.0.0.0", "224.0.0.1", "255.255.255.255", "198.18.0.1"] {
            XCTAssertFalse(DestinationPolicy.isPublicAddress(v4(address)), address)
        }
        for address in ["8.8.8.8", "1.1.1.1", "172.32.0.1", "100.128.0.1"] { XCTAssertTrue(DestinationPolicy.isPublicAddress(v4(address)), address) }
        let privateV6: [[UInt16]] = [
            [0, 0, 0, 0, 0, 0, 0, 1], [0, 0, 0, 0, 0, 0, 0, 0], [0xfe80, 0, 0, 0, 0, 0, 0, 1], [0xfd00, 0, 0, 0, 0, 0, 0, 1],
            [0, 0, 0, 0, 0, 0xffff, 0x0a00, 0x0001], [0, 0, 0, 0, 0, 0, 0x0a00, 0x0001], [0x2002, 0x0a00, 0x0001, 0, 0, 0, 0, 0],
            [0x0064, 0xff9b, 0, 0, 0, 0, 0x0a00, 0x0001], [0x2001, 0x0db8, 0, 0, 0, 0, 0, 1], [0xff02, 0, 0, 0, 0, 0, 0, 1],
        ]
        for groups in privateV6 { XCTAssertFalse(DestinationPolicy.isPublicAddress(v6(groups)), "\(groups)") }
        for groups: [UInt16] in [[0x2606, 0x4700, 0, 0, 0, 0, 0, 0x1111], [0x0064, 0xff9b, 0, 0, 0, 0, 0x0808, 0x0808]] {
            XCTAssertTrue(DestinationPolicy.isPublicAddress(v6(groups)), "\(groups)")
        }
    }

    func testAPublicLookingNameThatResolvesPrivatelyIsRefusedUnlessTheReaderApprovedIt() async {
        let resolver: @Sendable (String) -> [[UInt8]]? = { name in
            switch name {
            case "rebind.example", "approved.example", "mastodon.home.example": return [[192, 168, 1, 1]]
            case "mixed.example": return [[10, 0, 0, 1], [93, 184, 216, 34]]
            case "gone.example": return nil
            case "192.168.1.1": return [[192, 168, 1, 1]]
            default: return [[93, 184, 216, 34]]
            }
        }
        let trust = DestinationTrust(["approved.example:8443", "192.168.1.1:8443"], networkHosts: ["mastodon.home.example"])
        let guardian = PrivateAddressGuard(trust: trust, resolve: resolver)
        func check(_ host: String, _ port: Int = 443) async -> PrivateAddressGuard.Decision { await guardian.check(host: host, port: port) }
        let rebind = await check("rebind.example")
        XCTAssertEqual(rebind, .refused)
        let mixed = await check("mixed.example")
        XCTAssertEqual(mixed, .refused, "the system may pick the private one, so any private address refuses")
        let gone = await check("gone.example")
        XCTAssertEqual(gone, .unresolved, "an outage isn't a private address: approving it wouldn't help")
        let open = await check("public.example")
        XCTAssertEqual(open, .connect([[93, 184, 216, 34]]))
        let approved = await check("approved.example", 8443)
        XCTAssertEqual(approved, .connect([[192, 168, 1, 1]]), "an approved server may be on the reader's network")
        let otherPort = await check("approved.example", 22)
        XCTAssertEqual(otherPort, .refused, "approving one port of a machine doesn't open its others")
        let mastodon = await check("Mastodon.Home.Example")
        XCTAssertTrue(mastodon.allows, "so may the reader's own Mastodon instance")
        let literal = await check("192.168.1.1")
        XCTAssertEqual(literal, .refused, "a private literal is refused like a private answer: not every caller applies the name rule first")
        let approvedLiteral = await check("192.168.1.1", 8443)
        XCTAssertTrue(approvedLiteral.allows)
        XCTAssertTrue(trust.including("signin.example").allowsPrivateAddresses("signin.example"))
        XCTAssertFalse(trust.including("signin.example").allowsPrivateAddresses("signin.example:8443"))
    }

    func testOnlyGlobalUnicastIPv6IsPublic() {
        func v6(_ groups: [UInt16]) -> [UInt8] { groups.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] } }
        let notPublic: [[UInt16]] = [
            [0x0064, 0xff9b, 0x0001, 0, 0, 0, 0x0808, 0x0808],  // local-use translation
            [0x2001, 0x0002, 0, 0, 0, 0, 0, 1],  // benchmarking
            [0x2001, 0, 0x4136, 0xe378, 0x8000, 0x63bf, 0x3fff, 0xfdd2],  // Teredo
            [0x0100, 0, 0, 0, 0, 0, 0, 1],  // discard-only
            [0xfec0, 0, 0, 0, 0, 0, 0, 1],  // deprecated site-local
            [0x4000, 0, 0, 0, 0, 0, 0, 1],  // unassigned
        ]
        for groups in notPublic { XCTAssertFalse(DestinationPolicy.isPublicAddress(v6(groups)), "\(groups)") }
        for groups: [UInt16] in [[0x2a00, 0x1450, 0, 0, 0, 0, 0, 0x200e], [0x2001, 0x4860, 0, 0, 0, 0, 0, 0x8888], [0x2001, 0x0200, 0, 0, 0, 0, 0, 1]] {
            XCTAssertTrue(DestinationPolicy.isPublicAddress(v6(groups)), "\(groups)")
        }
    }

    /// Records whether each request was sent as already approved for the reader's network.
    private final class ApprovalRecorder: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var sent: [(authority: String, approved: Bool)] = []
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { try await send(request, privateApproved: false) }
        func send(_ request: URLRequest, privateApproved: Bool) async throws -> (Data, HTTPURLResponse) {
            let url = request.url!
            lock.withLock { sent.append(("\(url.host!):\(url.port ?? 443)", privateApproved)) }
            return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }
    }

    func testTheCallersApprovalReachesTheAddressCheckButOnlyForWhatItApproved() async {
        let trust = DestinationTrust(["rellm.home.example"])
        XCTAssertTrue(RellmServerClient.mayUsePrivateAddresses(backend: "rellm.home.example", frontend: "rellm.home.example", trust: trust, delegated: true))
        XCTAssertTrue(RellmServerClient.mayUsePrivateAddresses(backend: "rellm.home.example:27707", frontend: "rellm.home.example", trust: trust, delegated: true),
                      "the approved frontend's own gRPC port")
        XCTAssertFalse(RellmServerClient.mayUsePrivateAddresses(backend: "backend.example", frontend: "rellm.home.example", trust: trust, delegated: true),
                       "a backend a public frontend names is checked like any name")
        let lan = DestinationTrust(["rellm.lan"])
        XCTAssertTrue(RellmServerClient.mayUsePrivateAddresses(backend: "backend.lan", frontend: "rellm.lan", trust: lan, delegated: true),
                      "an approved private frontend's sibling, named by the frontend itself")
        XCTAssertFalse(RellmServerClient.mayUsePrivateAddresses(backend: "backend.lan", frontend: "rellm.lan", trust: lan, delegated: false),
                       "... not one a server it redirected its lookup to named")
        XCTAssertFalse(RellmServerClient.mayUsePrivateAddresses(backend: "rellm.home.example", frontend: "other.example", trust: DestinationTrust(), delegated: true))

        // A sign-in approves its server for that call: its requests go out approved, a feed read of it doesn't.
        let recorder = ApprovalRecorder()
        let rpc = RellmRPC(transport: recorder, trust: DestinationTrust())
        let endpoint = ServerEndpoint("recommended.example")!
        let _: Google_Protobuf_Empty? = try? await rpc.call("Login", Google_Protobuf_Empty(), on: endpoint, approving: true)
        XCTAssertFalse(recorder.sent.isEmpty)
        XCTAssertTrue(recorder.sent.allSatisfy(\.approved), "\(recorder.sent)")
        let ordinary = ApprovalRecorder()
        let _: Google_Protobuf_Empty? = try? await RellmRPC(transport: ordinary, trust: DestinationTrust()).call("GetPosts", Google_Protobuf_Empty(), on: endpoint)
        XCTAssertFalse(ordinary.sent.isEmpty)
        XCTAssertTrue(ordinary.sent.allSatisfy { !$0.approved }, "\(ordinary.sent)")
    }

    func testARefusalSaysSoRatherThanLookingEmpty() async {
        do {
            let _: Google_Protobuf_Empty = try await RellmRPC(transport: ApprovalRecorder(), trust: DestinationTrust())
                .call("GetPosts", Google_Protobuf_Empty(), on: ServerEndpoint("192.168.1.9")!)
            XCTFail("a private address nobody approved must not be asked")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .destinationRefused)
        }
        do {
            _ = try await RellmServerClient(transport: ApprovalRecorder(), trust: DestinationTrust()).fetchBranding(for: ServerEndpoint("192.168.1.9")!)
            XCTFail("nor its branding")
        } catch {
            XCTAssertEqual(error as? RellmClientError, .destinationRefused)
        }
    }

    func testOnlyMastodonInstancesTheReaderChoseMayBeOnTheirNetwork() throws {
        var book = AccountBook()
        book.apply(FederationDefaults(mastodon: [.init(host: "recommended.social", pinned: true)]), main: "rellm.org")
        XCTAssertEqual(book.browsedMastodon, ["recommended.social"])
        XCTAssertFalse(book.approvedNetworkHosts.contains("recommended.social"), "a recommendation alone approves nothing")
        let before = book.feedContext
        book.autoAddedMastodon.removeAll { $0 == "recommended.social" }  // the reader adds it themself
        XCTAssertTrue(book.approvedNetworkHosts.contains("recommended.social"))
        XCTAssertNotEqual(book.feedContext, before, "approving it reloads the feeds that refused it")
        book.browsedMastodon.append("mine.social")
        XCTAssertTrue(book.approvedNetworkHosts.contains("mine.social"))

        // A book saved before the mark existed: what a recommendation added counts as recommended.
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(book)) as! [String: Any]
        old["autoAddedMastodon"] = nil
        old["browsedMastodon"] = ["recommended.social", "mine.social"]
        let decoded = try JSONDecoder().decode(AccountBook.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(decoded.autoAddedMastodon, ["recommended.social"])
    }
}
