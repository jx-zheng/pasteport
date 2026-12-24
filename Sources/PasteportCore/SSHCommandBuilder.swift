import Foundation

public struct CommandSpec: Equatable, Sendable {
    public let executable: String
    public let arguments: [String]
    public let stdinData: Data?
    public let timeout: TimeInterval

    public init(
        executable: String,
        arguments: [String],
        stdinData: Data? = nil,
        timeout: TimeInterval = 30
    ) {
        self.executable = executable
        self.arguments = arguments
        self.stdinData = stdinData
        self.timeout = timeout
    }
}

public struct SSHCommandBuilder: Sendable {
    public static let defaultSSHExecutable = "/usr/bin/ssh"
    public static let defaultSCPExecutable = "/usr/bin/scp"

    public static let okMarker = "PASTEPORT_OK"
    public static let dirMarkerPrefix = "PASTEPORT_DIR:"
    public static let finalMarkerPrefix = "PASTEPORT_FINAL:"
    public static let notWritableErrorMarker = "PASTEPORT_ERR_NOT_WRITABLE"
    public static let collisionLimitErrorMarker = "PASTEPORT_ERR_COLLISION_LIMIT"

    public let sshExecutable: String
    public let scpExecutable: String

    public init(
        sshExecutable: String = SSHCommandBuilder.defaultSSHExecutable,
        scpExecutable: String = SSHCommandBuilder.defaultSCPExecutable
    ) {
        self.sshExecutable = sshExecutable
        self.scpExecutable = scpExecutable
    }

    public func testConnectionCommand(destination: Destination, timeout: TimeInterval = 12) throws -> CommandSpec {
        try destination.validate()
        let norm = destination.normalized
        var args = commonSSHArguments(destination: norm, connectTimeout: 8, serverAliveInterval: 5, serverAliveCountMax: 2)
        args.append(contentsOf: ["--", norm.host, "/bin/sh"])
        let script = "printf '\(Self.okMarker)\\n'\n"
        return CommandSpec(
            executable: sshExecutable,
            arguments: args,
            stdinData: Data(script.utf8),
            timeout: timeout
        )
    }

    public func prepareRemoteDirectoryCommand(destination: Destination, timeout: TimeInterval = 20) throws -> CommandSpec {
        try destination.validate()
        let norm = destination.normalized
        var args = commonSSHArguments(destination: norm, connectTimeout: 10, serverAliveInterval: 5, serverAliveCountMax: 2)
        args.append(contentsOf: ["--", norm.host, "/bin/sh"])
        let dirExpr = Self.posixRemoteDirExpression(norm.remoteDirectory)
        let script = """
        set -eu
        dir=\(dirExpr)
        mkdir -p -- "$dir"
        if [ ! -d "$dir" ] || [ ! -w "$dir" ]; then
          printf '%s\\n' '\(Self.notWritableErrorMarker)' >&2
          exit 73
        fi
        abs_dir="$(cd -- "$dir" && pwd -P)"
        printf '%s%s\\n' '\(Self.dirMarkerPrefix)' "$abs_dir"

        """
        return CommandSpec(
            executable: sshExecutable,
            arguments: args,
            stdinData: Data(script.utf8),
            timeout: timeout
        )
    }

    public func scpUploadCommand(
        destination: Destination,
        localPath: String,
        remoteTempPath: String,
        timeout: TimeInterval = 300
    ) throws -> CommandSpec {
        try destination.validate()
        let norm = destination.normalized
        var args: [String] = [
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=10",
            "-o", "NumberOfPasswordPrompts=0",
            "-o", "ServerAliveInterval=10",
            "-o", "ServerAliveCountMax=3"
        ]
        if let port = norm.port {
            args.append(contentsOf: ["-P", "\(port)"])
        }
        if let user = norm.username {
            args.append(contentsOf: ["-o", "User=\(user)"])
        }
        let remoteHost = Self.formatSCPHost(norm.host)
        args.append(contentsOf: ["--", localPath, "\(remoteHost):\(remoteTempPath)"])
        return CommandSpec(
            executable: scpExecutable,
            arguments: args,
            stdinData: nil,
            timeout: timeout
        )
    }

    public func finalizeRemoteFileCommand(
        destination: Destination,
        remoteDir: String,
        tempFilename: String,
        desiredFilename: String,
        timeout: TimeInterval = 20
    ) throws -> CommandSpec {
        try destination.validate()
        let norm = destination.normalized
        let safeDesired = FilenameGenerator.sanitizeFilename(desiredFilename)
        let (stem, ext) = FilenameGenerator.splitStemAndExtension(safeDesired)
        var args = commonSSHArguments(destination: norm, connectTimeout: 10, serverAliveInterval: 5, serverAliveCountMax: 2)
        args.append(contentsOf: ["--", norm.host, "/bin/sh"])

        let quotedDir = ShellEscaping.posixSingleQuote(remoteDir)
        let quotedTmp = ShellEscaping.posixSingleQuote(tempFilename)
        let quotedStem = ShellEscaping.posixSingleQuote(stem)
        let quotedExt = ShellEscaping.posixSingleQuote(ext)

        // Attempt atomic hard-link + unlink so we never overwrite an existing file.
        // Fall back to guarded mv on filesystems that reject hard links (e.g. FAT/Samba).
        let script = """
        set -eu
        dir=\(quotedDir)
        tmp_name=\(quotedTmp)
        stem=\(quotedStem)
        ext=\(quotedExt)
        tmp_path="$dir/$tmp_name"
        if [ ! -e "$tmp_path" ]; then
          printf 'Temporary uploaded file missing on remote host\\n' >&2
          exit 74
        fi
        n=0
        while [ "$n" -le 999 ]; do
          if [ "$n" -eq 0 ]; then
            cand_name="${stem}${ext}"
          else
            cand_name="${stem}-${n}${ext}"
          fi
          cand_path="$dir/$cand_name"
          if ln -- "$tmp_path" "$cand_path" 2>/dev/null; then
            rm -f -- "$tmp_path"
            printf '%s%s\\n' '\(Self.finalMarkerPrefix)' "$cand_path"
            exit 0
          fi
          if [ ! -e "$cand_path" ] && [ ! -L "$cand_path" ]; then
            # Hard link may be unsupported on this filesystem; try atomic-ish move only if absent.
            if mv -n -- "$tmp_path" "$cand_path" 2>/dev/null && [ -e "$cand_path" ] && [ ! -e "$tmp_path" ]; then
              printf '%s%s\\n' '\(Self.finalMarkerPrefix)' "$cand_path"
              exit 0
            fi
          fi
          n=$((n + 1))
        done
        printf '%s\\n' '\(Self.collisionLimitErrorMarker)' >&2
        exit 75

        """
        return CommandSpec(
            executable: sshExecutable,
            arguments: args,
            stdinData: Data(script.utf8),
            timeout: timeout
        )
    }

    public func cleanupRemoteTempCommand(
        destination: Destination,
        remoteTempPath: String,
        timeout: TimeInterval = 8
    ) throws -> CommandSpec {
        try destination.validate()
        let norm = destination.normalized
        var args = commonSSHArguments(destination: norm, connectTimeout: 5, serverAliveInterval: 5, serverAliveCountMax: 1)
        args.append(contentsOf: ["--", norm.host, "/bin/sh"])
        let script = "rm -f -- \(ShellEscaping.posixSingleQuote(remoteTempPath))\n"
        return CommandSpec(
            executable: sshExecutable,
            arguments: args,
            stdinData: Data(script.utf8),
            timeout: timeout
        )
    }

    /// Formats a host for `scp` target syntax, bracketing bare IPv6 literals.
    public static func formatSCPHost(_ host: String) -> String {
        if host.contains(":"), !(host.hasPrefix("[") && host.hasSuffix("]")) {
            return "[\(host)]"
        }
        return host
    }

    /// Joins a canonical remote directory and filename without creating double slashes.
    public static func joinRemotePath(directory: String, filename: String) -> String {
        if directory == "/" {
            return "/\(filename)"
        }
        let trimmed = directory.hasSuffix("/") ? String(directory.dropLast()) : directory
        return "\(trimmed)/\(filename)"
    }

    /// Produces a safe POSIX shell expression for the configured remote directory.
    /// Leading `~` and `~/` expand via `"$HOME"`; everything else is single-quoted verbatim.
    public static func posixRemoteDirExpression(_ rawDirectory: String) -> String {
        if rawDirectory == "~" {
            return "\"$HOME\""
        }
        if rawDirectory.hasPrefix("~/") {
            let suffix = String(rawDirectory.dropFirst(2))
            if suffix.isEmpty {
                return "\"$HOME\""
            }
            return "\"$HOME\"/\(ShellEscaping.posixSingleQuote(suffix))"
        }
        return ShellEscaping.posixSingleQuote(rawDirectory)
    }

    /// Extracts the value after a marker prefix from stdout, ignoring MOTD/profile noise.
    public static func parseMarkedLine(prefix: String, from stdout: String) -> String? {
        for rawLine in stdout.split(whereSeparator: \.isNewline).reversed() {
            let line = String(rawLine)
            if line.hasPrefix(prefix) {
                return String(line.dropFirst(prefix.count))
            }
        }
        return nil
    }

    public static func containsMarker(_ marker: String, in stdout: String) -> Bool {
        stdout.split(whereSeparator: \.isNewline).contains { line in
            line.trimmingCharacters(in: .whitespacesAndNewlines) == marker
        }
    }

    private func commonSSHArguments(
        destination: Destination,
        connectTimeout: Int,
        serverAliveInterval: Int,
        serverAliveCountMax: Int
    ) -> [String] {
        var args: [String] = [
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=\(connectTimeout)",
            "-o", "NumberOfPasswordPrompts=0",
            "-o", "ServerAliveInterval=\(serverAliveInterval)",
            "-o", "ServerAliveCountMax=\(serverAliveCountMax)"
        ]
        if let port = destination.port {
            args.append(contentsOf: ["-p", "\(port)"])
        }
        if let user = destination.username {
            args.append(contentsOf: ["-o", "User=\(user)"])
        }
        return args
    }
}
