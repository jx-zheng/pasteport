import Foundation

public enum FilenameGenerator {
    public static let maxFilenameUTF8Bytes = 200
    public static let maxExtensionUTF8Bytes = 32
    public static let fallbackFilename = "pasteport-file"

    private static let knownCompoundExtensions: [String] = [
        ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst"
    ]

    /// Generates a unique PNG filename like `pasteport-2026-12-24-013000-a1b2c3.png`.
    public static func generateImageFilename(
        date: Date = Date(),
        randomHex: String? = nil,
        timeZone: TimeZone = .current
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let stamp = String(
            format: "%04d-%02d-%02d-%02d%02d%02d",
            c.year ?? 2026,
            c.month ?? 1,
            c.day ?? 1,
            c.hour ?? 0,
            c.minute ?? 0,
            c.second ?? 0
        )
        let suffix: String
        if let randomHex {
            let cleaned = randomHex.lowercased().filter { $0.isHexDigit }
            suffix = String(cleaned.prefix(6)).padding(toLength: 6, withPad: "0", startingAt: 0)
        } else {
            let value = UInt32.random(in: 0...0xFFFFFF)
            suffix = String(format: "%06x", value)
        }
        return "pasteport-\(stamp)-\(suffix).png"
    }

    /// Generates a strictly ASCII-safe hidden temporary filename for staged SCP uploads.
    public static func makeTempRemoteName(token: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()) -> String {
        let safe = token.lowercased().filter { ($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let trimmed = safe.isEmpty ? "upload" : String(safe.prefix(32))
        return ".pasteport-tmp-\(trimmed).part"
    }

    /// Sanitizes an arbitrary filename for safe remote storage without mangling ordinary names.
    public static func sanitizeFilename(_ raw: String) -> String {
        // Extract basename across both POSIX and Windows separators.
        let normalizedSeparators = raw.replacingOccurrences(of: "\\", with: "/")
        let rawBase = normalizedSeparators.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init) ?? ""

        var cleaned = String()
        cleaned.reserveCapacity(rawBase.count)
        for scalar in rawBase.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F {
                continue
            }
            if scalar == "/" || scalar == "\\" || scalar == ":" {
                cleaned.append("-")
            } else {
                cleaned.unicodeScalars.append(scalar)
            }
        }

        // Collapse runs of whitespace and trim ends.
        let collapsed = cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        var result = collapsed
        // Prevent ".", "..", and hidden dotfiles from colliding with temp/system files.
        while result.hasPrefix(".") {
            result.removeFirst()
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.hasPrefix("-") {
            result = "_" + result
        }
        if result.isEmpty {
            return fallbackFilename
        }

        return truncatePreservingExtension(result, maxBytes: maxFilenameUTF8Bytes)
    }

    public static func splitStemAndExtension(_ filename: String) -> (stem: String, ext: String) {
        let lower = filename.lowercased()
        for compound in knownCompoundExtensions {
            if lower.hasSuffix(compound), filename.count > compound.count {
                let splitIndex = filename.index(filename.endIndex, offsetBy: -compound.count)
                let stem = String(filename[..<splitIndex])
                let ext = String(filename[splitIndex...])
                return (stem, ext)
            }
        }
        if let dot = filename.lastIndex(of: "."), dot != filename.startIndex {
            let ext = String(filename[dot...])
            let stem = String(filename[..<dot])
            if ext.utf8.count <= maxExtensionUTF8Bytes && !stem.isEmpty {
                return (stem, ext)
            }
        }
        return (filename, "")
    }

    private static func truncatePreservingExtension(_ filename: String, maxBytes: Int) -> String {
        if filename.utf8.count <= maxBytes {
            return filename
        }
        let (stem, ext) = splitStemAndExtension(filename)
        let allowedStemBytes = max(1, maxBytes - ext.utf8.count)
        var truncatedStem = ""
        var usedBytes = 0
        for char in stem {
            let charBytes = String(char).utf8.count
            if usedBytes + charBytes > allowedStemBytes {
                break
            }
            truncatedStem.append(char)
            usedBytes += charBytes
        }
        truncatedStem = truncatedStem.trimmingCharacters(in: .whitespacesAndNewlines)
        if truncatedStem.isEmpty {
            return fallbackFilename + ext
        }
        return truncatedStem + ext
    }
}
