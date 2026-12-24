import XCTest
@testable import PasteportCore

final class HotkeyShortcutTests: XCTestCase {
    func testDefaultShortcutIsControlOptionV() {
        let shortcut = HotkeyShortcut.defaultUpload
        XCTAssertEqual(shortcut.keyCode, 9)
        XCTAssertTrue(shortcut.isValid)
        XCTAssertEqual(shortcut.displayString, "⌃⌥V")
    }

    func testRejectsShortcutWithoutPrimaryModifier() {
        let plainV = HotkeyShortcut(keyCode: 9, modifiers: 0)
        XCTAssertFalse(plainV.isValid)

        let shiftOnly = HotkeyShortcut(keyCode: 9, modifiers: HotkeyShortcut.shiftKeyMask)
        XCTAssertFalse(shiftOnly.isValid)

        let cmdShift = HotkeyShortcut(
            keyCode: 9,
            modifiers: HotkeyShortcut.cmdKeyMask | HotkeyShortcut.shiftKeyMask
        )
        XCTAssertTrue(cmdShift.isValid)
        XCTAssertEqual(cmdShift.displayString, "⇧⌘V")
    }
}
