import AppKit
import Foundation
import PasteportCore
import SwiftUI

public enum PanelPhase: Equatable {
    case idle
    case confirmingLargeFile(totalBytes: Int64, label: String)
    case uploading(stage: UploadStage, fileIndex: Int, totalFiles: Int, filename: String, fraction: Double?, elapsedSeconds: Int)
    case succeeded(result: UploadResult, clipboardOutcome: ClipboardWriteOutcome, typedIntoFocusedApp: Bool)
    case failed(error: PasteportError)
}

public enum ConnectionTestState: Equatable {
    case testing
    case succeeded
    case failed(String)
}

@MainActor
public final class PasteportModel: ObservableObject {
    @Published public var settings: AppSettings
    @Published public var preview: ClipboardPreviewSnapshot
    @Published public var phase: PanelPhase = .idle
    @Published public var statusGlyphState: StatusGlyphState = .idle
    @Published public var hotkeyStatus: HotkeyRegistrationStatus = .disabled
    @Published public var launchAtLoginState: LaunchAtLoginState = LaunchAtLoginState(isEnabled: false, statusDescription: "Off")
    @Published public var accessibilityTrusted: Bool = false
    @Published public var testStates: [UUID: ConnectionTestState] = [:]
    @Published public var copiedRecentID: UUID?
    @Published public var copiedLastResult = false
    @Published public var isSnapshotMode = false

    public var onOpenSettings: (() -> Void)?
    public var onOpenPopover: (() -> Void)?
    public var onQuit: (() -> Void)?

    private let settingsStore: SettingsStore
    private let clipboardService: ClipboardService
    private let pipeline: UploadPipeline
    private let hotkeyManager: GlobalHotkeyManager
    private let hud: StatusHUDController

    private var uploadTask: Task<Void, Never>?
    private var elapsedTimer: Timer?
    private var elapsedSeconds: Int = 0
    private var activeBatch: MaterializedUploadBatch?
    private var glyphResetWork: DispatchWorkItem?
    private var lastInspectedChangeCount: Int?
    private let progressThrottle = ProgressThrottle()
    private var isInteractive: Bool

    public init(
        settingsStore: SettingsStore = SettingsStore(),
        clipboardService: ClipboardService = ClipboardService(),
        pipeline: UploadPipeline = UploadPipeline(runner: ProcessCommandRunner()),
        hotkeyManager: GlobalHotkeyManager = GlobalHotkeyManager(),
        hud: StatusHUDController? = nil,
        interactive: Bool = true
    ) {
        self.settingsStore = settingsStore
        self.clipboardService = clipboardService
        self.pipeline = pipeline
        self.hotkeyManager = hotkeyManager
        self.hud = hud ?? StatusHUDController()
        self.isInteractive = interactive
        let loaded = settingsStore.load()
        self.settings = loaded
        self.preview = Self.idlePreviewPlaceholder()

        if interactive {
            hotkeyManager.onTrigger = { [weak self] in
                Task { @MainActor [weak self] in
                    self?.triggerUploadFromHotkey()
                }
            }
            registerConfiguredHotkey()
        }
    }

    public var selectedDestination: Destination? {
        settings.activeDestination
    }

    public var enabledDestinations: [Destination] {
        settings.enabledDestinations
    }

    public func refreshClipboardPreview() {
        guard isInteractive else { return }
        if case .uploading = phase { return }
        let currentCount = clipboardService.currentChangeCount
        if lastInspectedChangeCount == currentCount {
            return
        }
        preview = clipboardService.inspectPreview()
        lastInspectedChangeCount = preview.changeCount
    }

    public func refreshSettingsSystemState() {
        guard isInteractive else { return }
        accessibilityTrusted = AccessibilityTyper.isTrusted()
        launchAtLoginState = LaunchAtLoginManager.currentState()
    }

    public func releasePreviewMemoryIfIdle() {
        guard isInteractive else { return }
        switch phase {
        case .uploading, .confirmingLargeFile:
            return
        case .idle, .succeeded, .failed:
            preview = Self.idlePreviewPlaceholder()
            lastInspectedChangeCount = nil
        }
    }

    private static func idlePreviewPlaceholder() -> ClipboardPreviewSnapshot {
        ClipboardPreviewSnapshot(
            payload: .empty,
            thumbnail: nil,
            message: "Open the panel to inspect your clipboard.",
            totalBytes: 0,
            changeCount: 0
        )
    }

    public func selectDestination(_ id: UUID) {
        settings.defaultDestinationID = id
        persistSettings()
    }

    public func upsertDestination(_ destination: Destination, makeDefault: Bool = false) {
        settings.upsertDestination(destination, makeDefault: makeDefault)
        testStates[destination.id] = nil
        persistSettings()
    }

    public func deleteDestination(id: UUID) {
        settings.removeDestination(id: id)
        testStates[id] = nil
        persistSettings()
    }

    public func setDefaultDestination(id: UUID) {
        settings.defaultDestinationID = id
        persistSettings()
    }

    public func setEscapingMode(_ mode: ShellEscapingMode) {
        settings.escapingMode = mode
        persistSettings()
    }

    public func setLargeFileWarningMB(_ mb: Int) {
        settings.largeFileWarningMB = max(0, mb)
        persistSettings()
    }

    public func setTypePathAfterUpload(_ enabled: Bool) {
        settings.typePathAfterUpload = enabled
        persistSettings()
        if enabled {
            // Only prompt Accessibility when the user explicitly turns on typing.
            if !AccessibilityTyper.isTrusted() {
                accessibilityTrusted = AccessibilityTyper.requestAccessIfNeeded()
            } else {
                accessibilityTrusted = true
            }
        }
    }

    public func requestAccessibilityAccess() {
        accessibilityTrusted = AccessibilityTyper.requestAccessIfNeeded()
    }

    public func setLaunchAtLogin(_ enabled: Bool) -> String? {
        do {
            launchAtLoginState = try LaunchAtLoginManager.setEnabled(enabled)
            return nil
        } catch {
            launchAtLoginState = LaunchAtLoginManager.currentState()
            return error.localizedDescription
        }
    }

    @discardableResult
    public func updateHotkey(_ shortcut: HotkeyShortcut?) -> HotkeyRegistrationStatus {
        settings.hotkey = shortcut
        persistSettings()
        return registerConfiguredHotkey()
    }

    @discardableResult
    public func registerConfiguredHotkey() -> HotkeyRegistrationStatus {
        hotkeyStatus = hotkeyManager.register(settings.hotkey)
        return hotkeyStatus
    }

    public func clearRecentUploads() {
        settings.recentUploads = []
        persistSettings()
    }

    public func copyRecent(_ item: RecentUploadItem) {
        _ = clipboardService.writeRemotePath(item.formattedClipboardText, expectedChangeCount: nil)
        copiedRecentID = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            if self?.copiedRecentID == item.id {
                self?.copiedRecentID = nil
            }
        }
    }

    public func copyLastResult() {
        guard case .succeeded(let result, _, _) = phase else { return }
        _ = clipboardService.writeRemotePath(result.formattedOutput, expectedChangeCount: nil)
        copiedLastResult = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            self?.copiedLastResult = false
        }
    }

    public func testConnection(for destination: Destination) {
        testStates[destination.id] = .testing
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.pipeline.testConnection(destination: destination)
                self.testStates[destination.id] = .succeeded
            } catch let error as PasteportError {
                self.testStates[destination.id] = .failed("\(error.summary). \(error.detail)")
            } catch {
                self.testStates[destination.id] = .failed(error.localizedDescription)
            }
        }
    }

    public func triggerUploadFromHotkey() {
        startUpload(confirmedLargeFile: false, fromHotkey: true)
    }

    public func triggerUploadFromPanel() {
        startUpload(confirmedLargeFile: false, fromHotkey: false)
    }

    public func confirmLargeFileUpload() {
        if let batch = activeBatch, let destination = selectedDestination {
            runUpload(batch: batch, destination: destination)
        } else {
            startUpload(confirmedLargeFile: true, fromHotkey: false)
        }
    }

    public func cancelLargeFilePrompt() {
        cleanupActiveBatch()
        phase = .idle
        refreshClipboardPreview()
    }

    public func cancelUpload() {
        uploadTask?.cancel()
        stopElapsedTimer()
    }

    public func dismissResult() {
        phase = .idle
        refreshClipboardPreview()
    }

    private func startUpload(confirmedLargeFile: Bool, fromHotkey: Bool) {
        if case .uploading = phase {
            return
        }
        guard let destination = selectedDestination else {
            let err = PasteportError(
                stage: .sshConnection,
                summary: "No destination configured",
                detail: "Open Settings and add an SSH destination first."
            )
            phase = .failed(error: err)
            setTransientGlyph(.error)
            if fromHotkey {
                onOpenPopover?()
            }
            return
        }

        cleanupActiveBatch()
        let captured: CapturedClipboardInput
        do {
            captured = try clipboardService.captureUploadInput()
        } catch let error as PasteportError {
            phase = .failed(error: error)
            setTransientGlyph(.error)
            hud.show(title: error.summary, subtitle: error.detail, kind: .error)
            refreshClipboardPreview()
            return
        } catch {
            let wrapped = PasteportError(
                stage: .clipboard,
                summary: "Clipboard error",
                detail: error.localizedDescription
            )
            phase = .failed(error: wrapped)
            setTransientGlyph(.error)
            hud.show(title: wrapped.summary, subtitle: wrapped.detail, kind: .error)
            return
        }

        progressThrottle.reset()
        phase = .uploading(
            stage: .clipboard,
            fileIndex: 1,
            totalFiles: 1,
            filename: "Preparing upload…",
            fraction: nil,
            elapsedSeconds: 0
        )
        glyphResetWork?.cancel()
        statusGlyphState = .uploading

        uploadTask?.cancel()
        uploadTask = Task { [weak self] in
            let stagedResult: Result<MaterializedUploadBatch, Error> = await Task.detached(priority: .userInitiated) {
                Result { try ClipboardService.stageCapturedInput(captured) }
            }.value

            guard let self else {
                if case .success(let batch) = stagedResult {
                    batch.cleanup()
                }
                return
            }

            if Task.isCancelled {
                if case .success(let batch) = stagedResult {
                    batch.cleanup()
                }
                self.uploadTask = nil
                self.phase = .idle
                self.statusGlyphState = .idle
                return
            }

            let batch: MaterializedUploadBatch
            switch stagedResult {
            case .success(let b):
                batch = b
            case .failure(let error):
                self.uploadTask = nil
                let ppError = (error as? PasteportError) ?? PasteportError(
                    stage: .clipboard,
                    summary: "Could not stage upload",
                    detail: error.localizedDescription
                )
                self.phase = .failed(error: ppError)
                self.setTransientGlyph(.error)
                self.hud.show(title: ppError.summary, subtitle: ppError.detail, kind: .error)
                return
            }

            if !confirmedLargeFile && self.settings.exceedsLargeFileThreshold(totalBytes: batch.totalBytes) {
                self.uploadTask = nil
                self.statusGlyphState = .idle
                self.activeBatch = batch
                let label = batch.items.count == 1
                    ? batch.items[0].desiredFilename
                    : "\(batch.items.count) files"
                self.phase = .confirmingLargeFile(totalBytes: batch.totalBytes, label: label)
                if fromHotkey {
                    self.onOpenPopover?()
                }
                return
            }

            self.activeBatch = batch
            self.runUpload(batch: batch, destination: destination)
        }
    }

    private func runUpload(batch: MaterializedUploadBatch, destination: Destination) {
        let initialFilename = batch.items.first?.desiredFilename ?? "upload"
        elapsedSeconds = 0
        progressThrottle.reset()
        phase = .uploading(
            stage: .remoteDirectory,
            fileIndex: 1,
            totalFiles: batch.items.count,
            filename: initialFilename,
            fraction: nil,
            elapsedSeconds: 0
        )
        glyphResetWork?.cancel()
        statusGlyphState = .uploading
        startElapsedTimer()

        let escapingMode = settings.escapingMode
        let shouldType = settings.typePathAfterUpload

        uploadTask?.cancel()
        uploadTask = Task { [weak self] in
            guard let self else {
                batch.cleanup()
                return
            }
            defer {
                self.stopElapsedTimer()
                self.cleanupActiveBatch()
                self.uploadTask = nil
            }
            do {
                let throttle = self.progressThrottle
                let result = try await self.pipeline.upload(
                    items: batch.items,
                    destination: destination,
                    escapingMode: escapingMode
                ) { [weak self] update in
                    guard throttle.shouldEmit(update) else { return }
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if case .uploading = self.phase {
                            self.phase = .uploading(
                                stage: update.stage,
                                fileIndex: update.fileIndex,
                                totalFiles: update.totalFiles,
                                filename: update.filename,
                                fraction: update.fraction,
                                elapsedSeconds: self.elapsedSeconds
                            )
                        }
                    }
                }

                let outcome = self.clipboardService.writeRemotePath(
                    result.formattedOutput,
                    expectedChangeCount: batch.sourceChangeCount
                )

                var didType = false
                if shouldType && AccessibilityTyper.isTrusted() {
                    didType = await AccessibilityTyper.typeText(result.formattedOutput)
                }

                self.settings.recordRecentUpload(RecentUploadItem(from: result))
                self.persistSettings()
                self.phase = .succeeded(
                    result: result,
                    clipboardOutcome: outcome,
                    typedIntoFocusedApp: didType
                )
                self.setTransientGlyph(.success)

                let summaryName = result.fileSummaries.count == 1
                    ? result.fileSummaries[0]
                    : "\(result.fileSummaries.count) files"
                if outcome == .skippedClipboardChanged {
                    self.hud.show(
                        title: "Uploaded to \(result.destinationName)",
                        subtitle: "Clipboard changed during upload — click Copy in Pasteport for \(summaryName).",
                        kind: .warning
                    )
                } else {
                    let suffix = didType ? " (copied & typed)" : " (path copied)"
                    self.hud.show(
                        title: "Uploaded to \(result.destinationName)",
                        subtitle: "\(summaryName)\(suffix)",
                        kind: .success
                    )
                }
            } catch let error as PasteportError {
                if error.isCancelled {
                    self.phase = .idle
                    self.statusGlyphState = .idle
                    self.hud.show(
                        title: "Upload cancelled",
                        subtitle: "Stopped before exposing a partial remote file.",
                        kind: .warning
                    )
                } else {
                    self.phase = .failed(error: error)
                    self.setTransientGlyph(.error)
                    self.hud.show(title: error.errorDescription ?? error.summary, subtitle: error.detail, kind: .error)
                }
            } catch is CancellationError {
                self.phase = .idle
                self.statusGlyphState = .idle
            } catch {
                let err = PasteportError(
                    stage: .upload,
                    summary: "Upload failed",
                    detail: error.localizedDescription
                )
                self.phase = .failed(error: err)
                self.setTransientGlyph(.error)
                self.hud.show(title: err.summary, subtitle: err.detail, kind: .error)
            }
        }
    }

    private func cleanupActiveBatch() {
        activeBatch?.cleanup()
        activeBatch = nil
    }

    private func startElapsedTimer() {
        stopElapsedTimer()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.elapsedSeconds += 1
                if case .uploading(let stage, let idx, let total, let name, let fraction, _) = self.phase {
                    self.phase = .uploading(
                        stage: stage,
                        fileIndex: idx,
                        totalFiles: total,
                        filename: name,
                        fraction: fraction,
                        elapsedSeconds: self.elapsedSeconds
                    )
                }
            }
        }
        timer.tolerance = 0.25
        elapsedTimer = timer
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    private func setTransientGlyph(_ state: StatusGlyphState) {
        glyphResetWork?.cancel()
        statusGlyphState = state
        let work = DispatchWorkItem { [weak self] in
            if let self, case .uploading = self.phase { return }
            self?.statusGlyphState = .idle
        }
        glyphResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    private func persistSettings() {
        guard isInteractive else { return }
        settingsStore.save(settings)
    }

    // MARK: - Deterministic Snapshot Fixtures (neutral sample data only)

    public enum SnapshotScenario {
        case ready
        case uploading
        case success
        case error
        case settings
    }

    public static func snapshotModel(scenario: SnapshotScenario) -> PasteportModel {
        let suiteName = "com.kevinzheng.pasteport.snapshot.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let store = SettingsStore(userDefaults: defaults)
        let model = PasteportModel(
            settingsStore: store,
            clipboardService: ClipboardService(pasteboard: NSPasteboard(name: .init("com.kevinzheng.pasteport.snap.\(UUID().uuidString)"))),
            interactive: false
        )
        model.isSnapshotMode = true

        let destA = Destination(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            name: "Dev Workstation",
            host: "example-host",
            username: "dev",
            port: nil,
            remoteDirectory: "~/pasteport-inbox",
            isEnabled: true
        )
        let destB = Destination(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            name: "Build Box",
            host: "build-box",
            username: nil,
            port: 2222,
            remoteDirectory: "/srv/inbox",
            isEnabled: true
        )

        let now = Date(timeIntervalSince1970: 1_798_075_800) // 2026-12-24 01:30:00 UTC
        model.settings = AppSettings(
            destinations: [destA, destB],
            defaultDestinationID: destA.id,
            hotkey: .defaultUpload,
            escapingMode: .terminalSafe,
            typePathAfterUpload: false,
            largeFileWarningMB: 25,
            recentUploads: [
                RecentUploadItem(
                    destinationName: "Dev Workstation",
                    destinationHost: "example-host",
                    displayFilename: "architecture-notes.pdf",
                    fileCount: 1,
                    remotePaths: ["/home/dev/pasteport-inbox/architecture-notes.pdf"],
                    formattedClipboardText: "/home/dev/pasteport-inbox/architecture-notes.pdf",
                    sizeBytes: 1_420_000,
                    timestamp: now.addingTimeInterval(-480)
                ),
                RecentUploadItem(
                    destinationName: "Build Box",
                    destinationHost: "build-box",
                    displayFilename: "trace-log.txt",
                    fileCount: 1,
                    remotePaths: ["/srv/inbox/trace-log.txt"],
                    formattedClipboardText: "/srv/inbox/trace-log.txt",
                    sizeBytes: 84_200,
                    timestamp: now.addingTimeInterval(-3600)
                )
            ]
        )

        model.hotkeyStatus = .registered(.defaultUpload)
        model.launchAtLoginState = LaunchAtLoginState(isEnabled: false, statusDescription: "Off")
        model.accessibilityTrusted = false
        model.testStates = [destA.id: .succeeded]

        let sampleThumb = makeSampleScreenshotThumbnail()
        model.preview = ClipboardPreviewSnapshot(
            payload: .image(ClipboardImageDescriptor(
                suggestedFilename: "pasteport-2026-12-24-013000-a1b2c3.png",
                width: 1280,
                height: 760,
                sizeBytes: 384_512,
                sourceFormat: .png
            )),
            thumbnail: sampleThumb,
            message: nil,
            totalBytes: 384_512,
            changeCount: 42
        )

        switch scenario {
        case .ready, .settings:
            model.phase = .idle
            model.statusGlyphState = .idle
        case .uploading:
            model.phase = .uploading(
                stage: .upload,
                fileIndex: 1,
                totalFiles: 1,
                filename: "pasteport-2026-12-24-013000-a1b2c3.png",
                fraction: 0.64,
                elapsedSeconds: 3
            )
            model.statusGlyphState = .uploading
        case .success:
            let result = UploadResult(
                destinationID: destA.id,
                destinationName: destA.name,
                destinationHost: destA.host,
                remotePaths: ["/home/dev/pasteport-inbox/pasteport-2026-12-24-013000-a1b2c3.png"],
                formattedOutput: "/home/dev/pasteport-inbox/pasteport-2026-12-24-013000-a1b2c3.png",
                fileSummaries: ["pasteport-2026-12-24-013000-a1b2c3.png"],
                totalBytes: 384_512,
                timestamp: now
            )
            model.phase = .succeeded(result: result, clipboardOutcome: .copied, typedIntoFocusedApp: false)
            model.statusGlyphState = .success
        case .error:
            model.phase = .failed(error: PasteportError(
                stage: .sshConnection,
                summary: "Host key not verified",
                detail: "Run ssh example-host once in Terminal to inspect and verify the host fingerprint, then try again."
            ))
            model.statusGlyphState = .error
        }
        return model
    }

    private static func makeSampleScreenshotThumbnail() -> NSImage {
        let size = NSSize(width: 240, height: 150)
        return NSImage(size: size, flipped: false) { rect in
            let bg = NSGradient(colors: [
                NSColor(calibratedRed: 0.12, green: 0.16, blue: 0.28, alpha: 1),
                NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.18, alpha: 1)
            ])!
            bg.draw(in: rect, angle: -35)

            // Minimal synthetic terminal card inside thumbnail so preview looks authentic without any personal data.
            let card = NSBezierPath(roundedRect: NSRect(x: 16, y: 18, width: 208, height: 114), xRadius: 8, yRadius: 8)
            NSColor(calibratedWhite: 1.0, alpha: 0.09).setFill()
            card.fill()
            NSColor(calibratedWhite: 1.0, alpha: 0.18).setStroke()
            card.lineWidth = 1
            card.stroke()

            // Window dots
            for (i, c) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                c.withAlphaComponent(0.85).setFill()
                NSBezierPath(ovalIn: NSRect(x: 26 + CGFloat(i) * 12, y: 114, width: 7, height: 7)).fill()
            }

            // Mock terminal lines
            let bars: [(CGFloat, CGFloat, CGFloat, NSColor)] = [
                (28, 92, 118, NSColor(calibratedRed: 0.44, green: 0.89, blue: 1.0, alpha: 0.85)),
                (28, 76, 152, NSColor(calibratedWhite: 1.0, alpha: 0.55)),
                (28, 60, 96, NSColor(calibratedRed: 0.36, green: 0.88, blue: 0.58, alpha: 0.8)),
                (28, 44, 134, NSColor(calibratedWhite: 1.0, alpha: 0.42)),
                (28, 28, 64, NSColor(calibratedRed: 0.44, green: 0.89, blue: 1.0, alpha: 0.7))
            ]
            for (x, y, w, color) in bars {
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: 6), xRadius: 3, yRadius: 3).fill()
            }
            return true
        }
    }
}

private final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var lastStage: UploadStage?
    private var lastFileIndex: Int?
    private var lastPercentBucket: Int?

    func reset() {
        lock.lock()
        lastStage = nil
        lastFileIndex = nil
        lastPercentBucket = nil
        lock.unlock()
    }

    func shouldEmit(_ update: UploadProgressUpdate) -> Bool {
        let bucket = update.fraction.map { min(100, max(0, Int(($0 * 100.0).rounded(.down)))) }
        lock.lock()
        defer { lock.unlock() }
        if lastStage == update.stage && lastFileIndex == update.fileIndex && lastPercentBucket == bucket {
            return false
        }
        lastStage = update.stage
        lastFileIndex = update.fileIndex
        lastPercentBucket = bucket
        return true
    }
}
