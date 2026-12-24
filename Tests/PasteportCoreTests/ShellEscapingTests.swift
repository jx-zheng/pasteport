import XCTest
@testable import PasteportCore

final class ShellEscapingTests: XCTestCase {
    func testTerminalSafeLeavesSimplePathsUnquoted() {
        let path = "/home/demo/pasteport-inbox/pasteport-2026-12-24-013000-a1b2c3.png"
        XCTAssertEqual(ShellEscaping.formatPath(path, mode: .terminalSafe), path)
    }

    func testTerminalSafeQuotesSpecialCharacters() {
        let spaced = "/home/demo/pasteport-inbox/my screenshot (1).png"
        XCTAssertEqual(
            ShellEscaping.formatPath(spaced, mode: .terminalSafe),
            "'/home/demo/pasteport-inbox/my screenshot (1).png'"
        )
        let quote = "/home/demo/it's $HOME `id`.txt"
        XCTAssertEqual(
            ShellEscaping.formatPath(quote, mode: .terminalSafe),
            "'/home/demo/it'\\''s $HOME `id`.txt'"
        )
    }

    func testAlwaysSingleQuotedQuotesEvenSimplePaths() {
        let path = "/home/demo/inbox/file.png"
        XCTAssertEqual(ShellEscaping.formatPath(path, mode: .alwaysSingleQuoted), "'/home/demo/inbox/file.png'")
    }

    func testRawLeavesPathUnchanged() {
        let path = "/home/demo/inbox/my file.png"
        XCTAssertEqual(ShellEscaping.formatPath(path, mode: .raw), path)
    }

    func testMultiplePathsJoinBySpaceForEscapedAndNewlineForRaw() {
        let paths = ["/tmp/a.png", "/tmp/b c.pdf"]
        XCTAssertEqual(
            ShellEscaping.formatPaths(paths, mode: .terminalSafe),
            "/tmp/a.png '/tmp/b c.pdf'"
        )
        XCTAssertEqual(
            ShellEscaping.formatPaths(paths, mode: .alwaysSingleQuoted),
            "'/tmp/a.png' '/tmp/b c.pdf'"
        )
        XCTAssertEqual(
            ShellEscaping.formatPaths(paths, mode: .raw),
            "/tmp/a.png\n/tmp/b c.pdf"
        )
    }

    func testSanitizeForTypingStripsNewlinesAndCarriageReturns() {
        XCTAssertEqual(
            ShellEscaping.sanitizeForTyping("/tmp/a.png\r\n/tmp/b.png\n"),
            "/tmp/a.png  /tmp/b.png"
        )
    }
}
