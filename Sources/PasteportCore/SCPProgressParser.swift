import Foundation

public enum SCPProgressParser {
    /// Parses a percentage (e.g. `42%` or `100%`) from `scp` output if present.
    /// Returns `nil` when `scp` produces no progress lines (typical for non-TTY pipes).
    public static func parseFraction(from outputChunk: String) -> Double? {
        let lines = outputChunk.split(whereSeparator: { $0 == "\r" || $0 == "\n" })
        for segment in lines.reversed() {
            let text = String(segment)
            if let pct = extractPercent(from: text) {
                return min(1.0, max(0.0, Double(pct) / 100.0))
            }
        }
        return nil
    }

    private static func extractPercent(from line: String) -> Int? {
        guard let percentIndex = line.lastIndex(of: "%") else { return nil }
        var start = percentIndex
        while start > line.startIndex {
            let prev = line.index(before: start)
            if line[prev].isNumber {
                start = prev
            } else {
                break
            }
        }
        guard start < percentIndex else { return nil }
        // Require whitespace before the digits or start of string so filenames like "foo50%bar" aren't parsed awkwardly.
        if start > line.startIndex {
            let before = line[line.index(before: start)]
            if !before.isWhitespace {
                return nil
            }
        }
        let numberString = String(line[start..<percentIndex])
        guard let value = Int(numberString), (0...100).contains(value) else {
            return nil
        }
        return value
    }
}
