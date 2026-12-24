import PasteportCore
import SwiftUI

public struct PanelView: View {
    public static let panelWidth: CGFloat = 372

    @ObservedObject var model: PasteportModel

    public init(model: PasteportModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            destinationRow
            clipboardCard
            actionArea
            if !model.settings.recentUploads.isEmpty {
                Divider().opacity(0.55)
                recentsSection
            }
            Divider().opacity(0.55)
            footer
        }
        .padding(14)
        .frame(width: Self.panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 8, height: 8)
            Text("Pasteport")
                .font(.system(size: 14, weight: .semibold))
            Spacer()
            hotkeyBadge
        }
    }

    private var statusDotColor: Color {
        switch model.statusGlyphState {
        case .idle:
            return model.selectedDestination == nil ? .orange : .secondary.opacity(0.5)
        case .uploading:
            return .accentColor
        case .success:
            return .green
        case .error:
            return .red
        }
    }

    @ViewBuilder
    private var hotkeyBadge: some View {
        switch model.hotkeyStatus {
        case .registered(let shortcut):
            Text(shortcut.displayString)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                )
        case .failed:
            Label("Shortcut error", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.orange)
        case .disabled:
            Text("No shortcut")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    private var destinationRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "server.rack")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            if model.enabledDestinations.isEmpty {
                Text("No destination configured")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Configure…") {
                    model.onOpenSettings?()
                }
                .controlSize(.small)
            } else {
                Picker("Destination", selection: Binding(
                    get: { model.selectedDestination?.id ?? model.enabledDestinations[0].id },
                    set: { model.selectDestination($0) }
                )) {
                    ForEach(model.enabledDestinations) { dest in
                        Text(dest.name == dest.host ? dest.name : "\(dest.name) (\(dest.host))").tag(dest.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
            }
        }
    }

    private var clipboardCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("CLIPBOARD")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                if model.preview.totalBytes > 0 {
                    Text(ByteFormatting.string(fromBytes: model.preview.totalBytes))
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            switch model.preview.payload {
            case .image(let desc):
                HStack(spacing: 10) {
                    if let thumb = model.preview.thumbnail {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 60, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                            )
                    } else {
                        placeholderTile(systemName: "photo")
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(desc.sourceFormat.displayLabel)
                            .font(.system(size: 12.5, weight: .medium))
                        Text(desc.suggestedFilename)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let dims = desc.dimensionsLabel {
                            Text(dims)
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Spacer(minLength: 0)
                }

            case .files(let files):
                HStack(spacing: 10) {
                    if let thumb = model.preview.thumbnail {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else {
                        placeholderTile(systemName: files.count > 1 ? "doc.on.doc" : "doc")
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(files.count == 1 ? files[0].sanitizedName : "\(files.count) files ready")
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(files.count == 1
                             ? "Finder file"
                             : files.prefix(3).map(\.sanitizedName).joined(separator: ", "))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }

            case .plainTextOnly, .empty, .unsupported:
                HStack(spacing: 10) {
                    placeholderTile(systemName: model.preview.payload == .plainTextOnly ? "text.alignleft" : "clipboard")
                    Text(model.preview.message ?? "Copy an image or file from Finder first.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }

            if case .files = model.preview.payload, let note = model.preview.message {
                Text(note)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private var actionArea: some View {
        switch model.phase {
        case .idle:
            Button {
                model.triggerUploadFromPanel()
            } label: {
                HStack {
                    Image(systemName: "arrow.up.circle.fill")
                    Text("Upload Clipboard")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.17, green: 0.42, blue: 0.94))
            .controlSize(.large)
            .disabled(!canUpload)

        case .confirmingLargeFile(let totalBytes, let label):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Large upload (\(ByteFormatting.string(fromBytes: totalBytes)))")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                Text("'\(label)' exceeds your \(model.settings.largeFileWarningMB) MB warning threshold.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Cancel") { model.cancelLargeFilePrompt() }
                        .controlSize(.small)
                    Spacer()
                    Button("Upload Anyway") { model.confirmLargeFileUpload() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.orange.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
                    )
            )

        case .uploading(let stage, let index, let total, let filename, let fraction, let elapsed):
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(total > 1 ? "\(stage.label) (\(index)/\(total))" : stage.label)
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(formatElapsed(elapsed))
                        .font(.system(size: 11, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let fraction {
                    ProgressView(value: fraction, total: 1.0)
                        .progressViewStyle(.linear)
                        .tint(Color(red: 0.17, green: 0.42, blue: 0.94))
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(Color(red: 0.17, green: 0.42, blue: 0.94))
                }
                HStack {
                    Text(filename)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Cancel") { model.cancelUpload() }
                        .controlSize(.mini)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.accentColor.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 1)
                    )
            )

        case .succeeded(let result, let clipboardOutcome, let typed):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: clipboardOutcome == .skippedClipboardChanged ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(clipboardOutcome == .skippedClipboardChanged ? .orange : .green)
                    Text(clipboardOutcome == .skippedClipboardChanged ? "Uploaded — clipboard changed" : "Uploaded to \(result.destinationName)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    Button {
                        model.dismissResult()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Text(result.formattedOutput)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                HStack(spacing: 8) {
                    Text(clipboardOutcome == .skippedClipboardChanged
                         ? "Kept your newer clipboard."
                         : (typed ? "Path copied & typed." : "Path copied to clipboard."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button(model.copiedLastResult ? "Copied" : "Copy Path") {
                        model.copyLastResult()
                    }
                    .controlSize(.small)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill((clipboardOutcome == .skippedClipboardChanged ? Color.orange : Color.green).opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder((clipboardOutcome == .skippedClipboardChanged ? Color.orange : Color.green).opacity(0.28), lineWidth: 1)
                    )
            )

        case .failed(let error):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.red)
                    Text(error.stage.label.uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.red.opacity(0.14)))
                    Text(error.summary)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                }
                Text(error.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Dismiss") { model.dismissResult() }
                        .controlSize(.small)
                    Spacer()
                    if model.selectedDestination != nil {
                        Button("Retry") { model.triggerUploadFromPanel() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(red: 0.17, green: 0.42, blue: 0.94))
                            .controlSize(.small)
                    } else {
                        Button("Open Settings") { model.onOpenSettings?() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(red: 0.17, green: 0.42, blue: 0.94))
                            .controlSize(.small)
                    }
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.red.opacity(0.09))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.red.opacity(0.26), lineWidth: 1)
                    )
            )
        }
    }

    private var recentsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("RECENT UPLOADS")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") {
                    model.clearRecentUploads()
                }
                .font(.system(size: 10.5))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            ForEach(model.settings.recentUploads.prefix(4)) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.fileCount > 1 ? "doc.on.doc" : "paperplane.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.displayFilename)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(item.destinationName) · \(ByteFormatting.string(fromBytes: item.sizeBytes))")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(model.copiedRecentID == item.id ? "Copied" : "Copy") {
                        model.copyRecent(item)
                    }
                    .controlSize(.mini)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button {
                model.onOpenSettings?()
            } label: {
                Label("Settings…", systemImage: "gearshape")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            Button("Quit") {
                model.onQuit?()
            }
            .font(.system(size: 12))
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    private func placeholderTile(systemName: String) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(0.06))
            .frame(width: 44, height: 44)
            .overlay(
                Image(systemName: systemName)
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
            )
    }

    private var canUpload: Bool {
        guard model.selectedDestination != nil else { return false }
        switch model.preview.payload {
        case .files, .image:
            return true
        case .plainTextOnly, .empty, .unsupported:
            return false
        }
    }

    private func formatElapsed(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
