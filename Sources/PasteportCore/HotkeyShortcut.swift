import Foundation

/// Platform-independent hotkey shortcut using Carbon modifier masks and virtual key codes.
public struct HotkeyShortcut: Codable, Equatable, Hashable, Sendable {
    // Carbon modifier flag bit values (stable across macOS releases; avoids importing Carbon in Core).
    public static let cmdKeyMask: UInt32 = 1 << 8        // 0x0100
    public static let shiftKeyMask: UInt32 = 1 << 9      // 0x0200
    public static let optionKeyMask: UInt32 = 1 << 11    // 0x0800
    public static let controlKeyMask: UInt32 = 1 << 12   // 0x1000
    public static let supportedModifiersMask: UInt32 = cmdKeyMask | shiftKeyMask | optionKeyMask | controlKeyMask

    /// Default global shortcut: Control + Option + V (⌃⌥V).
    public static let defaultUpload = HotkeyShortcut(
        keyCode: 9, // 'V' on ANSI keyboard layout
        modifiers: controlKeyMask | optionKeyMask
    )

    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers & Self.supportedModifiersMask
    }

    /// Requires at least one of Control, Option, or Command to avoid colliding with plain typing.
    public var isValid: Bool {
        let primary = modifiers & (Self.controlKeyMask | Self.optionKeyMask | Self.cmdKeyMask)
        return primary != 0 && Self.keyLabel(for: keyCode) != nil
    }

    public var displayString: String {
        var parts: [String] = []
        if modifiers & Self.controlKeyMask != 0 { parts.append("⌃") }
        if modifiers & Self.optionKeyMask != 0 { parts.append("⌥") }
        if modifiers & Self.shiftKeyMask != 0 { parts.append("⇧") }
        if modifiers & Self.cmdKeyMask != 0 { parts.append("⌘") }
        parts.append(Self.keyLabel(for: keyCode) ?? "Key\(keyCode)")
        return parts.joined()
    }

    public static func keyLabel(for keyCode: UInt32) -> String? {
        keyLabels[keyCode]
    }

    private static let keyLabels: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[",
        34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\",
        43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 49: "Space", 50: "`",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]
}
