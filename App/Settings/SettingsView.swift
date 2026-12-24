import PasteportCore
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable {
    case destinations
    case general

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .destinations: return "Destinations"
        case .general: return "General"
        }
    }
}

public struct SettingsView: View {
    @ObservedObject var model: PasteportModel
    @State private var selectedTab: SettingsTab
    @State private var editingDestination: Destination?
    @State private var showingAddSheet = false
    @State private var sshSuggestions: [SSHConfigHostSuggestion] = []
    @State private var launchError: String?

    public init(model: PasteportModel, initialTab: SettingsTab = .destinations) {
        self.model = model
        _selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        TabView(selection: $selectedTab) {
            destinationsTab
                .tabItem { Label("Destinations", systemImage: "server.rack") }
                .tag(SettingsTab.destinations)

            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
        }
        .frame(width: 600, height: 580)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showingAddSheet) {
            DestinationEditorSheet(
                existing: nil,
                isFirstDestination: model.settings.destinations.isEmpty,
                sshSuggestions: sshSuggestions,
                onSave: { dest, makeDefault in
                    model.upsertDestination(dest, makeDefault: makeDefault)
                    showingAddSheet = false
                },
                onCancel: { showingAddSheet = false }
            )
        }
        .sheet(item: $editingDestination) { existing in
            DestinationEditorSheet(
                existing: existing,
                isFirstDestination: model.settings.defaultDestinationID == existing.id,
                sshSuggestions: sshSuggestions,
                onSave: { dest, makeDefault in
                    model.upsertDestination(dest, makeDefault: makeDefault)
                    editingDestination = nil
                },
                onCancel: { editingDestination = nil }
            )
        }
        .onAppear {
            model.refreshSettingsSystemState()
        }
        .task {
            guard !model.isSnapshotMode, sshSuggestions.isEmpty else { return }
            let loaded = await Task.detached(priority: .utility) {
                SSHConfigParser.loadDefaultSuggestions()
            }.value
            sshSuggestions = loaded
        }
    }

    private var destinationsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SSH Destinations")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Uses system /usr/bin/ssh and /usr/bin/scp with your existing ~/.ssh/config and agent.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !sshSuggestions.isEmpty {
                    Menu("Import Host") {
                        ForEach(sshSuggestions) { suggestion in
                            Button(suggestion.alias) {
                                let dest = Destination(
                                    name: suggestion.alias,
                                    host: suggestion.alias,
                                    remoteDirectory: Destination.defaultRemoteDirectory
                                )
                                model.upsertDestination(dest, makeDefault: model.settings.destinations.isEmpty)
                            }
                        }
                    }
                    .controlSize(.small)
                }
                Button {
                    showingAddSheet = true
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.17, green: 0.42, blue: 0.94))
            }

            if model.settings.destinations.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text("No SSH destinations yet")
                        .font(.system(size: 13.5, weight: .medium))
                    Text("Add a host alias such as example-host or import one from ~/.ssh/config.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Button("Add Destination…") {
                        showingAddSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                )
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.settings.destinations) { dest in
                            destinationCard(dest)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Text("Pasteport never disables StrictHostKeyChecking. For a new host, connect once in Terminal to verify its fingerprint.")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .padding(18)
    }

    private func destinationCard(_ dest: Destination) -> some View {
        let isDefault = model.selectedDestination?.id == dest.id
        let testState = model.testStates[dest.id]

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(dest.name)
                            .font(.system(size: 13, weight: .semibold))
                        if isDefault {
                            Text("Default")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        }
                        if !dest.isEnabled {
                            Text("Disabled")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                    }
                    Text("\(dest.endpointSummary)  →  \(dest.remoteDirectory)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                HStack(spacing: 6) {
                    Button("Test") {
                        model.testConnection(for: dest)
                    }
                    .controlSize(.small)
                    .disabled(testState == .testing)

                    if !isDefault && dest.isEnabled {
                        Button("Default") {
                            model.setDefaultDestination(id: dest.id)
                        }
                        .controlSize(.small)
                    }

                    Button("Edit") {
                        editingDestination = dest
                    }
                    .controlSize(.small)

                    Button(role: .destructive) {
                        model.deleteDestination(id: dest.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .controlSize(.small)
                    .help("Delete destination")
                }
            }

            if let testState {
                switch testState {
                case .testing:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Testing non-interactive SSH connection…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                case .succeeded:
                    Label("SSH check passed (BatchMode=yes)", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.green)
                case .failed(let message):
                    Label(message, systemImage: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                )
        )
    }

    private var generalTab: some View {
        Form {
            Section("Global Shortcut") {
                HotkeyRecorderView(
                    currentShortcut: model.settings.hotkey,
                    registrationStatus: model.hotkeyStatus,
                    onChange: { shortcut in
                        model.updateHotkey(shortcut)
                    }
                )
            }

            Section("Output") {
                Picker("Path escaping", selection: Binding(
                    get: { model.settings.escapingMode },
                    set: { model.setEscapingMode($0) }
                )) {
                    ForEach(ShellEscapingMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                LabeledContent("Preview") {
                    Text(ShellEscaping.formatPaths(
                        ["/home/dev/pasteport-inbox/my screenshot.png"],
                        mode: model.settings.escapingMode
                    ))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }

                Toggle("Type remote path into focused app after upload", isOn: Binding(
                    get: { model.settings.typePathAfterUpload },
                    set: { model.setTypePathAfterUpload($0) }
                ))

                if model.settings.typePathAfterUpload {
                    HStack {
                        Label(
                            model.accessibilityTrusted
                                ? "Accessibility granted. Typing never presses Return."
                                : "Accessibility permission is required to type paths.",
                            systemImage: model.accessibilityTrusted ? "checkmark.circle.fill" : "lock.shield"
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(model.accessibilityTrusted ? Color.green : Color.orange)
                        Spacer()
                        if !model.accessibilityTrusted {
                            Button("Grant Access…") {
                                model.requestAccessibilityAccess()
                            }
                            .controlSize(.small)
                        }
                    }
                } else {
                    Text("Off by default. Accessibility permission is only requested if you enable this option.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Section("Safety & Startup") {
                Picker("Warn on large uploads", selection: Binding(
                    get: { model.settings.largeFileWarningMB },
                    set: { model.setLargeFileWarningMB($0) }
                )) {
                    Text("10 MB").tag(10)
                    Text("25 MB (default)").tag(25)
                    Text("50 MB").tag(50)
                    Text("100 MB").tag(100)
                    Text("Off").tag(0)
                }

                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLoginState.isEnabled },
                    set: { enabled in
                        launchError = model.setLaunchAtLogin(enabled)
                    }
                ))

                Text(launchError ?? model.launchAtLoginState.statusDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(launchError == nil ? Color.secondary : Color.red)
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }
}
