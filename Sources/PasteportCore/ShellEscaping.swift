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
    /// Wraps a value in POSIX single quotes, escaping embedded single quotes as `'\''`.
    public static func posixSingleQuote(_ value: String) -> String {
        if value.isEmpty {
            return "''"
        }
        guard value.contains("'") else {
            return "'\(value)'"
        }
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    public static func isShellSafeUnquoted(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        for byte in value.utf8 {
            let isAlphaNum = (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
            if isAlphaNum { continue }
            switch byte {
            case 0x5F, 0x2E, 0x2F, 0x3A, 0x40, 0x25, 0x2B, 0x3D, 0x2C, 0x2D: // _ . / : @ % + = , -
                continue
            default:
                return false
            }
        }
        return true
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
