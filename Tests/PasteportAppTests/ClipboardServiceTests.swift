import AppKit
import PasteportCore
import XCTest

final class ClipboardServiceTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private var service: ClipboardService!
    private var tempDir: URL!

    override func setUpWithError() throws {
        pasteboard = NSPasteboard(name: .init("com.kevinzheng.pasteport.tests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        service = ClipboardService(pasteboard: pasteboard)
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PasteportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        pasteboard.clearContents()
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testFinderFilesTakePriorityOverImageAndText() throws {
        let fileURL = tempDir.appendingPathComponent("architecture-notes.pdf")
        try Data("sample-pdf-bytes".utf8).write(to: fileURL)

        pasteboard.clearContents()
        pasteboard.writeObjects([fileURL as NSURL])
        pasteboard.setString("ignored text", forType: .string)
        pasteboard.setData(makeTestPNGData(), forType: .png)

        let preview = service.inspectPreview()
        guard case .files(let items) = preview.payload else {
            return XCTFail("Expected files payload, got \(preview.payload)")
        }
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].sanitizedName, "architecture-notes.pdf")

        let batch = try service.materializeForUpload()
        defer { batch.cleanup() }
        XCTAssertEqual(batch.items.count, 1)
        XCTAssertEqual(batch.items[0].desiredFilename, "architecture-notes.pdf")
    }

    func testMultipleFilesAreMaterializedInOrder() throws {
        let a = tempDir.appendingPathComponent("a.txt")
        let b = tempDir.appendingPathComponent("trace log.txt")
        try Data("a".utf8).write(to: a)
        try Data("bbb".utf8).write(to: b)

        pasteboard.writeObjects([a as NSURL, b as NSURL])
        let batch = try service.materializeForUpload()
        defer { batch.cleanup() }
        XCTAssertEqual(batch.items.map(\.desiredFilename), ["a.txt", "trace log.txt"])
        XCTAssertEqual(batch.totalBytes, 4)
    }

    func testFolderURLIsRejectedCleanly() throws {
        let folder = tempDir.appendingPathComponent("some-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        pasteboard.writeObjects([folder as NSURL])

        XCTAssertThrowsError(try service.materializeForUpload()) { error in
            guard let pp = error as? PasteportError else {
                return XCTFail("Expected PasteportError")
            }
            XCTAssertEqual(pp.stage, .clipboard)
            XCTAssertTrue(pp.summary.contains("Folders"))
        }
    }

    func testPNGClipboardDataStagesTempFileAndCleansUp() throws {
        let png = makeTestPNGData()
        pasteboard.setData(png, forType: .png)

        let preview = service.inspectPreview()
        guard case .image(let desc) = preview.payload else {
            return XCTFail("Expected image payload")
        }
        XCTAssertEqual(desc.sourceFormat, .png)
        XCTAssertEqual(desc.width, 8)
        XCTAssertEqual(desc.height, 8)

        let batch = try service.materializeForUpload()
        let tempURL = batch.items[0].localURL
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempURL.path))
        XCTAssertTrue(tempURL.lastPathComponent.hasPrefix("pasteport-"))
        XCTAssertTrue(tempURL.lastPathComponent.hasSuffix(".png"))

        batch.cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempURL.path))
    }

    func testTIFFClipboardDataConvertsToValidPNG() throws {
        let tiff = makeTestTIFFData()
        pasteboard.setData(tiff, forType: .tiff)

        let preview = service.inspectPreview()
        guard case .image(let desc) = preview.payload else {
            return XCTFail("Expected image payload")
        }
        XCTAssertEqual(desc.sourceFormat, .tiffConvertedToPNG)

        let batch = try service.materializeForUpload()
        defer { batch.cleanup() }
        let bytes = try Data(contentsOf: batch.items[0].localURL)
        // PNG magic signature
        XCTAssertEqual(Array(bytes.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }

    func testPlainTextAndEmptyClipboardsReturnFriendlyErrors() {
        let emptyPreview = service.inspectPreview()
        XCTAssertEqual(emptyPreview.payload, .empty)
        XCTAssertThrowsError(try service.materializeForUpload())

        pasteboard.setString("just some text", forType: .string)
        let textPreview = service.inspectPreview()
        XCTAssertEqual(textPreview.payload, .plainTextOnly)
        XCTAssertThrowsError(try service.materializeForUpload()) { error in
            guard let pp = error as? PasteportError else {
                return XCTFail("Expected PasteportError")
            }
            XCTAssertEqual(pp.stage, .clipboard)
            XCTAssertTrue(pp.summary.contains("Plain text"))
        }
    }

    func testWriteRemotePathRespectsChangeCountGuard() {
        pasteboard.setString("initial", forType: .string)
        let originalCount = pasteboard.changeCount

        let ok = service.writeRemotePath("/home/dev/pasteport-inbox/a.png", expectedChangeCount: originalCount)
        XCTAssertEqual(ok, .copied)
        XCTAssertEqual(pasteboard.string(forType: .string), "/home/dev/pasteport-inbox/a.png")

        // Simulate user copying new content while an upload is in flight.
        pasteboard.clearContents()
        pasteboard.setString("newer-user-copy", forType: .string)
        let skipped = service.writeRemotePath("/home/dev/pasteport-inbox/b.png", expectedChangeCount: originalCount)
        XCTAssertEqual(skipped, .skippedClipboardChanged)
        XCTAssertEqual(pasteboard.string(forType: .string), "newer-user-copy")
    }

    func testLargeImageThumbnailIsCappedAndKeepsFullDimensions() throws {
        let rep = makeTestBitmap(width: 640, height: 320)
        let png = rep.representation(using: .png, properties: [:])!
        pasteboard.setData(png, forType: .png)

        let preview = service.inspectPreview()
        guard case .image(let desc) = preview.payload else {
            return XCTFail("Expected image payload")
        }
        XCTAssertEqual(desc.width, 640)
        XCTAssertEqual(desc.height, 320)
        guard let thumb = preview.thumbnail else {
            return XCTFail("Expected thumbnail")
        }
        XCTAssertLessThanOrEqual(max(thumb.size.width, thumb.size.height), 128)
        let cgThumb = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil)
        XCTAssertEqual(cgThumb?.width, 128)
        XCTAssertEqual(cgThumb?.height, 64)
    }

    func testCaptureAndStageSplitAPIForTIFF() throws {
        let tiff = makeTestTIFFData()
        pasteboard.setData(tiff, forType: .tiff)

        let captured = try service.captureUploadInput()
        guard case .tiff(_, let filename, _) = captured else {
            return XCTFail("Expected captured TIFF payload")
        }
        XCTAssertTrue(filename.hasSuffix(".png"))

        let batch = try ClipboardService.stageCapturedInput(captured)
        defer { batch.cleanup() }
        let bytes = try Data(contentsOf: batch.items[0].localURL)
        XCTAssertEqual(Array(bytes.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        XCTAssertEqual(batch.totalBytes, Int64(bytes.count))
    }

    func testUserFacingMessagesContainNoV1Reference() throws {
        // Empty clipboard
        XCTAssertFalse((service.inspectPreview().message ?? "").localizedCaseInsensitiveContains("v1"))

        // Plain text clipboard
        pasteboard.clearContents()
        pasteboard.setString("sample text", forType: .string)
        let textMessage = service.inspectPreview().message ?? ""
        XCTAssertFalse(textMessage.isEmpty)
        XCTAssertFalse(textMessage.localizedCaseInsensitiveContains("v1"))

        // Folder-only clipboard preview and upload error
        let folder = tempDir.appendingPathComponent("folder-only", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        pasteboard.clearContents()
        pasteboard.writeObjects([folder as NSURL])
        let folderMessage = service.inspectPreview().message ?? ""
        XCTAssertFalse(folderMessage.isEmpty)
        XCTAssertFalse(folderMessage.localizedCaseInsensitiveContains("v1"))

        XCTAssertThrowsError(try service.materializeForUpload()) { error in
            guard let pp = error as? PasteportError else {
                return XCTFail("Expected PasteportError")
            }
            XCTAssertFalse(pp.detail.localizedCaseInsensitiveContains("v1"))
        }

        // Mixed file + folder note
        let file = tempDir.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: file)
        pasteboard.clearContents()
        pasteboard.writeObjects([file as NSURL, folder as NSURL])
        let mixedNote = service.inspectPreview().message ?? ""
        XCTAssertFalse(mixedNote.isEmpty)
        XCTAssertFalse(mixedNote.localizedCaseInsensitiveContains("v1"))
    }

    private func makeTestBitmap(width: Int = 8, height: Int = 8) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.setColor(.systemBlue, atX: min(2, width - 1), y: min(2, height - 1))
        return rep
    }

    private func makeTestPNGData() -> Data {
        makeTestBitmap().representation(using: .png, properties: [:])!
    }

    private func makeTestTIFFData() -> Data {
        makeTestBitmap().representation(using: .tiff, properties: [:])!
    }
}
