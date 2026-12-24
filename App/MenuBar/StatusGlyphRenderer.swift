import AppKit

public enum StatusGlyphState: Equatable, Hashable, Sendable {
    case idle
    case uploading
    case success
    case error
}

public enum StatusGlyphRenderer {
    private static let lock = NSLock()
    private static var cache: [StatusGlyphState: NSImage] = [:]

    public static func image(for state: StatusGlyphState) -> NSImage {
        lock.lock()
        if let cached = cache[state] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let size = NSSize(width: 20, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            // Left clipboard silhouette
            let cardRect = NSRect(x: 1.5, y: 2.5, width: 9.0, height: 12.0)
            let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 1.8, yRadius: 1.8)
            cardPath.lineWidth = 1.4
            cardPath.stroke()

            // Clipboard top clip tab
            let clipRect = NSRect(x: 3.9, y: 13.6, width: 4.2, height: 2.0)
            NSBezierPath(roundedRect: clipRect, xRadius: 0.9, yRadius: 0.9).fill()

            // Portal vertical bar arc
            let portal = NSBezierPath()
            portal.move(to: NSPoint(x: 12.3, y: 3.2))
            portal.curve(to: NSPoint(x: 12.3, y: 14.8), controlPoint1: NSPoint(x: 13.9, y: 6.2), controlPoint2: NSPoint(x: 13.9, y: 11.8))
            portal.lineWidth = 1.25
            portal.lineCapStyle = .round
            portal.stroke()

            // Arrow exiting rightward from clipboard through portal
            let shaft = NSBezierPath()
            shaft.move(to: NSPoint(x: 5.5, y: 8.5))
            shaft.line(to: NSPoint(x: 16.5, y: 8.5))
            shaft.lineWidth = 1.5
            shaft.lineCapStyle = .round
            shaft.stroke()

            let head = NSBezierPath()
            head.move(to: NSPoint(x: 14.2, y: 11.0))
            head.line(to: NSPoint(x: 17.0, y: 8.5))
            head.line(to: NSPoint(x: 14.2, y: 6.0))
            head.lineWidth = 1.5
            head.lineCapStyle = .round
            head.lineJoinStyle = .round
            head.stroke()

            // Subtle state indicator badge in lower-right corner
            switch state {
            case .idle:
                break
            case .uploading:
                let dot = NSBezierPath(ovalIn: NSRect(x: 15.0, y: 1.5, width: 3.4, height: 3.4))
                dot.fill()
            case .success:
                let check = NSBezierPath()
                check.move(to: NSPoint(x: 13.8, y: 2.8))
                check.line(to: NSPoint(x: 15.2, y: 1.5))
                check.line(to: NSPoint(x: 18.2, y: 4.5))
                check.lineWidth = 1.5
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                check.stroke()
            case .error:
                let stem = NSBezierPath()
                stem.move(to: NSPoint(x: 16.8, y: 5.0))
                stem.line(to: NSPoint(x: 16.8, y: 3.1))
                stem.lineWidth = 1.6
                stem.lineCapStyle = .round
                stem.stroke()
                NSBezierPath(ovalIn: NSRect(x: 16.0, y: 1.1, width: 1.6, height: 1.6)).fill()
            }
            return true
        }
        image.isTemplate = true
        lock.lock()
        cache[state] = image
        lock.unlock()
        return image
    }
}
