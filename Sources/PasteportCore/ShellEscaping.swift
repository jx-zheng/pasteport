import Foundation

public enum ShellEscapingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case terminalSafe
    case alwaysSingleQuoted
    case raw

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .terminalSafe:
            return "Terminal-safe (quote only when needed)"
        case .alwaysSingleQuoted:
            return "Always single-quoted"
        case .raw:
            return "Raw (unescaped)"
        }
    }

    public var shortName: String {
        switch self {
        case .terminalSafe:
            return "Terminal-safe"
        case .alwaysSingleQuoted:
            return "Single-quoted"
        case .raw:
            return "Raw"
        }
    }
}

public enum ShellEscaping {
    private static let safeUnquotedScalars = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./:@%+=,-"
    )

    /// Wraps a value in POSIX single quotes, escaping embedded single quotes as `'\''`.
    public static func posixSingleQuote(_ value: String) -> String {
        if value.isEmpty {
            return "''"
        }
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    public static func isShellSafeUnquoted(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        return value.unicodeScalars.allSatisfy { safeUnquotedScalars.contains($0) }
    }

    public static func formatPath(_ path: String, mode: ShellEscapingMode) -> String {
        switch mode {
        case .terminalSafe:
            return isShellSafeUnquoted(path) ? path : posixSingleQuote(path)
        case .alwaysSingleQuoted:
            return posixSingleQuote(path)
        case .raw:
            return path
        }
    }

    /// Formats one or more remote paths for pasting into a terminal.
    /// Escaped modes join multiple paths with a single space so pasting into an interactive shell
    /// or coding agent never injects newlines that could submit a command prematurely.
    /// Raw mode joins multiple paths with newlines.
    public static func formatPaths(_ paths: [String], mode: ShellEscapingMode) -> String {
        let formatted = paths.map { formatPath($0, mode: mode) }
        switch mode {
        case .terminalSafe, .alwaysSingleQuoted:
            return formatted.joined(separator: " ")
        case .raw:
            return formatted.joined(separator: "\n")
        }
    }

    /// Strips CR/LF so optional auto-typing into the focused app never sends Return.
    public static func sanitizeForTyping(_ text: String) -> String {
        var result = String()
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\r" {
                result.append(" ")
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
