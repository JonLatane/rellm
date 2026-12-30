import XCTest

@testable import RellmCore

/// The media editor's rules (the Elm `MediaViewerPanelTests`, Android's `MediaEditTests`).
final class MediaEditTests: XCTestCase {
    private func media(_ type: String, _ sizes: [(Rellm_MediaConversion, UInt64)] = [(.original, 100)], _ edit: (inout Rellm_Media) -> Void = { _ in }) -> Rellm_Media {
        var media = Rellm_Media()
        media.id = "m1"
        media.visibility = .serverPublic
        media.sizes = sizes.map { conversion, bytes in
            var size = Rellm_MediaSize()
            size.conversion = conversion
            size.contentType = type
            size.sizeBytes = bytes
            return size
        }
        edit(&media)
        return media
    }

    func testMusicalKeys() {
        for key in ["C#m", "DbM", "Db", "F", "Am", "B♭-", "F♯m", "E♭\u{FE0F}M", "C＃", "D﹟m", "B", "Bb"] { XCTAssertTrue(MediaDraft.isValidKey(key), key) }
        for key in ["", "H", "am", "db", "C##", "Cbb", "C♮", "A𝄪", "G𝄫m", "Dbb", "F♯♯", "Cmm", "C minor", " C", "C ", "Cx", "H#", "#C", "m", "C#M7"] {
            XCTAssertFalse(MediaDraft.isValidKey(key), key)
        }
    }

    func testTempos() {
        XCTAssertEqual(MediaDraft.parseBpm(" 127.5 "), 127.5)
        XCTAssertEqual(MediaDraft.parseBpm("127,5"), 127.5)
        XCTAssertEqual(MediaDraft.parseBpm("999"), 999)
        for bad in ["0", "-5", "1000", "fast", "", "0x10", "nan", "inf", "1.2.3"] { XCTAssertNil(MediaDraft.parseBpm(bad), bad) }
        XCTAssertEqual(MediaDraft.formatBpm(120), "120")
        XCTAssertEqual(MediaDraft.formatBpm(127.5), "127.5")
        XCTAssertEqual(MediaDraft.formatBpm(93.33333), "93.333")
    }

    func testFieldErrorsAreForAudioOnly() {
        var track = MediaDraft(media("audio/mpeg"))
        track.set(.startBpm, "fast")
        track.set(.startKey, "H")
        track.set(.minBpm, "130")
        track.set(.maxBpm, "120")
        XCTAssertEqual(Set(track.fieldErrors.keys), [.startBpm, .startKey, .minBpm])
        track.set(.startBpm, "")
        track.set(.startKey, " F♯m ")
        track.set(.minBpm, "110")
        XCTAssertTrue(track.fieldErrors.isEmpty)
        XCTAssertTrue(MediaDraft(media("video/mp4")).fieldErrors.isEmpty)
    }

    func testOnlyOneBlankCreditIsShown() {
        var photo = MediaDraft(media("image/png") { $0.metadata.artist = "Ada" })
        XCTAssertEqual(photo.shownFields, [.artist])
        XCTAssertFalse(photo.addableFields.contains(.startBpm), "tempo is for audio")
        photo.open(.composer)
        XCTAssertEqual(photo.shownFields, [.artist, .composer])
        photo.open(.album)
        XCTAssertEqual(photo.shownFields, [.artist, .album], "the one left blank is replaced")
        photo.set(.album, "Notes")
        photo.set(.artist, "")
        XCTAssertEqual(photo.shownFields, [.artist, .album], "an emptied field stays to be typed in again")
        XCTAssertTrue(MediaDraft(media("audio/mpeg")).addableFields.contains(.endKey))
    }

    func testARequestKeepsWhatTheEditorDoesNotShow() {
        // An image's cover art and video time mean nothing to its editor, but `UpdateMedia` replaces all of the metadata.
        var photo = MediaDraft(media("image/png") {
            $0.metadata.coverArtMediaID = "c1"
            $0.metadata.startBpm = 120
            $0.metadata.unlicensedPreviewStartMs = 5
            $0.metadata.artist = "Ada"
        })
        XCTAssertFalse(photo.hasChanges)
        photo.name = "  Sunset "
        photo.set(.artist, " ")
        photo.set(.director, " Grace ")
        XCTAssertTrue(photo.hasChanges)
        let request = photo.request
        XCTAssertEqual(request.id, "m1")
        XCTAssertEqual(request.name, "Sunset")
        XCTAssertFalse(request.hasDescription_p)
        XCTAssertEqual(request.visibility, .serverPublic)
        XCTAssertEqual(request.metadata.coverArtMediaID, "c1")
        XCTAssertEqual(request.metadata.startBpm, 120)
        XCTAssertFalse(request.metadata.hasUnlicensedPreviewStartMs, "refused by the server on an image")
        XCTAssertFalse(request.metadata.hasArtist)
        XCTAssertEqual(request.metadata.director, "Grace")
        XCTAssertTrue(request.sizes.isEmpty)
    }

    func testAVisibilityTheEditorDoesNotKnowIsLeftAlone() {
        let odd = MediaDraft(media("image/png") { $0.visibility = .direct })
        XCTAssertNil(odd.visibility)
        XCTAssertEqual(odd.request.visibility, .unknown)
        var track = MediaDraft(media("audio/mpeg"))
        track.visibility = .licensed
        XCTAssertEqual(track.request.visibility, .licensed)
    }

    func testPreviewTimes() {
        var clip = MediaDraft(media("video/mp4"))
        XCTAssertEqual(clip.shownVideoPreviewTime(duration: 1200), 600)
        XCTAssertEqual(clip.shownVideoPreviewTime(duration: 60_000), 1000)
        XCTAssertEqual(clip.shownPreviewEnd(duration: 20_000), 20_000)
        XCTAssertEqual(clip.shownPreviewEnd(duration: 90_000), 30_000)
        XCTAssertFalse(clip.request.metadata.hasUnlicensedPreviewEndMs, "untouched stays the server's choice")
        clip.setPreviewEnd(10_000, duration: 60_000)
        clip.setPreviewStart(12_000, duration: 60_000)
        XCTAssertEqual(clip.previewEnd, 13_000)
        clip.setPreviewEnd(500, duration: 60_000)
        XCTAssertEqual(clip.previewStart, 0)
        clip.setPreviewStart(60_000, duration: 60_000)
        XCTAssertEqual(clip.previewStart, 59_900)
        XCTAssertEqual(clip.previewEnd, 60_000)
        clip.videoPreviewTime = 2500
        XCTAssertEqual(clip.request.metadata.videoPreviewTimeMs, 2500)
        clip.clearPreviewRange()
        XCTAssertFalse(clip.request.metadata.hasUnlicensedPreviewStartMs)
        XCTAssertEqual(MediaDraft.formatTime(1500), "0:01.5")
        XCTAssertEqual(MediaDraft.formatTime(754_321), "12:34.3")
    }

    func testCoverArt() {
        var track = MediaDraft(media("audio/mpeg") { $0.metadata.coverArtMediaID = "c1" })
        track.coverArtMediaId = nil
        XCTAssertFalse(track.request.metadata.hasCoverArtMediaID)
        track.coverArtMediaId = "c2"
        XCTAssertEqual(track.request.metadata.coverArtMediaID, "c2")
    }

    func testStoredVersionsAreLargestFirstWithTheirShares() {
        let versions = StoredVersion.all(of: media("audio/mpeg", [(.small, 100), (.original, 700), (.unlicensedPreviewMedium, 200)]))
        XCTAssertEqual(versions.map(\.label), ["Original", "Unlicensed Preview (Medium)", "Small"])
        XCTAssertEqual(StoredVersion.totalBytes(versions), 1000)
        XCTAssertEqual(StoredVersion.shares(versions), [0.7, 0.2, 0.1])
        XCTAssertEqual(StoredVersion.shares([StoredVersion(conversion: .small, bytes: 0)]), [1])
    }

    func testDeletingACopyKeepsWhatWasTyped() {
        var track = MediaDraft(media("audio/mpeg", [(.original, 700), (.small, 100)]))
        track.name = "Typed"
        track.rebase(media("audio/mpeg", [(.small, 100)]))
        XCTAssertEqual(track.versions.count, 1)
        XCTAssertEqual(track.request.name, "Typed")
    }

    func testAPostsAttachmentKnowsWhoOwnsIt() throws {
        var reference = Rellm_MediaReference()
        reference.id = "m1"
        reference.sizes = media("image/png").sizes
        reference.author.userID = "u9"
        let attachment = try XCTUnwrap(RellmAdapter(endpoint: ServerEndpoint("rellm.example")!).feedMedia(reference))
        XCTAssertEqual(MediaItem(attachment: attachment, source: FeedSource(kind: .rellm, host: "rellm.example")).authorId, "u9")
    }
}

/// The one queue of audio and video (the Elm `AudioPlayerPanelQueueTests`, Android's `PlaybackQueueTests`).
final class PlaybackQueueTests: XCTestCase {
    private func entry(_ id: String, _ kind: FeedMediaKind = .audio, loops: Bool = false) -> PlaybackQueue.Entry {
        let media = FeedMedia(kind: kind, url: URL(string: "https://x.example/\(id)")!, alt: id, isLooping: loops)
        var item = MediaItem(attachment: media, source: FeedSource(kind: .mastodon, host: "x.example"))
        item.id = id
        return PlaybackQueue.Entry(item: item)
    }

    private func queue(_ ids: String...) -> PlaybackQueue {
        var queue = PlaybackQueue()
        queue.playNow(entry(ids[0]), following: ids.dropFirst().map { entry($0) })
        return queue
    }

    func testStartingSomethingPutsTheExistingQueueAfterIt() {
        var queue = queue("a", "b", "c")
        queue.playNow(entry("v", .video))
        XCTAssertEqual(queue.entries.map(\.id), ["v", "a", "b", "c"])
        XCTAssertEqual(queue.currentId, "v")
        queue.playNow(entry("b"), following: [entry("d"), entry("a"), entry("pic", .image), entry("gif", .video, loops: true)])
        XCTAssertEqual(queue.entries.map(\.id), ["b", "d", "a", "v", "c"], "each once, and nothing that can't be played")
    }

    func testQueueingNextAndLast() {
        var queue = queue("a", "b")
        XCTAssertFalse(queue.enqueue(entry("v", .video), .last))
        XCTAssertFalse(queue.enqueue(entry("n"), .next))
        XCTAssertEqual(queue.entries.map(\.id), ["a", "n", "b", "v"])
        queue.enqueue(entry("v", .video), .next)
        XCTAssertEqual(queue.entries.map(\.id), ["a", "v", "n", "b"], "moved, not doubled")
        queue.enqueue(entry("a"), .last)
        XCTAssertEqual(queue.entries.map(\.id), ["a", "v", "n", "b"], "what is playing stays put")
        var empty = PlaybackQueue()
        XCTAssertTrue(empty.enqueue(entry("a"), .last), "starts when nothing is loaded")
        XCTAssertEqual(empty.currentId, "a")
        XCTAssertFalse(empty.enqueue(entry("pic", .image), .last))
        XCTAssertEqual(empty.entries.count, 1)
    }

    func testClosingAVideoLeavesTheNearestTrackWaiting() {
        func closing(_ id: String, _ entries: [PlaybackQueue.Entry]) -> PlaybackQueue {
            var queue = PlaybackQueue()
            queue.playNow(entries[0], following: Array(entries.dropFirst()))
            _ = queue.select(id)
            queue.closeVideo(id)
            return queue
        }
        let a = entry("a"), b = entry("b"), v1 = entry("v1", .video), v2 = entry("v2", .video)
        XCTAssertEqual(closing("v1", [a, v1, v2, b]).currentId, "b", "the track after it, past another video")
        XCTAssertEqual(closing("v1", [a, v1, v2, b]).entries.map(\.id), ["a", "v2", "b"])
        XCTAssertEqual(closing("v2", [a, v1, v2]).currentId, "a", "else the one before")
        XCTAssertEqual(closing("v1", [v1, v2]), PlaybackQueue(), "nothing would show a queue of videos alone")
        var other = queue("a", "b")
        other.closeVideo("b")
        XCTAssertEqual(other, queue("a", "b"), "only what is current is closed")
    }

    func testMeetingAQueuedItemInAPublicListKeepsItsAccount() {
        var queue = queue("a")
        queue.enqueue(.init(item: entry("b").item, accountId: "me"), .last)
        var started = queue
        started.playNow(entry("c"), following: [entry("b"), entry("d")])
        XCTAssertEqual(started.entries.map(\.accountId), [nil, "me", nil, nil])
        started = queue
        started.playNow(entry("b"))
        XCTAssertEqual(started.current?.accountId, "me")
        started = queue
        started.enqueue(entry("b"), .next)
        XCTAssertEqual(started.entries.last?.accountId, "me")
        // Queued as someone in particular, it is theirs.
        started.enqueue(.init(item: entry("b").item, accountId: "other"), .last)
        XCTAssertEqual(started.entries.last?.accountId, "other")
    }

    func testReordering() {
        var queue = queue("a", "b", "c", "d")
        queue.move(fromOffsets: [0], toOffset: 3)
        XCTAssertEqual(queue.entries.map(\.id), ["b", "c", "a", "d"])
        XCTAssertEqual(queue.currentId, "a")
        XCTAssertEqual(queue.next?.id, "d")
        XCTAssertEqual(queue.previous?.id, "c")
        queue.move(fromOffsets: [3], toOffset: 0)
        XCTAssertEqual(queue.entries.map(\.id), ["d", "b", "c", "a"])
        XCTAssertNil(queue.next)
        queue.move("a", by: -1)
        queue.move("d", by: -1)
        XCTAssertEqual(queue.entries.map(\.id), ["d", "b", "a", "c"])
    }

    func testRemoving() {
        var queue = queue("a", "b", "c")
        XCTAssertFalse(queue.remove("c"))
        XCTAssertTrue(queue.remove("a"))
        XCTAssertEqual(queue.currentId, "b")
        XCTAssertTrue(queue.remove("b"))
        XCTAssertNil(queue.current)
        var last = self.queue("a", "b", "c")
        XCTAssertTrue(last.select("c"))
        XCTAssertFalse(last.select("nope"))
        XCTAssertTrue(last.remove("c"))
        XCTAssertEqual(last.currentId, "b", "nothing after it: the one before")
        last.clearOthers()
        XCTAssertEqual(last.entries.map(\.id), ["b"])
    }

    func testAnEditShowsInTheQueue() {
        var queue = queue("a", "b")
        var edited = entry("b").item
        edited.name = "New name"
        queue.update(edited)
        XCTAssertEqual(queue.entries[1].item.title, "New name")
    }
}
