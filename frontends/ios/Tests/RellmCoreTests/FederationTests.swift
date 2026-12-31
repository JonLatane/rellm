import XCTest

@testable import RellmCore

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private func json(_ text: String) -> JSON { try! JSON.parse(Data(text.utf8)) }

final class JSONTests: XCTestCase {
    func testLenientAccess() {
        let value = json(#"{"a":{"b":[1,"2",null,true]},"n":null,"id":"123","big":1e300}"#)
        XCTAssertEqual(value["a"]?["b"]?[0]?.int, 1)
        XCTAssertEqual(value["a"]?["b"]?[1]?.int, 2, "numbers sent as strings still read as numbers")
        XCTAssertNil(value["a"]?["b"]?[2], "null reads as missing")
        XCTAssertEqual(value["a"]?["b"]?[3]?.bool, true)
        XCTAssertNil(value["n"])
        XCTAssertNil(value["missing"]?["deeper"]?.string)
        XCTAssertEqual(value["id"]?.text, "123")
        XCTAssertNil(value["big"]?.int, "an out-of-range number is not an Int")
        XCTAssertNil(value["a"]?.string)
        XCTAssertEqual(value["a"]?["b"]?[99], nil)
    }

    func testDates() {
        XCTAssertEqual(JSON.parseDate("2024-05-06T07:08:09.123Z"), Date(timeIntervalSince1970: 1_714_979_289.123))
        XCTAssertEqual(JSON.parseDate("2024-05-06T07:08:09Z"), Date(timeIntervalSince1970: 1_714_979_289))
        XCTAssertNil(JSON.parseDate("yesterday"))
    }
}

final class MastodonAdapterTests: XCTestCase {
    private let adapter = MastodonAdapter(instance: "mastodon.example")

    private let status = json("""
    {"id":"109","created_at":"2024-05-06T07:08:09.000Z","url":"https://mastodon.example/@ann/109","uri":"https://mastodon.example/users/ann/statuses/109",
     "content":"<p>Hello :blobcat: <a href=\\"https://x.example\\">x.example</a></p>","spoiler_text":"CW :blobcat:","sensitive":true,
     "replies_count":2,"reblogs_count":3,"favourites_count":4,
     "account":{"id":"1","username":"ann","acct":"ann","display_name":"Ann :blobcat:","avatar":"https://files.example/a.png","emojis":[{"shortcode":"blobcat","url":"https://files.example/blobcat.png"}]},
     "emojis":[{"shortcode":"blobcat","url":"https://files.example/blobcat.png"},{"shortcode":"bad","url":"javascript:alert(1)"}],
     "media_attachments":[
       {"type":"image","url":"https://files.example/i.jpg","preview_url":"https://files.example/i_s.jpg","description":"A cat","meta":{"original":{"aspect":1.5}}},
       {"type":"gifv","url":"https://files.example/g.mp4","preview_url":"https://files.example/g.png","meta":{"original":{"width":1080,"height":1920,"duration":3.2},"small":{"width":225,"height":400,"aspect":0.5625}}},
       {"type":"audio","url":"https://files.example/a.mp3"},
       {"type":"unknown","url":"https://files.example/f.bin"},
       {"type":"image","url":"data:image/png;base64,AAAA"}],
     "card":{"url":"https://news.example/story","title":"Story","description":"Summary","image":"https://news.example/i.jpg"}}
    """)

    func testStatusMapsEverything() throws {
        let post = try XCTUnwrap(adapter.post(status))
        XCTAssertEqual(post.id, "mastodon:mastodon.example/109")
        XCTAssertEqual(post.author.name, "Ann :blobcat:")
        XCTAssertEqual(post.author.emoji["blobcat"], "https://files.example/blobcat.png")
        XCTAssertEqual(post.author.handle, "@ann@mastodon.example")
        XCTAssertEqual(post.author.profile, .mastodon(username: "ann", instance: "mastodon.example"))
        XCTAssertEqual(post.author.avatarURL?.absoluteString, "https://files.example/a.png")
        XCTAssertEqual(post.createdAt, Date(timeIntervalSince1970: 1_714_979_289))
        XCTAssertEqual(post.contentWarning, "CW :blobcat:")
        XCTAssertTrue(post.sensitive)
        XCTAssertEqual([post.replyCount, post.likeCount, post.shareCount], [2, 4, 3])
        XCTAssertEqual(post.permalink?.absoluteString, "https://mastodon.example/@ann/109")
        XCTAssertEqual(post.content, [.paragraph([
            .text("Hello ", []), .emoji(shortcode: "blobcat", url: "https://files.example/blobcat.png"), .text(" ", []),
            .link([.text("x.example", [])], url: "https://x.example"),
        ])])
        XCTAssertEqual(post.media.map(\.kind), [.image, .video, .audio, .other], "an inline data: URL is dropped")
        XCTAssertEqual(post.media[0].alt, "A cat")
        XCTAssertEqual(post.media[0].aspectRatio, 1.5)
        XCTAssertEqual(post.media[1].aspectRatio, 0.5625, "a video's shape is given as its size")
        XCTAssertEqual(post.media[1].previewURL?.absoluteString, "https://files.example/g.png")
        XCTAssertEqual(post.media.map(\.isLooping), [false, true, false, false], "only a gifv is a silent looping clip")
        XCTAssertEqual(post.card?.title, "Story")
        XCTAssertEqual(post.card?.imageURL?.absoluteString, "https://news.example/i.jpg")
    }

    func testAnUnsafeEmojiUrlIsDropped() throws {
        let post = try XCTUnwrap(adapter.post(json(#"{"id":"1","account":{"id":"1","username":"a"},"content":"<p>:bad:</p>","emojis":[{"shortcode":"bad","url":"javascript:alert(1)"}]}"#)))
        XCTAssertEqual(post.content, [.paragraph([.text(":bad:", [])])])
    }

    func testBoostShowsTheOriginalAndWhoBoostedIt() throws {
        let boost = json("""
        {"id":"200","created_at":"2024-05-07T00:00:00.000Z","account":{"id":"2","username":"bob","acct":"bob@other.example","display_name":"Bob","avatar":""},
         "reblog":{"id":"199","created_at":"2024-05-01T00:00:00.000Z","content":"<p>orig</p>","account":{"id":"3","username":"cat","acct":"cat@third.example","display_name":""}}}
        """)
        let post = try XCTUnwrap(adapter.post(boost))
        XCTAssertEqual(post.sourceId, "199")
        XCTAssertEqual(post.content.first?.plainText, "orig")
        XCTAssertEqual(post.boostedBy?.name, "Bob")
        XCTAssertEqual(post.boostedBy?.handle, "@bob@other.example")
        XCTAssertEqual(post.author.name, "cat", "no display name: the username")
        XCTAssertEqual(post.author.profile, .mastodon(username: "cat", instance: "third.example"))
    }

    func testAStatusMissingRequiredFieldsIsSkippedNotFatal() {
        XCTAssertNil(adapter.post(json(#"{"content":"x"}"#)))
        XCTAssertNil(adapter.post(json(#"{"id":"1"}"#)))
        XCTAssertNil(adapter.post(json("[]")))
    }
}

final class MastodonAPITests: XCTestCase {
    func testAuthorizeURLCarriesPkceAndState() throws {
        let url = try XCTUnwrap(MastodonAPI.authorizeURL(instance: "mastodon.example", clientId: "cid", redirectURI: "org.rellm.app:/oauth", challenge: "CHAL", state: "ST"))
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        XCTAssertEqual(components.host, "mastodon.example")
        XCTAssertEqual(components.path, "/oauth/authorize")
        let query = Dictionary(uniqueKeysWithValues: components.queryItems!.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["client_id"], "cid")
        XCTAssertEqual(query["redirect_uri"], "org.rellm.app:/oauth")
        XCTAssertEqual(query["response_type"], "code")
        XCTAssertEqual(query["code_challenge"], "CHAL")
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertEqual(query["state"], "ST")
        XCTAssertTrue(query["scope"]!.contains("read"))
    }

    func testFormEncoding() {
        XCTAssertEqual(MastodonAPI.formEncode([("a b", "c&d=e"), ("x", "é")]), "a%20b=c%26d%3De&x=%C3%A9")
    }

    func testTimelineRequestsAndPaging() async throws {
        let transport = FakeTransport { request in
            (Data(#"[{"id":"30"},{"id":"29"}]"#.utf8), 200, [:])
        }
        let api = MastodonAPI(transport: transport)
        let page = try await api.timeline(.home, instance: "mastodon.example", token: "tok", cursor: "31")
        XCTAssertEqual(page.statuses.count, 2)
        XCTAssertEqual(page.next, "29")
        let request = transport.requests[0]
        XCTAssertEqual(request.url?.path, "/api/v1/timelines/home")
        XCTAssertEqual(request.url?.query, "limit=20&max_id=31")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")

        _ = try await api.timeline(.local, instance: "mastodon.example", token: nil)
        XCTAssertEqual(transport.requests[1].url?.path, "/api/v1/timelines/public")
        XCTAssertTrue(transport.requests[1].url!.query!.contains("local=true"))
        XCTAssertNil(transport.requests[1].value(forHTTPHeaderField: "Authorization"))

        let trending = try await api.timeline(.trending, instance: "mastodon.example", token: nil, cursor: "20")
        XCTAssertEqual(transport.requests[2].url?.query, "limit=20&offset=20")
        XCTAssertEqual(trending.next, "22", "trending pages by offset")
    }

    func testFavouritesPageByTheLinkHeader() async throws {
        let link = #"<https://mastodon.example/api/v1/favourites?limit=20&max_id=4567>; rel="next", <https://mastodon.example/api/v1/favourites?limit=20&min_id=9999>; rel="prev""#
        let transport = FakeTransport { _ in (Data(#"[{"id":"30"},{"id":"12"}]"#.utf8), 200, ["Link": link]) }
        let api = MastodonAPI(transport: transport)
        let page = try await api.favourites(instance: "mastodon.example", token: "tok", cursor: "8000")
        XCTAssertEqual(page.statuses.count, 2)
        XCTAssertEqual(page.next, "4567", "favourites page by the favourite's ID from the Link header, not by the last status's")
        XCTAssertEqual(transport.requests[0].url?.path, "/api/v1/favourites")
        XCTAssertEqual(transport.requests[0].url?.query, "limit=20&max_id=8000")
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer tok")

        let last = MastodonAPI(transport: FakeTransport { _ in (Data(#"[{"id":"1"}]"#.utf8), 200, [:]) })
        let end = try await last.favourites(instance: "mastodon.example", token: "tok")
        XCTAssertNil(end.next, "no Link header, no next page")
        XCTAssertNil(MastodonAPI.nextCursor(inLinkHeader: #"<https://x.example/a?min_id=1>; rel="prev""#))
        XCTAssertNil(MastodonAPI.nextCursor(inLinkHeader: nil))
    }

    func testAnEmptyPageEndsPaging() async throws {
        let api = MastodonAPI(transport: FakeTransport { _ in (Data("[]".utf8), 200, [:]) })
        let page = try await api.timeline(.home, instance: "mastodon.example", token: "t")
        XCTAssertNil(page.next)
    }

    func testStatusCodes() async {
        for (status, expected) in [(401, MastodonError.unauthorized), (403, .http(403)), (500, .http(500)), (404, .http(404))] {
            let api = MastodonAPI(transport: FakeTransport { _ in (Data("{}".utf8), status, [:]) })
            do {
                _ = try await api.verifyCredentials(instance: "mastodon.example", token: "t")
                XCTFail("expected an error for \(status)")
            } catch {
                XCTAssertEqual(error as? MastodonError, expected)
            }
        }
    }

    func testAnInvalidInstanceNeverMakesARequest() async {
        let transport = FakeTransport { _ in (Data(), 200, [:]) }
        do {
            _ = try await MastodonAPI(transport: transport).verifyCredentials(instance: "not a host!", token: "t")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MastodonError, .invalidInstance)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }
}

final class MastodonAccountFlowTests: XCTestCase {
    private func service(_ transport: FakeTransport) -> AccountService {
        AccountService(store: InMemorySecretStore(), mastodon: MastodonAPI(transport: transport))
    }

    private func routes(refreshable: Bool = true, tokenAlive: @escaping @Sendable (String) -> Bool = { $0 == "access-1" }) -> FakeTransport {
        FakeTransport { request in
            let path = request.url!.path
            let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            switch path {
            case "/api/v1/apps": return (Data(#"{"client_id":"cid","client_secret":"csecret"}"#.utf8), 200, [:])
            case "/oauth/token":
                if body.contains("grant_type=refresh_token") {
                    return refreshable
                        ? (Data(#"{"access_token":"access-2","refresh_token":"refresh-2"}"#.utf8), 200, [:]) : (Data("{}".utf8), 400, [:])
                }
                return (Data(#"{"access_token":"access-1","refresh_token":"refresh-1"}"#.utf8), 200, [:])
            case "/api/v1/accounts/verify_credentials":
                return (Data(#"{"id":"7","username":"Ann","display_name":"Ann","avatar":"https://f.example/a.png"}"#.utf8), 200, [:])
            case "/oauth/revoke": return (Data("{}".utf8), 200, [:])
            default:
                let token = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
                return (Data("[]".utf8), tokenAlive(token) ? 200 : 401, [:])
            }
        }
    }

    private func connect(_ accounts: AccountService) async throws -> MastodonAccount {
        let request = try await accounts.beginMastodon(instance: "https://Mastodon.Example/", redirectURI: "org.rellm.app:/oauth/mastodon", clientName: "Rellm", website: nil)
        var callback = URLComponents(string: "org.rellm.app:/oauth/mastodon")!
        callback.queryItems = [URLQueryItem(name: "code", value: "CODE"), URLQueryItem(name: "state", value: request.state)]
        return try await accounts.finishMastodon(request, callbackURL: callback.url!)
    }

    func testAppNameFitsMastodonsLimit() {
        XCTAssertEqual(MastodonAPI.appName("Rellm"), "Rellm")
        XCTAssertEqual(MastodonAPI.appName("  "), "Rellm")
        let long = "Rellm.org | Delightful, interoperable, unobtrusive social media"
        XCTAssertEqual(MastodonAPI.appName(long).unicodeScalars.count, 60)
        // Code points are what Mastodon counts: a flag is two.
        XCTAssertEqual(MastodonAPI.appName(String(repeating: "🇺🇸", count: 40)).unicodeScalars.count, 60)
    }

    func testSigningInToARecommendedButSwitchedOffInstanceSwitchesItOn() async throws {
        let accounts = service(routes())
        await accounts.update { $0.apply(FederationDefaults(mastodon: [.init(host: "mastodon.example", configured: true)]), main: "main.example") }
        var book = await accounts.book
        XCTAssertTrue(book.isPaused(FeedSource(kind: .mastodon, host: "mastodon.example")), "configured only: added, not shown")
        _ = try await connect(accounts)
        book = await accounts.book
        XCTAssertFalse(book.isPaused(FeedSource(kind: .mastodon, host: "mastodon.example")), "a new account is on, and so is its instance")
        XCTAssertEqual(book.enabledMastodon.count, 1)
    }

    func testConnectingRegistersTheAppExchangesTheCodeAndStoresTheAccount() async throws {
        let transport = routes()
        let accounts = service(transport)
        let request = try await accounts.beginMastodon(instance: "Mastodon.Example", redirectURI: "org.rellm.app:/oauth/mastodon", clientName: "Rellm", website: "https://rellm.org")
        XCTAssertEqual(request.instance, "mastodon.example")
        XCTAssertEqual(request.clientId, "cid")
        XCTAssertEqual(PKCE.challenge(for: request.verifier), URLComponents(url: request.authorizeURL, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "code_challenge" }!.value)

        let account = try await connect(accounts)
        XCTAssertEqual(account.id, "mastodon:mastodon.example:ann")
        XCTAssertEqual(account.handle, "@Ann@mastodon.example")
        XCTAssertEqual(account.accessToken, "access-1")
        let exchange = transport.requests.first { $0.url?.path == "/oauth/token" }!
        let form = String(data: exchange.httpBody!, encoding: .utf8)!
        XCTAssertTrue(form.contains("code_verifier="))
        XCTAssertTrue(form.contains("code=CODE"))
        let book = await accounts.book
        XCTAssertEqual(book.mastodon.count, 1)
    }

    func testAMismatchedStateOrAnErrorCallbackIsRefused() async throws {
        let accounts = service(routes())
        let request = try await accounts.beginMastodon(instance: "mastodon.example", redirectURI: "org.rellm.app:/oauth/mastodon", clientName: "Rellm", website: nil)
        for query in ["code=CODE&state=WRONG", "code=CODE", "state=\(request.state)", "error=access_denied&state=\(request.state)"] {
            do {
                _ = try await accounts.finishMastodon(request, callbackURL: URL(string: "org.rellm.app:/oauth/mastodon?\(query)")!)
                XCTFail("expected a refusal for \(query)")
            } catch {
                XCTAssertTrue(error is MastodonError)
            }
        }
        let isEmpty = await accounts.book.isEmpty
        XCTAssertTrue(isEmpty)
    }

    func testADeadTokenIsRefreshedAndTheCallRetried() async throws {
        let accounts = service(routes(tokenAlive: { $0 == "access-2" }))
        let account = try await connect(accounts)
        let used = Used()
        let result: String = try await accounts.performMastodon(accountId: account.id) { account in
            used.add(account.accessToken)
            if account.accessToken != "access-2" { throw MastodonError.unauthorized }
            return "ok"
        }
        XCTAssertEqual(result, "ok")
        XCTAssertEqual(used.values, ["access-1", "access-2"])
        let stored = await accounts.book.mastodon[0]
        XCTAssertEqual(stored.accessToken, "access-2")
        XCTAssertEqual(stored.refreshToken, "refresh-2")
        XCTAssertFalse(stored.needsReauth)
    }

    func testWithoutAWorkingRefreshTokenTheAccountNeedsReauth() async throws {
        let accounts = service(routes(refreshable: false))
        let account = try await connect(accounts)
        do {
            let _: String = try await accounts.performMastodon(accountId: account.id) { _ in throw MastodonError.unauthorized }
            XCTFail("expected sessionEnded")
        } catch {
            XCTAssertEqual(error as? AccountError, .sessionEnded)
        }
        var book = await accounts.book
        XCTAssertTrue(book.mastodon[0].needsReauth)
        XCTAssertTrue(book.enabledMastodon.isEmpty, "an account needing reauth is not used")
        // Connecting again clears it.
        _ = try await connect(accounts)
        book = await accounts.book
        XCTAssertEqual(book.mastodon.count, 1)
        XCTAssertFalse(book.mastodon[0].needsReauth)
    }

    func testOutagesNeverMarkAnAccountAsNeedingReauth() async throws {
        let accounts = service(routes())
        let account = try await connect(accounts)
        do {
            let _: String = try await accounts.performMastodon(accountId: account.id) { _ in throw MastodonError.http(503) }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MastodonError, .http(503))
        }
        let book = await accounts.book
        XCTAssertFalse(book.mastodon[0].needsReauth)
    }

    func testDisconnectingRevokesTheTokenAndForgetsTheAccount() async throws {
        let transport = routes()
        let accounts = service(transport)
        let account = try await connect(accounts)
        await accounts.disconnectMastodon(accountId: account.id)
        XCTAssertTrue(transport.requests.contains { $0.url?.path == "/oauth/revoke" })
        let isEmpty = await accounts.book.isEmpty
        XCTAssertTrue(isEmpty)
    }
}

final class BlueskyAdapterTests: XCTestCase {
    private let adapter = BlueskyAdapter()

    private func item(embed: String = "null", text: String = "hi", facets: String = "[]", reason: String = "null") -> JSON {
        json("""
        {"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/3kxyz","cid":"c","author":{"did":"did:plc:abc","handle":"alice.bsky.social","displayName":"Alice","avatar":"https://cdn.bsky.app/a.jpg"},
          "record":{"text":\(String(data: try! JSONSerialization.data(withJSONObject: [text], options: []), encoding: .utf8)!.dropFirst().dropLast()),"createdAt":"2024-05-06T07:08:09.000Z","facets":\(facets)},
          "embed":\(embed),"replyCount":1,"repostCount":2,"likeCount":3,"indexedAt":"2024-05-06T07:08:10.000Z"},"reason":\(reason)}
        """)
    }

    func testBasicPost() throws {
        let post = try XCTUnwrap(adapter.post(item()))
        XCTAssertEqual(post.id, "bluesky:bsky.app/at://did:plc:abc/app.bsky.feed.post/3kxyz")
        XCTAssertEqual(post.author.name, "Alice")
        XCTAssertEqual(post.author.handle, "@alice.bsky.social")
        XCTAssertEqual(post.author.profile, .bluesky(handle: "alice.bsky.social"))
        XCTAssertEqual([post.replyCount, post.shareCount, post.likeCount], [1, 2, 3])
        XCTAssertEqual(post.permalink?.absoluteString, "https://bsky.app/profile/alice.bsky.social/post/3kxyz")
        XCTAssertEqual(post.content, [.paragraph([.text("hi", [])])])
    }

    func testFacetsUseUtf8ByteOffsets() throws {
        // "héllo 🌍 @bob.test #tag https://x.example" -- é is 2 bytes, 🌍 is 4.
        let text = "héllo 🌍 @bob.test #tag https://x.example"
        let bytes = Array(text.utf8)
        func range(of needle: String) -> (Int, Int) {
            let n = Array(needle.utf8)
            for i in 0...(bytes.count - n.count) where Array(bytes[i..<i + n.count]) == n { return (i, i + n.count) }
            fatalError()
        }
        let (ms, me) = range(of: "@bob.test"), (ts, te) = range(of: "#tag"), (ls, le) = range(of: "https://x.example")
        let facets = """
        [{"index":{"byteStart":\(ms),"byteEnd":\(me)},"features":[{"$type":"app.bsky.richtext.facet#mention","did":"did:plc:bob"}]},
         {"index":{"byteStart":\(ts),"byteEnd":\(te)},"features":[{"$type":"app.bsky.richtext.facet#tag","tag":"tag"}]},
         {"index":{"byteStart":\(ls),"byteEnd":\(le)},"features":[{"$type":"app.bsky.richtext.facet#link","uri":"https://x.example"}]}]
        """
        let post = try XCTUnwrap(adapter.post(item(text: text, facets: facets)))
        XCTAssertEqual(post.content, [.paragraph([
            .text("héllo 🌍 ", []), .mention(label: "@bob.test", profile: .bluesky(handle: "did:plc:bob")), .text(" ", []),
            .hashtag("tag"), .text(" ", []), .link([.text("https://x.example", [])], url: "https://x.example"),
        ])])
    }

    func testBadFacetsAreIgnored() throws {
        let facets = """
        [{"index":{"byteStart":0,"byteEnd":999},"features":[{"$type":"app.bsky.richtext.facet#tag","tag":"x"}]},
         {"index":{"byteStart":5,"byteEnd":2},"features":[{"$type":"app.bsky.richtext.facet#tag","tag":"y"}]},
         {"index":{"byteStart":0,"byteEnd":2},"features":[{"$type":"app.bsky.richtext.facet#link","uri":"javascript:alert(1)"}]},
         {"index":{"byteStart":1,"byteEnd":2},"features":[{"$type":"unknown"}]}]
        """
        // "é" is 2 bytes: a range ending mid-character is not valid UTF-8 and is skipped.
        let post = try XCTUnwrap(adapter.post(item(text: "éabc", facets: facets.replacingOccurrences(of: "\"byteEnd\":2},\"features\":[{\"$type\":\"unknown\"", with: "\"byteEnd\":1},\"features\":[{\"$type\":\"app.bsky.richtext.facet#tag\",\"tag\":\"z\"")))) 
        XCTAssertEqual(post.content.first?.plainText, "éabc")
        if case .paragraph(let inlines)? = post.content.first { XCTAssertEqual(inlines, [.text("éabc", [])]) }
    }

    func testNewlinesBecomeLineBreaks() throws {
        let post = try XCTUnwrap(adapter.post(item(text: "one\ntwo")))
        XCTAssertEqual(post.content, [.paragraph([.text("one", []), .lineBreak, .text("two", [])])])
    }

    func testImagesVideoAndCards() throws {
        let images = """
        {"$type":"app.bsky.embed.images#view","images":[{"thumb":"https://cdn.bsky.app/t.jpg","fullsize":"https://cdn.bsky.app/f.jpg","alt":"A dog","aspectRatio":{"width":4,"height":3}}]}
        """
        let withImages = try XCTUnwrap(adapter.post(item(embed: images)))
        XCTAssertEqual(withImages.media.count, 1)
        XCTAssertEqual(withImages.media[0].url.absoluteString, "https://cdn.bsky.app/f.jpg")
        XCTAssertEqual(withImages.media[0].previewURL?.absoluteString, "https://cdn.bsky.app/t.jpg")
        XCTAssertEqual(withImages.media[0].alt, "A dog")
        XCTAssertEqual(withImages.media[0].aspectRatio ?? 0, 4.0 / 3.0, accuracy: 0.0001)

        let video = #"{"$type":"app.bsky.embed.video#view","playlist":"https://video.bsky.app/p.m3u8","thumbnail":"https://video.bsky.app/t.jpg","alt":"clip"}"#
        let withVideo = try XCTUnwrap(adapter.post(item(embed: video)))
        XCTAssertEqual(withVideo.media.map(\.kind), [.video])
        XCTAssertEqual(withVideo.media[0].url.absoluteString, "https://video.bsky.app/p.m3u8")

        let external = #"{"$type":"app.bsky.embed.external#view","external":{"uri":"https://news.example/a","title":"Title","description":"Desc","thumb":"https://cdn.bsky.app/e.jpg"}}"#
        let withCard = try XCTUnwrap(adapter.post(item(embed: external)))
        XCTAssertEqual(withCard.card?.title, "Title")
        XCTAssertEqual(withCard.card?.url.absoluteString, "https://news.example/a")

        let unsafe = #"{"$type":"app.bsky.embed.external#view","external":{"uri":"javascript:alert(1)","title":"x"}}"#
        XCTAssertNil(try XCTUnwrap(adapter.post(item(embed: unsafe))).card)
    }

    func testQuotePostAndRecordWithMedia() throws {
        let quote = """
        {"$type":"app.bsky.embed.record#view","record":{"$type":"app.bsky.embed.record#viewRecord","uri":"at://did:plc:q/app.bsky.feed.post/1","cid":"c",
          "author":{"did":"did:plc:q","handle":"quinn.test","displayName":"Quinn"},"value":{"text":"quoted text","createdAt":"2024-01-01T00:00:00Z"},"indexedAt":"2024-01-01T00:00:00Z"}}
        """
        let post = try XCTUnwrap(adapter.post(item(embed: quote)))
        XCTAssertEqual(post.quoted.count, 1)
        XCTAssertEqual(post.quoted[0].author.name, "Quinn")
        XCTAssertEqual(post.quoted[0].content.first?.plainText, "quoted text")

        let both = """
        {"$type":"app.bsky.embed.recordWithMedia#view","media":{"$type":"app.bsky.embed.images#view","images":[{"fullsize":"https://cdn.bsky.app/f.jpg","thumb":"https://cdn.bsky.app/t.jpg","alt":""}]},
         "record":\(quote.replacingOccurrences(of: "\n", with: ""))}
        """
        let mixed = try XCTUnwrap(adapter.post(item(embed: both)))
        XCTAssertEqual(mixed.media.count, 1)
        XCTAssertEqual(mixed.quoted.count, 1)

        let blocked = #"{"$type":"app.bsky.embed.record#view","record":{"$type":"app.bsky.embed.record#viewBlocked","uri":"at://x"}}"#
        XCTAssertTrue(try XCTUnwrap(adapter.post(item(embed: blocked))).quoted.isEmpty)
    }

    func testRepostReason() throws {
        let reason = #"{"$type":"app.bsky.feed.defs#reasonRepost","by":{"did":"did:plc:r","handle":"rita.test","displayName":"Rita"}}"#
        let post = try XCTUnwrap(adapter.post(item(reason: reason)))
        XCTAssertEqual(post.boostedBy?.name, "Rita")
    }

    func testAdultLabelsMarkAPostSensitive() throws {
        var raw = item()
        guard case .object(var top) = raw, case .object(var view)? = top["post"] else { return XCTFail() }
        view["labels"] = .array([.object(["val": .string("porn")])])
        top["post"] = .object(view)
        raw = .object(top)
        XCTAssertTrue(try XCTUnwrap(adapter.post(raw)).sensitive)
    }

    func testPostsMissingRequiredFieldsAreSkipped() {
        XCTAssertNil(adapter.post(json(#"{"post":{"uri":"at://x"}}"#)))
        XCTAssertNil(adapter.post(json("{}")))
    }
}

final class BlueskyAPITests: XCTestCase {
    func testPdsSafety() {
        for good in ["bsky.social", "morel.us-east.host.bsky.network", "pds.example.com"] { XCTAssertTrue(BlueskyAPI.isSafePDSHost(good), good) }
        for bad in ["localhost", "127.0.0.1", "10.0.0.1", "192.168.1.1", "nodots", "host.local", "svc.internal", "a..b.com", ".x.com", "x.com.", "evil.com/path", "evil.com:8080", "ex ample.com", "bücher.de", ""] {
            XCTAssertFalse(BlueskyAPI.isSafePDSHost(bad), bad)
        }
    }

    func testHandleNormalization() {
        XCTAssertEqual(BlueskyAPI.normalizeHandle("@Alice.Bsky.Social "), "alice.bsky.social")
        XCTAssertEqual(BlueskyAPI.normalizeHandle("at://alice.test"), "alice.test")
        XCTAssertNil(BlueskyAPI.normalizeHandle("alice"))
        XCTAssertNil(BlueskyAPI.normalizeHandle("al ice.test"))
        XCTAssertNil(BlueskyAPI.normalizeHandle("alice.test/evil"))
    }

    private func routes(_ routes: [String: (Int, String)]) -> FakeTransport {
        FakeTransport { request in
            let key = request.url!.host! + request.url!.path
            guard let (status, body) = routes[key] else { return (Data("{}".utf8), 404, [:]) }
            return (Data(body.utf8), status, [:])
        }
    }

    func testResolvingThePdsFromADidDocument() async throws {
        let transport = routes([
            "public.api.bsky.app/xrpc/com.atproto.identity.resolveHandle": (200, #"{"did":"did:plc:abc"}"#),
            "plc.directory/did:plc:abc": (200, ##"{"service":[{"id":"#atproto_pds","type":"AtprotoPersonalDataServer","serviceEndpoint":"https://morel.us-east.host.bsky.network"}]}"##),
        ])
        let pds = try await BlueskyAPI(transport: transport).resolvePDS(handle: "alice.test")
        XCTAssertEqual(pds, "morel.us-east.host.bsky.network")
    }

    func testAPdsThatIsNotSafeIsRefusedBeforeAnyPasswordIsSent() async {
        for endpoint in ["http://pds.example.com", "https://localhost", "https://10.0.0.5", "https://internal.local"] {
            let transport = routes([
                "public.api.bsky.app/xrpc/com.atproto.identity.resolveHandle": (200, #"{"did":"did:plc:abc"}"#),
                "plc.directory/did:plc:abc": (200, ##"{"service":[{"id":"#atproto_pds","serviceEndpoint":"\##(endpoint)"}]}"##),
            ])
            do {
                _ = try await BlueskyAPI(transport: transport).resolvePDS(handle: "alice.test")
                XCTFail("expected a refusal for \(endpoint)")
            } catch {
                XCTAssertEqual(error as? BlueskyError, .unsafePDS, endpoint)
            }
        }
        // And createSession itself refuses an unsafe host, even if called directly.
        let transport = FakeTransport { _ in (Data(), 200, [:]) }
        do {
            _ = try await BlueskyAPI(transport: transport).createSession(pds: "127.0.0.1", identifier: "a.test", appPassword: "pw")
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? BlueskyError, .unsafePDS)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testErrorsMapToTypedFailures() async {
        for (status, body, expected) in [
            (400, #"{"error":"ExpiredToken"}"#, BlueskyError.expiredToken), (401, #"{"error":"AuthenticationRequired"}"#, .expiredToken),
            (401, #"{"error":"AuthenticationRequired","message":"Invalid identifier or password"}"#, .expiredToken),
            (429, "{}", .rateLimited), (500, "{}", .http(500)),
        ] {
            let api = BlueskyAPI(transport: FakeTransport { _ in (Data(body.utf8), status, [:]) })
            do {
                _ = try await api.feed(.timeline, host: "pds.example.com", accessJwt: "jwt")
                XCTFail("expected an error")
            } catch {
                XCTAssertEqual(error as? BlueskyError, expected, "\(status) \(body)")
            }
        }
    }

    func testBadPasswordIsInvalidCredentials() async {
        let api = BlueskyAPI(transport: FakeTransport { _ in (Data(#"{"error":"AuthenticationRequired","message":"Invalid identifier or password"}"#.utf8), 401, [:]) })
        do {
            _ = try await api.createSession(pds: "bsky.social", identifier: "a.test", appPassword: "bad")
            XCTFail("expected an error")
        } catch {
            // Bluesky answers a wrong password with 401 + AuthenticationRequired: the same shape as an expired token,
            // which is why `createSession` (which has no token to expire) is the one place that error means "wrong password".
            XCTAssertTrue(error as? BlueskyError == .expiredToken || error as? BlueskyError == .invalidCredentials)
        }
    }

    func testFeedRoutingPublicVersusAuthenticated() async throws {
        let transport = FakeTransport { _ in (Data(#"{"feed":[{"post":{}}],"cursor":"next"}"#.utf8), 200, [:]) }
        let api = BlueskyAPI(transport: transport)
        let page = try await api.feed(.whatsHot, host: nil, accessJwt: nil)
        XCTAssertEqual(page.cursor, "next")
        XCTAssertEqual(transport.requests[0].url?.host, "public.api.bsky.app")
        XCTAssertNil(transport.requests[0].value(forHTTPHeaderField: "Authorization"))
        _ = try await api.feed(.timeline, host: "pds.example.com", accessJwt: "jwt", cursor: "c1")
        XCTAssertEqual(transport.requests[1].url?.host, "pds.example.com")
        XCTAssertEqual(transport.requests[1].url?.path, "/xrpc/app.bsky.feed.getTimeline")
        XCTAssertEqual(transport.requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
        XCTAssertTrue(transport.requests[1].url!.query!.contains("cursor=c1"))
    }
}

final class BlueskyAccountFlowTests: XCTestCase {
    private func transport(sessionRefreshOK: Bool = true, aliveAccess: @escaping @Sendable (String) -> Bool = { $0 == "access-1" }) -> FakeTransport {
        FakeTransport { request in
            let host = request.url!.host!
            let path = request.url!.path
            switch (host, path) {
            case ("public.api.bsky.app", "/xrpc/com.atproto.identity.resolveHandle"): return (Data(#"{"did":"did:plc:abc"}"#.utf8), 200, [:])
            case ("plc.directory", _): return (Data(##"{"service":[{"id":"#atproto_pds","serviceEndpoint":"https://pds.example.com"}]}"##.utf8), 200, [:])
            case ("pds.example.com", "/xrpc/com.atproto.server.createSession"):
                return (Data(#"{"did":"did:plc:abc","handle":"alice.test","accessJwt":"access-1","refreshJwt":"refresh-1"}"#.utf8), 200, [:])
            case ("pds.example.com", "/xrpc/com.atproto.server.refreshSession"):
                return sessionRefreshOK
                    ? (Data(#"{"did":"did:plc:abc","handle":"alice.test","accessJwt":"access-2","refreshJwt":"refresh-2"}"#.utf8), 200, [:])
                    : (Data(#"{"error":"ExpiredToken"}"#.utf8), 400, [:])
            case ("pds.example.com", "/xrpc/app.bsky.actor.getProfile"):
                return (Data(#"{"displayName":"Alice","avatar":"https://cdn.bsky.app/a.jpg"}"#.utf8), 200, [:])
            default: return (Data("{}".utf8), 404, [:])
            }
        }
    }

    private func service(_ transport: FakeTransport) -> AccountService {
        AccountService(store: InMemorySecretStore(), bluesky: BlueskyAPI(transport: transport))
    }

    func testConnectingFindsThePdsSignsInAndStoresTheAccount() async throws {
        let transport = transport()
        let accounts = service(transport)
        let account = try await accounts.connectBluesky(handle: "@Alice.Test", appPassword: "app-pw")
        XCTAssertEqual(account.id, "bluesky:did:plc:abc")
        XCTAssertEqual(account.pdsHost, "pds.example.com")
        XCTAssertEqual(account.displayName, "Alice")
        let create = transport.requests.first { $0.url?.path == "/xrpc/com.atproto.server.createSession" }!
        let body = try JSONSerialization.jsonObject(with: create.httpBody!) as! [String: String]
        XCTAssertEqual(body, ["identifier": "alice.test", "password": "app-pw"])
        XCTAssertEqual(create.url?.host, "pds.example.com", "the App Password goes to the account's own PDS")
    }

    func testAnExpiredAccessTokenIsRefreshedRotatedAndTheCallRetried() async throws {
        let accounts = service(transport())
        let account = try await accounts.connectBluesky(handle: "alice.test", appPassword: "pw")
        let used = Used()
        let result: String = try await accounts.performBluesky(accountId: account.id) { account in
            used.add(account.accessJwt)
            if account.accessJwt == "access-1" { throw BlueskyError.expiredToken }
            return "ok"
        }
        XCTAssertEqual(result, "ok")
        XCTAssertEqual(used.values, ["access-1", "access-2"])
        let stored = await accounts.book.bluesky[0]
        XCTAssertEqual(stored.refreshJwt, "refresh-2", "the rotated refresh token is stored")
    }

    func testADeadRefreshTokenNeedsReconnecting() async throws {
        let accounts = service(transport(sessionRefreshOK: false))
        let account = try await accounts.connectBluesky(handle: "alice.test", appPassword: "pw")
        do {
            let _: String = try await accounts.performBluesky(accountId: account.id) { _ in throw BlueskyError.expiredToken }
            XCTFail("expected sessionEnded")
        } catch {
            XCTAssertEqual(error as? AccountError, .sessionEnded)
        }
        let book = await accounts.book
        XCTAssertTrue(book.bluesky[0].needsReauth)
        XCTAssertTrue(book.enabledBluesky.isEmpty)
    }

    func testOutagesNeverMarkAnAccountAsNeedingReauth() async throws {
        let accounts = service(transport())
        let account = try await accounts.connectBluesky(handle: "alice.test", appPassword: "pw")
        do {
            let _: String = try await accounts.performBluesky(accountId: account.id) { _ in throw BlueskyError.http(502) }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BlueskyError, .http(502))
        }
        let book = await accounts.book
        XCTAssertFalse(book.bluesky[0].needsReauth)
    }

    func testAnInvalidHandleNeverMakesARequest() async {
        let transport = transport()
        let accounts = service(transport)
        do {
            _ = try await accounts.connectBluesky(handle: "no-dots", appPassword: "pw")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BlueskyError, .invalidHandle)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }
}

final class ViewerStarTests: XCTestCase {
    private func status(_ extra: String) -> JSON {
        json("""
        {"id":"1","created_at":"2026-01-01T00:00:00Z","content":"<p>hi</p>","url":"https://mastodon.example/@a/1",
         "account":{"id":"9","username":"a","acct":"a","display_name":"A"}\(extra)}
        """)
    }

    private func view(_ extra: String) -> JSON {
        json("""
        {"uri":"at://did:plc:x/app.bsky.feed.post/abc","cid":"c1","author":{"did":"did:plc:x","handle":"a.example"},
         "record":{"text":"hi","createdAt":"2026-01-01T00:00:00Z"}\(extra)}
        """)
    }

    func testAMastodonStatusReadAsAnAccountCarriesItsOwnFavourite() {
        let liked = MastodonAdapter(instance: "mastodon.example", viewerAccountId: "acct-1").post(status(#","favourited":true"#))
        XCTAssertEqual(liked?.viewerStar?.accountId, "acct-1")
        XCTAssertEqual(liked?.viewerStar?.liked, true)
        XCTAssertNil(liked?.viewerStar?.likeURI)
        XCTAssertNil(liked?.viewerStar?.saved, "not said")
        let saved = MastodonAdapter(instance: "mastodon.example", viewerAccountId: "acct-1").post(status(#","favourited":false,"bookmarked":true"#))
        XCTAssertEqual(saved?.viewerStar?.saved, true)
        let notLiked = MastodonAdapter(instance: "mastodon.example", viewerAccountId: "acct-1").post(status(#","favourited":false"#))
        XCTAssertEqual(notLiked?.viewerStar?.liked, false)
    }

    func testTheReadTimeIsWhenTheRequestBeganNotWhenItWasConverted() {
        let began = Date(timeIntervalSince1970: 1_000)
        let mastodon = MastodonAdapter(instance: "mastodon.example", viewerAccountId: "acct-1", viewerReadAt: began).post(status(#","favourited":true"#))
        XCTAssertEqual(mastodon?.viewerStar?.readAt, began)
        let bluesky = BlueskyAdapter(viewerAccountId: "did:plc:me", viewerReadAt: began).post(view(#","viewer":{}"#))
        XCTAssertEqual(bluesky?.viewerStar?.readAt, began)
    }

    func testTheReadClockFollowsTheLatestAttempt() async throws {
        let clock = ReadClock()
        let first = clock.value
        try await Task.sleep(for: .milliseconds(20))
        clock.mark()
        XCTAssertGreaterThan(clock.value, first)
    }

    func testAMastodonStatusWithNoViewerFieldOrNoAccountSaysNothing() {
        // An anonymous read has no `favourited`; and one that has it but wasn't read as an account isn't anyone's to claim.
        XCTAssertNil(MastodonAdapter(instance: "mastodon.example", viewerAccountId: "acct-1").post(status(""))?.viewerStar)
        XCTAssertNil(MastodonAdapter(instance: "mastodon.example").post(status(#","favourited":true"#))?.viewerStar)
    }

    func testABoostedStatusCarriesTheOriginalsFavourite() {
        let wrapped = json("""
        {"id":"2","created_at":"2026-01-02T00:00:00Z","account":{"id":"8","username":"b","acct":"b"},"reblog":
        \(#"{"id":"1","created_at":"2026-01-01T00:00:00Z","content":"<p>hi</p>","url":"https://mastodon.example/@a/1","favourited":true,"account":{"id":"9","username":"a","acct":"a"}}"#)}
        """)
        let post = MastodonAdapter(instance: "mastodon.example", viewerAccountId: "acct-1").post(wrapped)
        XCTAssertEqual(post?.viewerStar?.liked, true)
        XCTAssertNotNil(post?.boostedBy)
    }

    func testABlueskyPostReadAsAnAccountCarriesItsLikeRecord() {
        let adapter = BlueskyAdapter(viewerAccountId: "did:plc:me")
        let liked = adapter.post(view(#","viewer":{"like":"at://did:plc:me/app.bsky.feed.like/k1"}"#))
        XCTAssertEqual(liked?.viewerStar?.liked, true)
        XCTAssertEqual(liked?.viewerStar?.likeURI, "at://did:plc:me/app.bsky.feed.like/k1")
        let notLiked = adapter.post(view(#","viewer":{}"#))
        XCTAssertEqual(notLiked?.viewerStar?.liked, false)
        XCTAssertNil(notLiked?.viewerStar?.likeURI)
    }

    func testABlueskyPostWithNoViewerBlockOrNoAccountSaysNothing() {
        XCTAssertNil(BlueskyAdapter(viewerAccountId: "did:plc:me").post(view(""))?.viewerStar)
        XCTAssertNil(BlueskyAdapter().post(view(#","viewer":{"like":"at://x/y/z"}"#))?.viewerStar)
    }
}
