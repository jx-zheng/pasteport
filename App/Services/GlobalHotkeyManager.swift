import Carbon
import Foundation
import PasteportCore

public enum HotkeyRegistrationStatus: Equatable, Sendable {
    case disabled
    case registered(HotkeyShortcut)
    case failed(String)

    public var isError: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// Registers a global hotkey using Carbon `RegisterEventHotKey` (zero third-party dependencies).
public final class GlobalHotkeyManager {
    private static let signature: OSType = 0x50535054 // "PSPT"
    private static let hotKeyIDNumber: UInt32 = 1

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    public var onTrigger: (() -> Void)?
    public private(set) var status: HotkeyRegistrationStatus = .disabled

    public init() {
        installHandlerIfNeeded()
    }

    deinit {
        unregister()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    @discardableResult
    public func register(_ shortcut: HotkeyShortcut?) -> HotkeyRegistrationStatus {
        unregister()
        guard let shortcut else {
            status = .disabled
            return status
        }
        guard shortcut.isValid else {
            status = .failed("Shortcut must include Control, Option, or Command.")
            return status
        }
        installHandlerIfNeeded()
        guard eventHandlerRef != nil else {
            status = .failed("Could not install system hotkey handler.")
            return status
        }

        let id = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIDNumber)
        var ref: EventHotKeyRef?
        let osStatus = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if osStatus == noErr, let ref {
            hotKeyRef = ref
            status = .registered(shortcut)
        } else if osStatus == eventHotKeyExistsErr {
            status = .failed("\(shortcut.displayString) is already used by another app or system shortcut.")
        } else {
            status = .failed("Could not register \(shortcut.displayString) (OSStatus \(osStatus)).")
        }
        return status
    }

    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var ref: EventHandlerRef?
        let err = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr,
                      hotKeyID.signature == GlobalHotkeyManager.signature,
                      hotKeyID.id == GlobalHotkeyManager.hotKeyIDNumber else {
                    return noErr
                }
                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    manager.onTrigger?()
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &ref
        )
        if err == noErr {
            eventHandlerRef = ref
        }
    }
}
