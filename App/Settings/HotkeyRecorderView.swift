import AppKit
import PasteportCore
import SwiftUI

public struct HotkeyRecorderView: View {
    let currentShortcut: HotkeyShortcut?
    let registrationStatus: HotkeyRegistrationStatus
    let onChange: (HotkeyShortcut?) -> Void

    @State private var isRecording = false
    @State private var localValidationError: String?
    @State private var eventMonitor: Any?

    public init(
        currentShortcut: HotkeyShortcut?,
        registrationStatus: HotkeyRegistrationStatus,
        onChange: @escaping (HotkeyShortcut?) -> Void
    ) {
        self.currentShortcut = currentShortcut
        self.registrationStatus = registrationStatus
        self.onChange = onChange
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    if isRecording {
                        stopRecording()
                    } else {
                        startRecording()
                    }
                } label: {
                    Text(buttonLabel)
                        .font(.system(size: 12.5, weight: .medium, design: .rounded))
                        .frame(minWidth: 132)
                }
                .buttonStyle(.bordered)
                .tint(isRecording ? .accentColor : nil)

                Button("Reset") {
                    stopRecording()
                    localValidationError = nil
                    onChange(.defaultUpload)
                }
                .controlSize(.small)

                Button("Disable") {
                    stopRecording()
                    localValidationError = nil
                    onChange(nil)
                }
                .controlSize(.small)
                .disabled(currentShortcut == nil)
            }

            statusLine
        }
        .onDisappear {
            stopRecording()
        }
    }

    private var buttonLabel: String {
        if isRecording {
            return "Press shortcut… (Esc)"
        }
        return currentShortcut?.displayString ?? "Not set"
    }

    @ViewBuilder
    private var statusLine: some View {
        if let localValidationError {
            Label(localValidationError, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
        } else {
            switch registrationStatus {
            case .registered(let shortcut):
                Label("Active: \(shortcut.displayString)", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            case .disabled:
                Text("Global shortcut disabled.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func startRecording() {
        localValidationError = nil
        isRecording = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Escape cancels recording without changing the shortcut.
            if event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            var mask: UInt32 = 0
            if flags.contains(.command) { mask |= HotkeyShortcut.cmdKeyMask }
            if flags.contains(.option) { mask |= HotkeyShortcut.optionKeyMask }
            if flags.contains(.control) { mask |= HotkeyShortcut.controlKeyMask }
            if flags.contains(.shift) { mask |= HotkeyShortcut.shiftKeyMask }

            let candidate = HotkeyShortcut(keyCode: UInt32(event.keyCode), modifiers: mask)
            guard candidate.isValid else {
                localValidationError = "Include Control, Option, or Command with a supported key."
                return nil
            }
            stopRecording()
            localValidationError = nil
            onChange(candidate)
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}
