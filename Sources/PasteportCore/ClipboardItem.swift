import Foundation

public enum ImageSourceFormat: String, Codable, Equatable, Sendable {
    case png
    case tiffConvertedToPNG
    case otherConvertedToPNG

    public var displayLabel: String {
        switch self {
        case .png:
            return "PNG image"
        case .tiffConvertedToPNG:
            return "TIFF image (converts to PNG)"
        case .otherConvertedToPNG:
            return "Image (converts to PNG)"
        }
    }
}

public struct LocalFileItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let originalName: String
    public let sanitizedName: String
    public let sizeBytes: Int64

    public init(
        url: URL,
        originalName: String? = nil,
        sanitizedName: String? = nil,
        sizeBytes: Int64
    ) {
        let orig = originalName ?? url.lastPathComponent
        self.id = url.path
        self.url = url
        self.originalName = orig
        self.sanitizedName = sanitizedName ?? FilenameGenerator.sanitizeFilename(orig)
        self.sizeBytes = max(0, sizeBytes)
    }
}

public struct ClipboardImageDescriptor: Equatable, Hashable, Sendable {
    public let suggestedFilename: String
    public let width: Int
    public let height: Int
    public let sizeBytes: Int64
    public let sourceFormat: ImageSourceFormat

    public init(
        suggestedFilename: String,
        width: Int,
        height: Int,
        sizeBytes: Int64,
        sourceFormat: ImageSourceFormat
    ) {
        self.suggestedFilename = suggestedFilename
        self.width = max(0, width)
        self.height = max(0, height)
        self.sizeBytes = max(0, sizeBytes)
        self.sourceFormat = sourceFormat
    }

    public var dimensionsLabel: String? {
        guard width > 0, height > 0 else { return nil }
        return "\(width) × \(height)"
    }
}

public enum ClipboardPayloadKind: Equatable, Sendable {
    case files([LocalFileItem])
    case image(ClipboardImageDescriptor)
    case plainTextOnly
    case empty
    case unsupported
}

public enum ClipboardClassification {
    /// Classifies clipboard contents in strict priority order:
    /// 1. File URLs (Finder copy)
    /// 2. PNG image data
    /// 3. TIFF image data (converted to PNG on upload)
    /// 4. Other convertible image data
    /// 5. Plain text only (not uploaded in v1)
    /// 6. Empty or unsupported
    public static func classify(
        files: [LocalFileItem],
        hasPNG: Bool,
        hasTIFF: Bool,
        hasOtherImage: Bool = false,
        hasPlainText: Bool,
        hasAnyItem: Bool,
        pngDescriptor: (() -> ClipboardImageDescriptor)? = nil,
        tiffDescriptor: (() -> ClipboardImageDescriptor)? = nil,
        otherImageDescriptor: (() -> ClipboardImageDescriptor)? = nil
    ) -> ClipboardPayloadKind {
        if !files.isEmpty {
            return .files(files)
        }
        if hasPNG {
            let desc = pngDescriptor?() ?? ClipboardImageDescriptor(
                suggestedFilename: FilenameGenerator.generateImageFilename(),
                width: 0,
                height: 0,
                sizeBytes: 0,
                sourceFormat: .png
            )
            return .image(desc)
        }
        if hasTIFF {
            let desc = tiffDescriptor?() ?? ClipboardImageDescriptor(
                suggestedFilename: FilenameGenerator.generateImageFilename(),
                width: 0,
                height: 0,
                sizeBytes: 0,
                sourceFormat: .tiffConvertedToPNG
            )
            return .image(desc)
        }
        if hasOtherImage {
            let desc = otherImageDescriptor?() ?? ClipboardImageDescriptor(
                suggestedFilename: FilenameGenerator.generateImageFilename(),
                width: 0,
                height: 0,
                sizeBytes: 0,
                sourceFormat: .otherConvertedToPNG
            )
            return .image(desc)
        }
        if hasPlainText {
            return .plainTextOnly
        }
        if !hasAnyItem {
            return .empty
        }
        return .unsupported
    }
}

public enum ByteFormatting {
    public static func string(fromBytes bytes: Int64) -> String {
        let clamped = max(0, bytes)
        if clamped < 1_000 {
            return "\(clamped) B"
        }
        let kb = Double(clamped) / 1_000.0
        if kb < 1_000.0 {
            return kb < 10.0 ? String(format: "%.1f KB", kb) : String(format: "%.0f KB", kb)
        }
        let mb = kb / 1_000.0
        if mb < 1_000.0 {
            return mb < 100.0 ? String(format: "%.1f MB", mb) : String(format: "%.0f MB", mb)
        }
        let gb = mb / 1_000.0
        return String(format: "%.2f GB", gb)
    }
}
