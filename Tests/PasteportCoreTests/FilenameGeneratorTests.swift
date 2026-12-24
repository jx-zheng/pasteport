import XCTest
@testable import PasteportCore

final class FilenameGeneratorTests: XCTestCase {
    func testGeneratedImageFilenameMatchesExpectedPattern() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 24
        comps.hour = 1
        comps.minute = 30
        comps.second = 5
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let date = Calendar(identifier: .gregorian).date(from: comps)!

        let name = FilenameGenerator.generateImageFilename(
            date: date,
            randomHex: "A1B2C3",
            timeZone: TimeZone(secondsFromGMT: 0)!
        )
        XCTAssertEqual(name, "pasteport-2026-12-24-013005-a1b2c3.png")
    }

    func testPreservesOrdinaryNamesAndUnicode() {
        XCTAssertEqual(FilenameGenerator.sanitizeFilename("architecture-notes.pdf"), "architecture-notes.pdf")
        XCTAssertEqual(FilenameGenerator.sanitizeFilename("Screenshot 2026-12-24 at 01.30.png"), "Screenshot 2026-12-24 at 01.30.png")
        XCTAssertEqual(FilenameGenerator.sanitizeFilename("café-résumé.txt"), "café-résumé.txt")
    }

    func testSanitizesTraversalLeadingDashDotsAndControlChars() {
        XCTAssertEqual(FilenameGenerator.sanitizeFilename("../../etc/passwd"), "passwd")
        XCTAssertEqual(FilenameGenerator.sanitizeFilename("..\\dir\\trace:log.txt"), "trace-log.txt")
        XCTAssertEqual(FilenameGenerator.sanitizeFilename("-rf.png"), "_-rf.png")
        XCTAssertEqual(FilenameGenerator.sanitizeFilename(".."), FilenameGenerator.fallbackFilename)
        XCTAssertEqual(FilenameGenerator.sanitizeFilename(".hidden.png"), "hidden.png")
        XCTAssertEqual(FilenameGenerator.sanitizeFilename("bad\u{0000}\nname.log"), "badname.log")
    }

    func testTruncatesLongNamePreservingExtension() {
        let longStem = String(repeating: "a", count: 260)
        let sanitized = FilenameGenerator.sanitizeFilename("\(longStem).tar.gz")
        XCTAssertLessThanOrEqual(sanitized.utf8.count, FilenameGenerator.maxFilenameUTF8Bytes)
        XCTAssertTrue(sanitized.hasSuffix(".tar.gz"))
    }

    func testTempRemoteNameIsASCIISafe() {
        let tmp = FilenameGenerator.makeTempRemoteName(token: "AB-12!cd_34")
        XCTAssertEqual(tmp, ".pasteport-tmp-ab12cd34.part")
    }
}
