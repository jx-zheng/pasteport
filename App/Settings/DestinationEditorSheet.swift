import PasteportCore
import SwiftUI

public struct DestinationEditorSheet: View {
    let existing: Destination?
    let onSave: (Destination, Bool) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var host: String
    @State private var username: String
    @State private var portText: String
    @State private var remoteDirectory: String
    @State private var isEnabled: Bool
    @State private var makeDefault: Bool
    @State private var validationError: String?
    @State private var sshSuggestions: [SSHConfigHostSuggestion] = []

    public init(
        existing: Destination?,
        isFirstDestination: Bool,
        onSave: @escaping (Destination, Bool) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.existing = existing
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: existing?.name ?? "")
        _host = State(initialValue: existing?.host ?? "")
        _username = State(initialValue: existing?.username ?? "")
        _portText = State(initialValue: existing?.port.map(String.init) ?? "")
        _remoteDirectory = State(initialValue: existing?.remoteDirectory ?? Destination.defaultRemoteDirectory)
        _isEnabled = State(initialValue: existing?.isEnabled ?? true)
        _makeDefault = State(initialValue: isFirstDestination)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "Add Destination" : "Edit Destination")
                .font(.system(size: 16, weight: .semibold))

            Form {
                TextField("Display name", text: $name, prompt: Text("Dev Workstation"))
                HStack(spacing: 8) {
                    TextField("SSH host or alias", text: $host, prompt: Text("example-host"))
                    if !sshSuggestions.isEmpty {
                        Menu("From ~/.ssh/config") {
                            ForEach(sshSuggestions) { suggestion in
                                Button(suggestion.alias) {
                                    host = suggestion.alias
                                    if name.trimmingCharacters(in: .whitespaces).isEmpty {
                                        name = suggestion.alias
                                    }
                                }
                            }
                        }
                        .fixedSize()
                    }
                }
                TextField("Username (optional)", text: $username, prompt: Text("Uses ~/.ssh/config if blank"))
                TextField("Port (optional)", text: $portText, prompt: Text("22"))
                TextField("Remote folder", text: $remoteDirectory, prompt: Text("~/pasteport-inbox"))
                Toggle("Enabled", isOn: $isEnabled)
                Toggle("Use as default destination", isOn: $makeDefault)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            if let validationError {
                Label(validationError, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
            }

            HStack {
                Text("Respects ~/.ssh/config, SSH agent, ProxyJump, and known_hosts.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 460)
        .onAppear {
            sshSuggestions = SSHConfigParser.loadDefaultSuggestions()
        }
    }

    private func save() {
        let trimmedPort = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        var parsedPort: Int?
        if !trimmedPort.isEmpty {
            guard let p = Int(trimmedPort) else {
                validationError = "Port must be a number between 1 and 65535."
                return
            }
            parsedPort = p
        }

        let destination = Destination(
            id: existing?.id ?? UUID(),
            name: name,
            host: host,
            username: username.isEmpty ? nil : username,
            port: parsedPort,
            remoteDirectory: remoteDirectory,
            isEnabled: isEnabled
        ).normalized

        do {
            try destination.validate()
            validationError = nil
            onSave(destination, makeDefault)
        } catch {
            validationError = error.localizedDescription
        }
    }
}
