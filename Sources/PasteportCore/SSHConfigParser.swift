import Foundation

public struct SSHConfigHostSuggestion: Equatable, Hashable, Identifiable, Sendable {
    public var id: String { alias }
    public let alias: String

    public init(alias: String) {
        self.alias = alias
    }
}

public enum SSHConfigParser {
    public static let defaultMaxReadBytes = 512 * 1024 // 512 KB cap prevents huge configs spiking RAM

    /// Conservatively parses explicit `Host` aliases from OpenSSH config text.
    /// Never extracts or exposes `HostName`, `User`, `IdentityFile`, `ProxyCommand`,
    /// or any other directive values. Ignores `Match` blocks, wildcards, negations,
    /// tokens, comments, and patterns starting with `-`.
    public static func parse(content: String) -> [SSHConfigHostSuggestion] {
        var seen = Set<String>()
        var suggestions: [SSHConfigHostSuggestion] = []
        var inMatchBlock = false

        for rawLine in content.split(whereSeparator: \.isNewline) {
            let line = trimSpaces(stripComment(rawLine))
            guard !line.isEmpty else { continue }

            guard let (keyword, value) = splitDirective(line) else { continue }

            if equalsCaseInsensitiveASCII(keyword, "match") {
                inMatchBlock = true
                continue
            }

            if equalsCaseInsensitiveASCII(keyword, "host") {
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
        configURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config"),
        maxBytes: Int = SSHConfigParser.defaultMaxReadBytes
    ) -> [SSHConfigHostSuggestion] {
        guard maxBytes > 0,
              let handle = try? FileHandle(forReadingFrom: configURL) else {
            return []
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes),
              !data.isEmpty else {
            return []
        }
        let content = String(decoding: data, as: UTF8.self)
        return parse(content: content)
    }

    private static func stripComment(_ line: Substring) -> Substring {
        var inQuotes = false
        var idx = line.startIndex
        while idx < line.endIndex {
            let char = line[idx]
            if char == "\"" {
                inQuotes.toggle()
            } else if char == "#" && !inQuotes {
                return line[..<idx]
            }
            idx = line.index(after: idx)
        }
        return line
    }

    private static func splitDirective(_ line: Substring) -> (Substring, Substring)? {
        guard let sepIndex = line.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == "=" }) else {
            return nil
        }
        let key = trimSpaces(line[..<sepIndex])
        var rest = trimSpaces(line[line.index(after: sepIndex)...])
        if rest.first == "=" {
            rest = trimSpaces(rest.dropFirst())
        }
        guard !key.isEmpty, !rest.isEmpty else { return nil }
        return (key, rest)
    }

    private static func trimSpaces(_ slice: Substring) -> Substring {
        var start = slice.startIndex
        var end = slice.endIndex
        while start < end && isHorizontalWhitespace(slice[start]) {
            start = slice.index(after: start)
        }
        while end > start && isHorizontalWhitespace(slice[slice.index(before: end)]) {
            end = slice.index(before: end)
        }
        return slice[start..<end]
    }

    private static func isHorizontalWhitespace(_ char: Character) -> Bool {
        char == " " || char == "\t"
    }

    private static func equalsCaseInsensitiveASCII(_ slice: Substring, _ lowerLiteral: StaticString) -> Bool {
        let utf8 = slice.utf8
        return lowerLiteral.withUTF8Buffer { target in
            guard utf8.count == target.count else { return false }
            var i = utf8.startIndex
            for t in target {
                var b = utf8[i]
                if b >= 0x41 && b <= 0x5A { b &+= 32 }
                if b != t { return false }
                i = utf8.index(after: i)
            }
            return true
        }
    }

    private static func tokenizePatterns(_ value: Substring) -> [String] {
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
