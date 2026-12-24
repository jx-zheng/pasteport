import ApplicationServices
import Foundation
import PasteportCore

public enum AccessibilityTyper {
    /// Checks Accessibility trust without triggering a system prompt.
    public static func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    /// Prompts for Accessibility permission. Call only when the user explicitly opts into typing.
    @discardableResult
    public static func requestAccessIfNeeded() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Types the sanitized remote path into the currently focused app.
    /// Never emits Return/newline characters.
    public static func typeText(_ rawText: String) async -> Bool {
        guard isTrusted() else { return false }
        let safeText = ShellEscaping.sanitizeForTyping(rawText)
        guard !safeText.isEmpty else { return false }

        // Briefly wait for Control/Option/Command keys from the hotkey to be released.
        let modifierMask: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
        for _ in 0..<14 {
            let current = CGEventSource.flagsState(.combinedSessionState)
            if current.intersection(modifierMask).isEmpty {
                break
            }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }

        let utf16 = Array(safeText.utf16)
        let chunkSize = 16
        let source = CGEventSource(stateID: .hidSystemState)
        var index = 0
        while index < utf16.count {
            let count = min(chunkSize, utf16.count - index)
            guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
                return false
            }
            keyDown.flags = []
            keyUp.flags = []
            utf16.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                let ptr = base.advanced(by: index)
                keyDown.keyboardSetUnicodeString(stringLength: count, unicodeString: ptr)
                keyUp.keyboardSetUnicodeString(stringLength: count, unicodeString: ptr)
            }
            keyDown.post(tap: .cghidEventTap)
            keyUp.post(tap: .cghidEventTap)
            index += count
            try? await Task.sleep(nanoseconds: 4_000_000)
        }
        return true
    }
}
