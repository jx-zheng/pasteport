import XCTest
@testable import PasteportCore

final class ClipboardItemTests: XCTestCase {
    func testFilesTakePriorityOverImagesAndText() {
        let file = LocalFileItem(url: URL(fileURLWithPath: "/tmp/architecture-notes.pdf"), sizeBytes: 1200)
        let result = ClipboardClassification.classify(
            files: [file],
            hasPNG: true,
            hasTIFF: true,
            hasPlainText: true,
            hasAnyItem: true
        )
        XCTAssertEqual(result, .files([file]))
    }

    func testPNGTakesPriorityOverTIFF() {
        let pngDesc = ClipboardImageDescriptor(
            suggestedFilename: "pasteport-2026-12-24-013000-a1b2c3.png",
            width: 800,
            height: 600,
            sizeBytes: 42_000,
            sourceFormat: .png
        )
        let result = ClipboardClassification.classify(
            files: [],
            hasPNG: true,
            hasTIFF: true,
            hasPlainText: true,
            hasAnyItem: true,
            pngDescriptor: { pngDesc }
        )
        XCTAssertEqual(result, .image(pngDesc))
    }

    func testTIFFSelectedWhenNoFilesOrPNG() {
        let tiffDesc = ClipboardImageDescriptor(
            suggestedFilename: "pasteport-2026-12-24-013000-00ffaa.png",
            width: 640,
            height: 480,
            sizeBytes: 12_345,
            sourceFormat: .tiffConvertedToPNG
        )
        let result = ClipboardClassification.classify(
            files: [],
            hasPNG: false,
            hasTIFF: true,
            hasPlainText: true,
            hasAnyItem: true,
            tiffDescriptor: { tiffDesc }
        )
        XCTAssertEqual(result, .image(tiffDesc))
    }

    func testPlainTextOnlyIsNotUploaded() {
        let result = ClipboardClassification.classify(
            files: [],
            hasPNG: false,
            hasTIFF: false,
            hasPlainText: true,
            hasAnyItem: true
        )
        XCTAssertEqual(result, .plainTextOnly)
    }

    func testEmptyAndUnsupportedStates() {
        XCTAssertEqual(
            ClipboardClassification.classify(files: [], hasPNG: false, hasTIFF: false, hasPlainText: false, hasAnyItem: false),
            .empty
        )
        XCTAssertEqual(
            ClipboardClassification.classify(files: [], hasPNG: false, hasTIFF: false, hasPlainText: false, hasAnyItem: true),
            .unsupported
        )
    }
}
