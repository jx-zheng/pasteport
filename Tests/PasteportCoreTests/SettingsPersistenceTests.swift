import XCTest
@testable import PasteportCore

final class SettingsPersistenceTests: XCTestCase {
    func testSettingsCodableRoundTripAndDefaults() throws {
        var settings = AppSettings()
        XCTAssertEqual(settings.escapingMode, .terminalSafe)
        XCTAssertFalse(settings.typePathAfterUpload)
        XCTAssertEqual(settings.largeFileWarningMB, 25)
        XCTAssertEqual(settings.hotkey, .defaultUpload)

        let hostA = Destination(name: "Example Host", host: "example-host")
        let hostB = Destination(name: "Build Box", host: "build-box")
        settings.upsertDestination(hostA)
        settings.upsertDestination(hostB, makeDefault: true)
        XCTAssertEqual(settings.activeDestination?.id, hostB.id)

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded, settings)

        var mutable = decoded
        mutable.removeDestination(id: hostB.id)
        XCTAssertEqual(mutable.activeDestination?.id, hostA.id)
    }

    func testRecentUploadsAreCappedAndLargeFileThresholdWorks() {
        var settings = AppSettings(largeFileWarningMB: 10)
        for idx in 0..<15 {
            settings.recordRecentUpload(
                RecentUploadItem(
                    destinationName: "Example",
                    destinationHost: "example-host",
                    displayFilename: "file-\(idx).png",
                    fileCount: 1,
                    remotePaths: ["/home/demo/pasteport-inbox/file-\(idx).png"],
                    formattedClipboardText: "/home/demo/pasteport-inbox/file-\(idx).png",
                    sizeBytes: 100
                )
            )
        }
        XCTAssertEqual(settings.recentUploads.count, AppSettings.maxRecentUploads)
        XCTAssertEqual(settings.recentUploads.first?.displayFilename, "file-14.png")

        XCTAssertFalse(settings.exceedsLargeFileThreshold(totalBytes: 5 * 1024 * 1024))
        XCTAssertTrue(settings.exceedsLargeFileThreshold(totalBytes: 10 * 1024 * 1024))

        settings.largeFileWarningMB = 0
        XCTAssertFalse(settings.exceedsLargeFileThreshold(totalBytes: 500 * 1024 * 1024))
    }
}
