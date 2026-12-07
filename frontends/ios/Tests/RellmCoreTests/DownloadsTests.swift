import XCTest

@testable import RellmCore

final class DownloadsTests: XCTestCase {
    func testAttachmentDetection() {
        XCTAssertTrue(Downloads.isAttachment(contentDisposition: "attachment"))
        XCTAssertTrue(Downloads.isAttachment(contentDisposition: "attachment; filename=\"song.mp3\""))
        XCTAssertTrue(Downloads.isAttachment(contentDisposition: "  Attachment ;filename=x"))
        XCTAssertFalse(Downloads.isAttachment(contentDisposition: "inline; filename=\"song.mp3\""))
        XCTAssertFalse(Downloads.isAttachment(contentDisposition: "attachmentish"))
        XCTAssertFalse(Downloads.isAttachment(contentDisposition: ""))
        XCTAssertFalse(Downloads.isAttachment(contentDisposition: nil))
    }

    func testOrdinaryNamesAreKept() {
        XCTAssertEqual(Downloads.safeFilename("Song (live).mp3"), "Song (live).mp3")
        XCTAssertEqual(Downloads.safeFilename("Café – été.m4a"), "Café – été.m4a")
    }

    func testNamesCannotLeaveTheDirectoryOrHide() {
        XCTAssertEqual(Downloads.safeFilename("../../etc/passwd"), "passwd")
        XCTAssertEqual(Downloads.safeFilename("a\\b\\c.mp3"), "c.mp3")
        XCTAssertEqual(Downloads.safeFilename("..hidden.mp3"), "hidden.mp3")
        XCTAssertEqual(Downloads.safeFilename("a:b.mp3"), "ab.mp3")
    }

    func testControlAndInvisibleCharactersAreDropped() {
        XCTAssertEqual(Downloads.safeFilename("bad\u{0}name\n.mp3"), "badname.mp3")
        // A right-to-left override could disguise `evil\u{202E}3pm.exe` as `evilexe.mp3`.
        XCTAssertEqual(Downloads.safeFilename("evil\u{202E}3pm.exe"), "evil3pm.exe")
    }

    func testEmptyNamesFallBack() {
        XCTAssertEqual(Downloads.safeFilename(""), "download")
        XCTAssertEqual(Downloads.safeFilename("   "), "download")
        XCTAssertEqual(Downloads.safeFilename("..."), "download")
        XCTAssertEqual(Downloads.safeFilename("/"), "download")
        XCTAssertEqual(Downloads.safeFilename("", fallback: "file"), "file")
    }

    func testLongNamesAreCutKeepingTheExtension() {
        let long = String(repeating: "a", count: 300) + ".flac"
        let safe = Downloads.safeFilename(long)
        XCTAssertEqual(safe.count, Downloads.maxFilenameLength)
        XCTAssertTrue(safe.hasSuffix(".flac"))

        let noExtension = String(repeating: "b", count: 300)
        XCTAssertEqual(Downloads.safeFilename(noExtension).count, Downloads.maxFilenameLength)
    }
}
