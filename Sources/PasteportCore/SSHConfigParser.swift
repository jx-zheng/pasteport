import Foundation

public struct SSHConfigHostSuggestion: Equatable, Hashable, Identifiable, Sendable {
    public var id: String { alias }
    public let alias: String

    public init(alias: String) {
        self.alias = alias
    }
}

public enum SSHConfigParser {
    /// Conservatively parses explicit `Host` aliases from OpenSSH config text.
    /// Never extracts or exposes `HostName`, `User`, `IdentityFile`, `ProxyCommand`,
    /// or any other directive values. Ignores `Match` blocks, wildcards, negations,
    /// tokens, comments, and patterns starting with `-`.
    public static func parse(content: String) -> [SSHConfigHostSuggestion] {
        var seen = Set<String>()
        var suggestions: [SSHConfigHostSuggestion] = []
        var inMatchBlock = false

        for rawLine in content.split(whereSeparator: \.isNewline) {
            let line = stripComment(String(rawLine)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            guard let (keyword, value) = splitDirective(line) else { continue }
            let lowerKeyword = keyword.lowercased()

            if lowerKeyword == "match" {
                inMatchBlock = true
                continue
            }

            if lowerKeyword == "host" {
                inMatchBlock = false
                for token in tokenizePatterns(value) {
                    guard isSafeLiteralAlias(token) else { continue }
                    if seen.insert(token).inserted {
                        suggestions.append(SSHConfigHostSuggestion(alias: token))
                    }
                }
                continue
            }

            if inMatchBlock {
                continue
            }
        }

        return suggestions
    }

    public static func loadDefaultSuggestions(
        configURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
    ) -> [SSHConfigHostSuggestion] {
        guard let data = try? Data(contentsOf: configURL),
              let content = String(data: data, encoding: .utf8) else {
            return []
        }
        return parse(content: content)
    }

    private static func stripComment(_ line: String) -> String {
        var inQuotes = false
        var output = ""
        for char in line {
            if char == "\"" {
                inQuotes.toggle()
                output.append(char)
            } else if char == "#" && !inQuotes {
                break
            } else {
                output.append(char)
            }
        }
        return output
    }

    private static func splitDirective(_ line: String) -> (String, String)? {
        guard let sepIndex = line.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == "=" }) else {
            return nil
        }
        let key = String(line[..<sepIndex]).trimmingCharacters(in: .whitespaces)
        var rest = String(line[line.index(after: sepIndex)...]).trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("=") {
            rest.removeFirst()
            rest = rest.trimmingCharacters(in: .whitespaces)
        }
        guard !key.isEmpty, !rest.isEmpty else { return nil }
        return (key, rest)
    }

    private static func tokenizePatterns(_ value: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        for char in value {
            if char == "\"" {
                inQuotes.toggle()
                continue
            }
            if (char == " " || char == "\t") && !inQuotes {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func isSafeLiteralAlias(_ pattern: String) -> Bool {
        guard !pattern.isEmpty else { return false }
        guard !pattern.hasPrefix("-") else { return false }
        for scalar in pattern.unicodeScalars {
            if scalar.value < 0x21 || scalar.value == 0x7F {
                return false
            }
            if scalar == "*" || scalar == "?" || scalar == "!" || scalar == "%" {
                return false
            }
        }
        return true
    }
}
