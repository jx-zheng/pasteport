import AppKit
import Foundation
import ImageIO
import PasteportCore
import UniformTypeIdentifiers

public struct ClipboardPreviewSnapshot {
    public let payload: ClipboardPayloadKind
    public let thumbnail: NSImage?
    public let message: String?
    public let totalBytes: Int64
    public let changeCount: Int

    public init(
        payload: ClipboardPayloadKind,
        thumbnail: NSImage?,
        message: String? = nil,
        totalBytes: Int64 = 0,
        changeCount: Int = 0
    ) {
        self.payload = payload
        self.thumbnail = thumbnail
        self.message = message
        self.totalBytes = totalBytes
        self.changeCount = changeCount
    }
}

public enum CapturedClipboardInput: Sendable {
    case files(items: [UploadInputItem], changeCount: Int, totalBytes: Int64)
    case png(data: Data, filename: String, changeCount: Int)
    case tiff(data: Data, filename: String, changeCount: Int)

    public var changeCount: Int {
        switch self {
        case .files(_, let count, _), .png(_, _, let count), .tiff(_, _, let count):
            return count
        }
    }
}

public final class MaterializedUploadBatch: @unchecked Sendable {
    public let items: [UploadInputItem]
    public let sourceChangeCount: Int
    public let totalBytes: Int64
    private let tempDirectory: URL?
    private let lock = NSLock()
    private var cleanedUp = false

    init(
        items: [UploadInputItem],
        sourceChangeCount: Int,
        totalBytes: Int64,
        tempDirectory: URL?
    ) {
        self.items = items
        self.sourceChangeCount = sourceChangeCount
        self.totalBytes = totalBytes
        self.tempDirectory = tempDirectory
    }

    public func cleanup() {
        let directoryToRemove: URL?
        lock.lock()
        if cleanedUp {
            directoryToRemove = nil
        } else {
            cleanedUp = true
            directoryToRemove = tempDirectory
        }
        lock.unlock()

        if let directoryToRemove {
            try? FileManager.default.removeItem(at: directoryToRemove)
        }
    }

    deinit {
        cleanup()
    }
}

public enum ClipboardWriteOutcome: Equatable, Sendable {
    case copied
    case skippedClipboardChanged
}

public final class ClipboardService {
    private static let thumbnailMaxPixelSize = 128

    private let pasteboard: NSPasteboard
    private let fileManager: FileManager

    public init(pasteboard: NSPasteboard = .general, fileManager: FileManager = .default) {
        self.pasteboard = pasteboard
        self.fileManager = fileManager
    }

    public var currentChangeCount: Int {
        pasteboard.changeCount
    }

    /// Reads the current pasteboard only when explicitly called (never polls continuously).
    /// Uses ImageIO header metadata and thumbnailing to avoid decoding full-resolution bitmaps
    /// or retaining backing stores inside NSImage drawingHandler closures.
    public func inspectPreview() -> ClipboardPreviewSnapshot {
        autoreleasepool {
            let changeCount = pasteboard.changeCount
            let fileURLs = extractFileURLs()
            if !fileURLs.isEmpty {
                var fileItems: [LocalFileItem] = []
                fileItems.reserveCapacity(fileURLs.count)
                var rejectedFolder: String?
                var missingFile: String?
                var total: Int64 = 0
                for url in fileURLs {
                    var isDir: ObjCBool = false
                    guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else {
                        missingFile = url.lastPathComponent
                        continue
                    }
                    if isDir.boolValue {
                        rejectedFolder = url.lastPathComponent
                        continue
                    }
                    let size = Self.fileSize(of: url)
                    total += size
                    fileItems.append(LocalFileItem(url: url, sizeBytes: size))
                }
                if !fileItems.isEmpty {
                    let thumb = makeThumbnail(forFile: fileItems[0].url)
                    let note: String?
                    if let rejectedFolder {
                        note = "Skipped folder '\(rejectedFolder)' (files only in v1)."
                    } else {
                        note = nil
                    }
                    return ClipboardPreviewSnapshot(
                        payload: .files(fileItems),
                        thumbnail: thumb,
                        message: note,
                        totalBytes: total,
                        changeCount: changeCount
                    )
                }
                if let rejectedFolder {
                    return ClipboardPreviewSnapshot(
                        payload: .unsupported,
                        thumbnail: nil,
                        message: "Folders like '\(rejectedFolder)' aren't supported in v1. Copy one or more files or an image instead.",
                        totalBytes: 0,
                        changeCount: changeCount
                    )
                }
                if let missingFile {
                    return ClipboardPreviewSnapshot(
                        payload: .unsupported,
                        thumbnail: nil,
                        message: "'\(missingFile)' no longer exists on disk.",
                        totalBytes: 0,
                        changeCount: changeCount
                    )
                }
            }

            if let pngData = pasteboard.data(forType: .png), !pngData.isEmpty {
                let (thumb, w, h) = imagePreview(from: pngData)
                let desc = ClipboardImageDescriptor(
                    suggestedFilename: FilenameGenerator.generateImageFilename(),
                    width: w,
                    height: h,
                    sizeBytes: Int64(pngData.count),
                    sourceFormat: .png
                )
                return ClipboardPreviewSnapshot(
                    payload: .image(desc),
                    thumbnail: thumb,
                    totalBytes: desc.sizeBytes,
                    changeCount: changeCount
                )
            }

            if let tiffData = pasteboard.data(forType: .tiff), !tiffData.isEmpty {
                // Report raw TIFF byte count during preview instead of blocking the main thread
                // with a full TIFF-to-PNG re-encode just to estimate the label.
                let (thumb, w, h) = imagePreview(from: tiffData)
                let desc = ClipboardImageDescriptor(
                    suggestedFilename: FilenameGenerator.generateImageFilename(),
                    width: w,
                    height: h,
                    sizeBytes: Int64(tiffData.count),
                    sourceFormat: .tiffConvertedToPNG
                )
                return ClipboardPreviewSnapshot(
                    payload: .image(desc),
                    thumbnail: thumb,
                    totalBytes: desc.sizeBytes,
                    changeCount: changeCount
                )
            }

            let hasPlainText = (pasteboard.string(forType: .string)?.isEmpty == false)
            let hasAnyItem = !(pasteboard.types ?? []).isEmpty
            let classified = ClipboardClassification.classify(
                files: [],
                hasPNG: false,
                hasTIFF: false,
                hasOtherImage: false,
                hasPlainText: hasPlainText,
                hasAnyItem: hasAnyItem
            )
            let message: String
            switch classified {
            case .plainTextOnly:
                message = "Plain text isn't uploaded in v1. Copy an image or file from Finder first."
            case .empty:
                message = "Your clipboard is empty. Copy an image or file from Finder first."
            default:
                message = "Clipboard contents aren't a supported image or file."
            }
            return ClipboardPreviewSnapshot(
                payload: classified,
                thumbnail: nil,
                message: message,
                totalBytes: 0,
                changeCount: changeCount
            )
        }
    }

    /// Reads and validates pasteboard contents quickly on the caller's thread (typically MainActor)
    /// without running expensive image transcoding or temp-file writes.
    public func captureUploadInput() throws -> CapturedClipboardInput {
        let changeCount = pasteboard.changeCount
        let fileURLs = extractFileURLs()
        if !fileURLs.isEmpty {
            var uploadItems: [UploadInputItem] = []
            uploadItems.reserveCapacity(fileURLs.count)
            var total: Int64 = 0
            for url in fileURLs {
                var isDir: ObjCBool = false
                guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else {
                    throw PasteportError(
                        stage: .clipboard,
                        summary: "Copied file not found",
                        detail: "'\(url.lastPathComponent)' is no longer available on disk."
                    )
                }
                if isDir.boolValue {
                    throw PasteportError(
                        stage: .clipboard,
                        summary: "Folders aren't supported",
                        detail: "'\(url.lastPathComponent)' is a folder. Copy individual files or an image in v1."
                    )
                }
                let size = Self.fileSize(of: url)
                let sanitized = FilenameGenerator.sanitizeFilename(url.lastPathComponent)
                uploadItems.append(UploadInputItem(localURL: url, desiredFilename: sanitized, sizeBytes: size))
                total += size
            }
            return .files(items: uploadItems, changeCount: changeCount, totalBytes: total)
        }

        let filename = FilenameGenerator.generateImageFilename()
        if let pngData = pasteboard.data(forType: .png), !pngData.isEmpty {
            return .png(data: pngData, filename: filename, changeCount: changeCount)
        }

        if let tiffData = pasteboard.data(forType: .tiff), !tiffData.isEmpty {
            return .tiff(data: tiffData, filename: filename, changeCount: changeCount)
        }

        let hasPlainText = (pasteboard.string(forType: .string)?.isEmpty == false)
        if hasPlainText {
            throw PasteportError(
                stage: .clipboard,
                summary: "Plain text isn't uploaded",
                detail: "Copy an image or one or more files from Finder before uploading."
            )
        }
        let hasAnyItem = !(pasteboard.types ?? []).isEmpty
        if !hasAnyItem {
            throw PasteportError(
                stage: .clipboard,
                summary: "Clipboard is empty",
                detail: "Copy an image or one or more files from Finder before uploading."
            )
        }
        throw PasteportError(
            stage: .clipboard,
            summary: "Unsupported clipboard item",
            detail: "Pasteport uploads Finder files, PNG images, and TIFF images (converted to PNG)."
        )
    }

    /// Stages captured clipboard bytes to disk safely (suitable for background threads without
    /// constructing `ClipboardService` or touching `NSPasteboard.general`).
    /// TIFF payloads are streamed directly to a PNG file via ImageIO without holding a second
    /// full-size encoded Data buffer or NSBitmapImageRep in memory.
    public static func stageCapturedInput(
        _ input: CapturedClipboardInput,
        fileManager: FileManager = .default
    ) throws -> MaterializedUploadBatch {
        try autoreleasepool {
            switch input {
            case .files(let items, let changeCount, let totalBytes):
                return MaterializedUploadBatch(
                    items: items,
                    sourceChangeCount: changeCount,
                    totalBytes: totalBytes,
                    tempDirectory: nil
                )
            case .png(let pngData, let filename, let changeCount):
                return try writeTempImage(pngData: pngData, filename: filename, changeCount: changeCount, fileManager: fileManager)
            case .tiff(let tiffData, let filename, let changeCount):
                return try streamTIFFAsTempPNG(tiffData: tiffData, filename: filename, changeCount: changeCount, fileManager: fileManager)
            }
        }
    }

    public func stageCapturedInput(_ input: CapturedClipboardInput) throws -> MaterializedUploadBatch {
        try Self.stageCapturedInput(input, fileManager: fileManager)
    }

    public func materializeForUpload() throws -> MaterializedUploadBatch {
        let input = try captureUploadInput()
        return try Self.stageCapturedInput(input, fileManager: fileManager)
    }

    /// Writes the remote path back to the clipboard unless the user copied something else mid-upload.
    public func writeRemotePath(_ text: String, expectedChangeCount: Int?) -> ClipboardWriteOutcome {
        if let expectedChangeCount, pasteboard.changeCount != expectedChangeCount {
            return .skippedClipboardChanged
        }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return .copied
    }

    private static func makePrivateTempDirectory(fileManager: FileManager) throws -> URL {
        let tempDir = fileManager.temporaryDirectory
            .appendingPathComponent("Pasteport-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(
            at: tempDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
        )
        return tempDir
    }

    private static func writeTempImage(
        pngData: Data,
        filename: String,
        changeCount: Int,
        fileManager: FileManager
    ) throws -> MaterializedUploadBatch {
        let tempDir = try makePrivateTempDirectory(fileManager: fileManager)
        do {
            let fileURL = tempDir.appendingPathComponent(filename, isDirectory: false)
            try pngData.write(to: fileURL, options: [.atomic])
            try? fileManager.setAttributes([.posixPermissions: NSNumber(value: Int16(0o600))], ofItemAtPath: fileURL.path)
            let item = UploadInputItem(localURL: fileURL, desiredFilename: filename, sizeBytes: Int64(pngData.count))
            return MaterializedUploadBatch(
                items: [item],
                sourceChangeCount: changeCount,
                totalBytes: Int64(pngData.count),
                tempDirectory: tempDir
            )
        } catch {
            try? fileManager.removeItem(at: tempDir)
            throw PasteportError(
                stage: .clipboard,
                summary: "Could not stage image",
                detail: error.localizedDescription
            )
        }
    }

    private static func streamTIFFAsTempPNG(
        tiffData: Data,
        filename: String,
        changeCount: Int,
        fileManager: FileManager
    ) throws -> MaterializedUploadBatch {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(tiffData as CFData, sourceOptions),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, sourceOptions) else {
            throw PasteportError(
                stage: .clipboard,
                summary: "Could not convert clipboard image",
                detail: "Failed to decode TIFF clipboard data."
            )
        }

        let tempDir = try makePrivateTempDirectory(fileManager: fileManager)
        let fileURL = tempDir.appendingPathComponent(filename, isDirectory: false)
        guard let destination = CGImageDestinationCreateWithURL(
            fileURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            try? fileManager.removeItem(at: tempDir)
            throw PasteportError(
                stage: .clipboard,
                summary: "Could not stage image",
                detail: "Failed to create PNG encoder destination."
            )
        }

        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            try? fileManager.removeItem(at: tempDir)
            throw PasteportError(
                stage: .clipboard,
                summary: "Could not convert clipboard image",
                detail: "Failed to write converted PNG image."
            )
        }

        try? fileManager.setAttributes([.posixPermissions: NSNumber(value: Int16(0o600))], ofItemAtPath: fileURL.path)
        let bytes = fileSize(of: fileURL)
        let item = UploadInputItem(localURL: fileURL, desiredFilename: filename, sizeBytes: bytes)
        return MaterializedUploadBatch(
            items: [item],
            sourceChangeCount: changeCount,
            totalBytes: bytes,
            tempDirectory: tempDir
        )
    }

    private func extractFileURLs() -> [URL] {
        guard let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else {
            return []
        }
        return objects.filter(\.isFileURL)
    }

    private static func fileSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    private func imagePreview(from data: Data) -> (NSImage?, Int, Int) {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return (nil, 0, 0)
        }
        let (width, height) = readPixelDimensions(from: source)
        let thumb = makeCGThumbnail(from: source)
        return (thumb, width, height)
    }

    private func readPixelDimensions(from source: CGImageSource) -> (Int, Int) {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any] else {
            return (0, 0)
        }
        let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        return (w, h)
    }

    private func makeThumbnail(forFile url: URL) -> NSImage? {
        if let type = UTType(filenameExtension: url.pathExtension),
           type.conforms(to: .image),
           let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let thumb = makeCGThumbnail(from: source) {
            return thumb
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 48, height: 48)
        return icon
    }

    private func makeCGThumbnail(from source: CGImageSource) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.thumbnailMaxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        // Explicitly wrap the small CGImage directly so no full-resolution NSImage is retained.
        return NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
    }
}
