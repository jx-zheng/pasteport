import Foundation
import PasteportCore
import XCTest

final class SettingsStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        suiteName = "com.kevinzheng.pasteport.settings-tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testSettingsPersistAcrossStoreInstances() {
        let writer = SettingsStore(userDefaults: defaults)
        var settings = AppSettings()
        let dest = Destination(name: "Workstation", host: "example-host", port: 2201, remoteDirectory: "~/inbox")
        settings.upsertDestination(dest, makeDefault: true)
        settings.escapingMode = .alwaysSingleQuoted
        settings.typePathAfterUpload = true
        settings.largeFileWarningMB = 50
        settings.hotkey = HotkeyShortcut(keyCode: 8, modifiers: HotkeyShortcut.controlKeyMask | HotkeyShortcut.optionKeyMask)
        settings.recordRecentUpload(RecentUploadItem(
            destinationName: "Workstation",
            destinationHost: "example-host",
            displayFilename: "notes.pdf",
            fileCount: 1,
            remotePaths: ["/home/dev/inbox/notes.pdf"],
            formattedClipboardText: "'/home/dev/inbox/notes.pdf'",
            sizeBytes: 2048
        ))
        writer.save(settings)

        let reader = SettingsStore(userDefaults: defaults)
        let loaded = reader.load()
        XCTAssertEqual(loaded, settings)
    }
}
