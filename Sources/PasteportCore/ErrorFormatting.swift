import Foundation

public enum UploadStage: String, Codable, Equatable, Sendable {
    case clipboard
    case sshConnection
    case remoteDirectory
    case upload
    case rename

    public var label: String {
        switch self {
        case .clipboard:
            return "Clipboard"
        case .sshConnection:
            return "SSH Connection"
        case .remoteDirectory:
            return "Remote Folder"
        case .upload:
            return "Upload"
        case .rename:
            return "Finalize"
        }
    }
}

public struct PasteportError: Error, Equatable, LocalizedError, Sendable {
    public let stage: UploadStage
    public let summary: String
    public let detail: String
    public let isCancelled: Bool

    public init(
        stage: UploadStage,
        summary: String,
        detail: String,
        isCancelled: Bool = false
    ) {
        self.stage = stage
        self.summary = summary
        self.detail = detail
        self.isCancelled = isCancelled
    }

    public var errorDescription: String? {
        "\(stage.label): \(summary)"
    }
}

public enum ErrorFormatting {
    public static func cancelled(stage: UploadStage) -> PasteportError {
        PasteportError(
            stage: stage,
            summary: "Upload cancelled",
            detail: "The operation was stopped before completion. No partial remote file was exposed.",
            isCancelled: true
        )
    }

    public static func classifySubprocessFailure(
        stage: UploadStage,
        destination: Destination,
        exitCode: Int32,
        stderr: String,
        timedOut: Bool,
        cancelled: Bool
    ) -> PasteportError {
        if cancelled {
            return Self.cancelled(stage: stage)
        }
        if timedOut {
            return PasteportError(
                stage: stage,
                summary: "Timed out",
                detail: "\(stage.label) took too long on \(destination.host). Check network connectivity or Tailscale status and try again."
            )
        }

        let cleaned = sanitizeDiagnostic(stderr)
        let lower = cleaned.lowercased()

        // Host key verification errors must never suggest disabling StrictHostKeyChecking.
        if lower.contains("host key verification failed")
            || lower.contains("remote host identification has changed")
            || lower.contains("no ed25519 host key")
            || lower.contains("no ecdsa host key")
            || lower.contains("no rsa host key")
        {
            return PasteportError(
                stage: stage,
                summary: "Host key not verified",
                detail: "Run `ssh \(destination.host)` once in Terminal to inspect and verify the host fingerprint, then try again."
            )
        }

        if lower.contains("no space left on device") || lower.contains("disk quota exceeded") {
            return PasteportError(
                stage: stage,
                summary: "Remote disk is full",
                detail: "Free up space on \(destination.host) or choose a different remote folder."
            )
        }

        if lower.contains(SSHCommandBuilder.notWritableErrorMarker.lowercased())
            || lower.contains("read-only file system")
        {
            return PasteportError(
                stage: stage,
                summary: "Remote folder is not writable",
                detail: "Check write permissions for \(destination.remoteDirectory) on \(destination.host)."
            )
        }

        if lower.contains(SSHCommandBuilder.collisionLimitErrorMarker.lowercased()) {
            return PasteportError(
                stage: stage,
                summary: "Too many filename collisions",
                detail: "More than 999 files with the same name already exist in \(destination.remoteDirectory)."
            )
        }

        if lower.contains("permission denied (publickey")
            || lower.contains("permission denied (keyboard-interactive")
            || lower.contains("permission denied (password")
            || lower.contains("authentication failed")
            || lower.contains("too many authentication failures")
        {
            return PasteportError(
                stage: stage,
                summary: "SSH authentication failed",
                detail: "Pasteport runs SSH in non-interactive BatchMode and cannot prompt for passwords. Verify your SSH key, ssh-agent, and ~/.ssh/config for \(destination.host)."
            )
        }

        if lower.contains("could not resolve hostname")
            || lower.contains("name or service not known")
            || lower.contains("nodename nor servname provided")
        {
            return PasteportError(
                stage: stage,
                summary: "Host could not be resolved",
                detail: "Check the host alias or DNS name '\(destination.host)' and confirm Tailscale is connected if applicable."
            )
        }

        if lower.contains("operation timed out")
            || lower.contains("connection timed out")
            || lower.contains("no route to host")
            || lower.contains("network is unreachable")
            || lower.contains("connection refused")
            || lower.contains("connection closed by")
            || lower.contains("broken pipe")
        {
            return PasteportError(
                stage: stage,
                summary: "Cannot reach \(destination.host)",
                detail: "Check that \(destination.host) is online, Tailscale is connected if used, and SSH is accepting connections."
            )
        }

        if lower.contains("permission denied") {
            return PasteportError(
                stage: stage,
                summary: "Permission denied",
                detail: stage == .sshConnection
                    ? "SSH access was denied by \(destination.host). Check your SSH key and ssh-agent."
                    : "Access was denied while working in \(destination.remoteDirectory) on \(destination.host)."
            )
        }

        let fallbackDetail: String
        if cleaned.isEmpty {
            fallbackDetail = "Command exited with status \(exitCode)."
        } else {
            fallbackDetail = cleaned
        }

        return PasteportError(
            stage: stage,
            summary: "\(stage.label) failed (exit \(exitCode))",
            detail: fallbackDetail
        )
    }

    public static func sanitizeDiagnostic(_ stderr: String, maxCharacters: Int = 360) -> String {
        let lines = stderr
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let joined = lines.joined(separator: " ")
        if joined.count <= maxCharacters {
            return joined
        }
        return String(joined.prefix(maxCharacters - 1)) + "…"
    }
}
