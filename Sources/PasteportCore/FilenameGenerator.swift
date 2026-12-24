import Foundation

public enum FilenameGenerator {
    public static let maxFilenameUTF8Bytes = 200
    public static let maxExtensionUTF8Bytes = 32
    public static let fallbackFilename = "pasteport-file"

    private static let gregorianCalendar = Calendar(identifier: .gregorian)
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
    private static let knownCompoundExtensions: [String] = [
        ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst"
    ]

    /// Generates a unique PNG filename like `pasteport-2026-12-24-013000-a1b2c3.png`.
    public static func generateImageFilename(
        date: Date = Date(),
        randomHex: String? = nil,
        timeZone: TimeZone = .current
    ) -> String {
        let c = gregorianCalendar.dateComponents(in: timeZone, from: date)
        var out = String()
        out.reserveCapacity(37)
        out.append("pasteport-")
        appendPadded(c.year ?? 2026, width: 4, to: &out)
        out.append("-")
        appendPadded(c.month ?? 1, width: 2, to: &out)
        out.append("-")
        appendPadded(c.day ?? 1, width: 2, to: &out)
        out.append("-")
        appendPadded(c.hour ?? 0, width: 2, to: &out)
        appendPadded(c.minute ?? 0, width: 2, to: &out)
        appendPadded(c.second ?? 0, width: 2, to: &out)
        out.append("-")
        if let randomHex {
            var count = 0
            for scalar in randomHex.unicodeScalars {
                if count == 6 { break }
                if let lower = lowerHexChar(scalar) {
                    out.append(lower)
                    count += 1
                }
            }
            while count < 6 {
                out.append("0")
                count += 1
            }
        } else {
            let value = UInt32.random(in: 0...0xFFFFFF)
            for shift in stride(from: 20, through: 0, by: -4) {
                let nibble = Int((value >> shift) & 0xF)
                out.append(Character(UnicodeScalar(hexDigits[nibble])))
            }
        }
        out.append(".png")
        return out
    }

    /// Generates a strictly ASCII-safe hidden temporary filename for staged SCP uploads.
    public static func makeTempRemoteName(token: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()) -> String {
        var safe = String()
        safe.reserveCapacity(min(32, token.count))
        for scalar in token.unicodeScalars {
            if safe.count == 32 { break }
            let v = scalar.value
            if v >= 0x30 && v <= 0x39 {
                safe.unicodeScalars.append(scalar)
            } else if v >= 0x61 && v <= 0x7A {
                safe.unicodeScalars.append(scalar)
            } else if v >= 0x41 && v <= 0x5A, let lower = UnicodeScalar(v + 32) {
                safe.unicodeScalars.append(lower)
            }
        }
        let trimmed = safe.isEmpty ? "upload" : safe
        return ".pasteport-tmp-\(trimmed).part"
    }

    /// Sanitizes an arbitrary filename for safe remote storage in a single pass
    /// without mangling ordinary names.
    public static func sanitizeFilename(_ raw: String) -> String {
        // Locate basename after the last non-trailing POSIX or Windows separator.
        let scalars = raw.unicodeScalars
        var end = scalars.endIndex
        while end > scalars.startIndex {
            let prev = scalars.index(before: end)
            let s = scalars[prev]
            if s == "/" || s == "\\" {
                end = prev
            } else {
                break
            }
        }
        var start = end
        while start > scalars.startIndex {
            let prev = scalars.index(before: start)
            let s = scalars[prev]
            if s == "/" || s == "\\" {
                break
            }
            start = prev
        }

        // Single pass: strip control chars, replace ':', collapse whitespace runs, trim ends.
        var result = String()
        result.reserveCapacity(scalars.distance(from: start, to: end))
        var pendingSpace = false
        var idx = start
        while idx < end {
            let s = scalars[idx]
            idx = scalars.index(after: idx)
            if s.value < 0x20 || s.value == 0x7F {
                if s == "\n" || s == "\r" || s == "\t" {
                    if !result.isEmpty { pendingSpace = true }
                }
                continue
            }
            if CharacterSet.whitespacesAndNewlines.contains(s) {
                if !result.isEmpty {
                    pendingSpace = true
                }
                continue
            }
            if pendingSpace {
                result.append(" ")
                pendingSpace = false
            }
            if s == ":" {
                result.append("-")
            } else {
                result.unicodeScalars.append(s)
            }
        }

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
        truncatedStem.reserveCapacity(allowedStemBytes)
        var usedBytes = 0
        for char in stem {
            let charBytes = char.utf8.count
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

    private static func appendPadded(_ value: Int, width: Int, to output: inout String) {
        let clamped = max(0, value)
        let raw = String(clamped)
        if raw.count < width {
            output.append(String(repeating: "0", count: width - raw.count))
        }
        output.append(raw)
    }

    private static func lowerHexChar(_ scalar: UnicodeScalar) -> Character? {
        let v = scalar.value
        if (v >= 0x30 && v <= 0x39) || (v >= 0x61 && v <= 0x66) {
            return Character(scalar)
        }
        if v >= 0x41 && v <= 0x46, let lower = UnicodeScalar(v + 32) {
            return Character(lower)
        }
        return nil
    }
}
