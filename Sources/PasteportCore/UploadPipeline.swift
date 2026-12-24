import Foundation

public struct CommandResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool
    public let cancelled: Bool

    public init(
        exitCode: Int32,
        stdout: String = "",
        stderr: String = "",
        timedOut: Bool = false,
        cancelled: Bool = false
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.cancelled = cancelled
    }
}

public protocol CommandRunning: Sendable {
    func run(
        _ spec: CommandSpec,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> CommandResult
}

public struct UploadProgressUpdate: Equatable, Sendable {
    public let stage: UploadStage
    public let fileIndex: Int
    public let totalFiles: Int
    public let filename: String
    public let fraction: Double?

    public init(
        stage: UploadStage,
        fileIndex: Int,
        totalFiles: Int,
        filename: String,
        fraction: Double? = nil
    ) {
        self.stage = stage
        self.fileIndex = fileIndex
        self.totalFiles = totalFiles
        self.filename = filename
        self.fraction = fraction
    }
}

public struct UploadInputItem: Equatable, Sendable {
    public let localURL: URL
    public let desiredFilename: String
    public let sizeBytes: Int64

    public init(localURL: URL, desiredFilename: String, sizeBytes: Int64) {
        self.localURL = localURL
        self.desiredFilename = desiredFilename
        self.sizeBytes = max(0, sizeBytes)
    }
}

public struct UploadResult: Equatable, Sendable {
    public let destinationID: UUID
    public let destinationName: String
    public let destinationHost: String
    public let remotePaths: [String]
    public let formattedOutput: String
    public let fileSummaries: [String]
    public let totalBytes: Int64
    public let timestamp: Date

    public init(
        destinationID: UUID,
        destinationName: String,
        destinationHost: String,
        remotePaths: [String],
        formattedOutput: String,
        fileSummaries: [String],
        totalBytes: Int64,
        timestamp: Date = Date()
    ) {
        self.destinationID = destinationID
        self.destinationName = destinationName
        self.destinationHost = destinationHost
        self.remotePaths = remotePaths
        self.formattedOutput = formattedOutput
        self.fileSummaries = fileSummaries
        self.totalBytes = totalBytes
        self.timestamp = timestamp
    }
}

public struct UploadPipeline: Sendable {
    private let runner: CommandRunning
    private let commandBuilder: SSHCommandBuilder
    private let tokenGenerator: @Sendable () -> String

    public init(
        runner: CommandRunning,
        commandBuilder: SSHCommandBuilder = SSHCommandBuilder(),
        tokenGenerator: @escaping @Sendable () -> String = {
            UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        }
    ) {
        self.runner = runner
        self.commandBuilder = commandBuilder
        self.tokenGenerator = tokenGenerator
    }

    public func testConnection(destination: Destination) async throws {
        do {
            try destination.validate()
        } catch {
            throw PasteportError(
                stage: .sshConnection,
                summary: "Invalid destination",
                detail: error.localizedDescription
            )
        }
        let spec = try commandBuilder.testConnectionCommand(destination: destination)
        let result = try await runner.run(spec, onProgress: nil)
        guard result.exitCode == 0 && !result.timedOut && !result.cancelled else {
            throw ErrorFormatting.classifySubprocessFailure(
                stage: .sshConnection,
                destination: destination,
                exitCode: result.exitCode,
                stderr: result.stderr,
                timedOut: result.timedOut,
                cancelled: result.cancelled
            )
        }
        guard SSHCommandBuilder.containsMarker(SSHCommandBuilder.okMarker, in: result.stdout) else {
            throw PasteportError(
                stage: .sshConnection,
                summary: "Unexpected SSH response",
                detail: "Connected to \(destination.host), but /bin/sh did not return the expected check marker."
            )
        }
    }

    public func upload(
        items: [UploadInputItem],
        destination: Destination,
        escapingMode: ShellEscapingMode,
        onProgress: (@Sendable (UploadProgressUpdate) -> Void)? = nil
    ) async throws -> UploadResult {
        guard !items.isEmpty else {
            throw PasteportError(
                stage: .clipboard,
                summary: "Nothing to upload",
                detail: "Copy an image or file before uploading."
            )
        }

        do {
            try destination.validate()
        } catch {
            throw PasteportError(
                stage: .sshConnection,
                summary: "Invalid destination",
                detail: error.localizedDescription
            )
        }

        let norm = destination.normalized
        let total = items.count

        // Stage 1: ensure remote folder exists and resolve its canonical absolute path.
        onProgress?(UploadProgressUpdate(
            stage: .remoteDirectory,
            fileIndex: 1,
            totalFiles: total,
            filename: items[0].desiredFilename,
            fraction: nil
        ))
        try checkCancellation(stage: .remoteDirectory)

        let mkdirSpec = try commandBuilder.prepareRemoteDirectoryCommand(destination: norm)
        let mkdirResult = try await runner.run(mkdirSpec, onProgress: nil)
        guard mkdirResult.exitCode == 0 && !mkdirResult.timedOut && !mkdirResult.cancelled else {
            throw ErrorFormatting.classifySubprocessFailure(
                stage: .remoteDirectory,
                destination: norm,
                exitCode: mkdirResult.exitCode,
                stderr: mkdirResult.stderr,
                timedOut: mkdirResult.timedOut,
                cancelled: mkdirResult.cancelled
            )
        }
        guard let absRemoteDir = SSHCommandBuilder.parseMarkedLine(
            prefix: SSHCommandBuilder.dirMarkerPrefix,
            from: mkdirResult.stdout
        ), absRemoteDir.hasPrefix("/") else {
            throw PasteportError(
                stage: .remoteDirectory,
                summary: "Could not resolve remote folder",
                detail: "Remote host \(norm.host) did not return an absolute path for \(norm.remoteDirectory)."
            )
        }

        var finalPaths: [String] = []
        finalPaths.reserveCapacity(total)
        var fileSummaries: [String] = []
        fileSummaries.reserveCapacity(total)
        var totalBytes: Int64 = 0

        for (index, item) in items.enumerated() {
            let fileNum = index + 1
            let tempName = FilenameGenerator.makeTempRemoteName(token: tokenGenerator())
            let remoteTempPath = SSHCommandBuilder.joinRemotePath(directory: absRemoteDir, filename: tempName)

            // Stage 2: transfer to hidden temporary file.
            try checkCancellation(stage: .upload)
            onProgress?(UploadProgressUpdate(
                stage: .upload,
                fileIndex: fileNum,
                totalFiles: total,
                filename: item.desiredFilename,
                fraction: nil
            ))

            let uploadTimeout = Self.recommendedTimeout(forBytes: item.sizeBytes)
            let scpSpec = try commandBuilder.scpUploadCommand(
                destination: norm,
                localPath: item.localURL.path,
                remoteTempPath: remoteTempPath,
                timeout: uploadTimeout
            )
            let scpResult: CommandResult
            do {
                scpResult = try await runner.run(scpSpec) { fraction in
                    let overall = (Double(index) + fraction) / Double(total)
                    onProgress?(UploadProgressUpdate(
                        stage: .upload,
                        fileIndex: fileNum,
                        totalFiles: total,
                        filename: item.desiredFilename,
                        fraction: overall
                    ))
                }
            } catch {
                await cleanupRemoteTemp(destination: norm, remoteTempPath: remoteTempPath)
                if error is CancellationError {
                    throw ErrorFormatting.cancelled(stage: .upload)
                }
                throw error
            }

            guard scpResult.exitCode == 0 && !scpResult.timedOut && !scpResult.cancelled else {
                await cleanupRemoteTemp(destination: norm, remoteTempPath: remoteTempPath)
                throw ErrorFormatting.classifySubprocessFailure(
                    stage: .upload,
                    destination: norm,
                    exitCode: scpResult.exitCode,
                    stderr: scpResult.stderr,
                    timedOut: scpResult.timedOut,
                    cancelled: scpResult.cancelled
                )
            }

            // Stage 3: atomically promote temp file without overwriting existing files.
            do {
                try checkCancellation(stage: .rename)
            } catch {
                await cleanupRemoteTemp(destination: norm, remoteTempPath: remoteTempPath)
                throw error
            }
            onProgress?(UploadProgressUpdate(
                stage: .rename,
                fileIndex: fileNum,
                totalFiles: total,
                filename: item.desiredFilename,
                fraction: nil
            ))

            let finalizeSpec = try commandBuilder.finalizeRemoteFileCommand(
                destination: norm,
                remoteDir: absRemoteDir,
                tempFilename: tempName,
                desiredFilename: item.desiredFilename
            )
            let finalizeResult: CommandResult
            do {
                finalizeResult = try await runner.run(finalizeSpec, onProgress: nil)
            } catch {
                await cleanupRemoteTemp(destination: norm, remoteTempPath: remoteTempPath)
                if error is CancellationError {
                    throw ErrorFormatting.cancelled(stage: .rename)
                }
                throw error
            }

            guard finalizeResult.exitCode == 0 && !finalizeResult.timedOut && !finalizeResult.cancelled else {
                await cleanupRemoteTemp(destination: norm, remoteTempPath: remoteTempPath)
                throw ErrorFormatting.classifySubprocessFailure(
                    stage: .rename,
                    destination: norm,
                    exitCode: finalizeResult.exitCode,
                    stderr: finalizeResult.stderr,
                    timedOut: finalizeResult.timedOut,
                    cancelled: finalizeResult.cancelled
                )
            }

            guard let finalPath = SSHCommandBuilder.parseMarkedLine(
                prefix: SSHCommandBuilder.finalMarkerPrefix,
                from: finalizeResult.stdout
            ), finalPath.hasPrefix("/") else {
                await cleanupRemoteTemp(destination: norm, remoteTempPath: remoteTempPath)
                throw PasteportError(
                    stage: .rename,
                    summary: "Could not confirm final remote path",
                    detail: "Upload completed, but the remote host did not return the finalized path."
                )
            }

            finalPaths.append(finalPath)
            let summaryName: String
            if let slash = finalPath.lastIndex(of: "/") {
                summaryName = String(finalPath[finalPath.index(after: slash)...])
            } else {
                summaryName = finalPath
            }
            fileSummaries.append(summaryName)
            totalBytes += item.sizeBytes
        }

        let formatted = ShellEscaping.formatPaths(finalPaths, mode: escapingMode)
        return UploadResult(
            destinationID: norm.id,
            destinationName: norm.name,
            destinationHost: norm.host,
            remotePaths: finalPaths,
            formattedOutput: formatted,
            fileSummaries: fileSummaries,
            totalBytes: totalBytes
        )
    }

    private func cleanupRemoteTemp(destination: Destination, remoteTempPath: String) async {
        guard let spec = try? commandBuilder.cleanupRemoteTempCommand(
            destination: destination,
            remoteTempPath: remoteTempPath
        ) else {
            return
        }
        _ = try? await runner.run(spec, onProgress: nil)
    }

    private func checkCancellation(stage: UploadStage) throws {
        if Task.isCancelled {
            throw ErrorFormatting.cancelled(stage: stage)
        }
    }

    public static func recommendedTimeout(forBytes bytes: Int64) -> TimeInterval {
        let megabytes = Double(max(0, bytes)) / (1024 * 1024)
        // Minimum 90s; scale generously for larger files on slower Tailscale relays.
        return min(1800, max(90, 90 + megabytes * 4))
    }
}
