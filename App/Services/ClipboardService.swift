import AppKit
import Foundation
import PasteportCore
import UniformTypeIdentifiers

public struct ClipboardPreviewSnapshot: Sendable {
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

public final class MaterializedUploadBatch {
    public let items: [UploadInputItem]
    public let sourceChangeCount: Int
    public let totalBytes: Int64
    private let tempDirectory: URL?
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
        guard !cleanedUp else { return }
        cleanedUp = true
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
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
    private let pasteboard: NSPasteboard
    private let fileManager: FileManager

    public init(pasteboard: NSPasteboard = .general, fileManager: FileManager = .default) {
        self.pasteboard = pasteboard
        self.fileManager = fileManager
    }

    /// Reads the current pasteboard only when explicitly called (never polls continuously).
    public func inspectPreview() -> ClipboardPreviewSnapshot {
        let changeCount = pasteboard.changeCount
        let fileURLs = extractFileURLs()
        if !fileURLs.isEmpty {
            var fileItems: [LocalFileItem] = []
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
                let size = fileSize(of: url)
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
            let (img, w, h) = imageMetadata(from: pngData)
            let desc = ClipboardImageDescriptor(
                suggestedFilename: FilenameGenerator.generateImageFilename(),
                width: w,
                height: h,
                sizeBytes: Int64(pngData.count),
                sourceFormat: .png
            )
            return ClipboardPreviewSnapshot(
                payload: .image(desc),
                thumbnail: img.map { downscaledThumbnail(from: $0) },
                totalBytes: desc.sizeBytes,
                changeCount: changeCount
            )
        }

        if let tiffData = pasteboard.data(forType: .tiff), !tiffData.isEmpty {
            let (img, w, h) = imageMetadata(from: tiffData)
            let estimatedBytes = estimatePNGSize(from: tiffData) ?? Int64(tiffData.count)
            let desc = ClipboardImageDescriptor(
                suggestedFilename: FilenameGenerator.generateImageFilename(),
                width: w,
                height: h,
                sizeBytes: estimatedBytes,
                sourceFormat: .tiffConvertedToPNG
            )
            return ClipboardPreviewSnapshot(
                payload: .image(desc),
                thumbnail: img.map { downscaledThumbnail(from: $0) },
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

    public func materializeForUpload() throws -> MaterializedUploadBatch {
        let changeCount = pasteboard.changeCount
        let fileURLs = extractFileURLs()
        if !fileURLs.isEmpty {
            var uploadItems: [UploadInputItem] = []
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
                let size = fileSize(of: url)
                let sanitized = FilenameGenerator.sanitizeFilename(url.lastPathComponent)
                uploadItems.append(UploadInputItem(localURL: url, desiredFilename: sanitized, sizeBytes: size))
                total += size
            }
            return MaterializedUploadBatch(
                items: uploadItems,
                sourceChangeCount: changeCount,
                totalBytes: total,
                tempDirectory: nil
            )
        }

        let filename = FilenameGenerator.generateImageFilename()
        if let pngData = pasteboard.data(forType: .png), !pngData.isEmpty {
            return try writeTempImage(pngData: pngData, filename: filename, changeCount: changeCount)
        }

        if let tiffData = pasteboard.data(forType: .tiff), !tiffData.isEmpty {
            guard let rep = NSBitmapImageRep(data: tiffData),
                  let pngData = rep.representation(using: .png, properties: [:]) else {
                throw PasteportError(
                    stage: .clipboard,
                    summary: "Could not convert clipboard image",
                    detail: "Failed to convert TIFF clipboard data to PNG."
                )
            }
            return try writeTempImage(pngData: pngData, filename: filename, changeCount: changeCount)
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

    /// Writes the remote path back to the clipboard unless the user copied something else mid-upload.
    public func writeRemotePath(_ text: String, expectedChangeCount: Int?) -> ClipboardWriteOutcome {
        if let expectedChangeCount, pasteboard.changeCount != expectedChangeCount {
            return .skippedClipboardChanged
        }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return .copied
    }

    private func writeTempImage(pngData: Data, filename: String, changeCount: Int) throws -> MaterializedUploadBatch {
        let tempDir = fileManager.temporaryDirectory
            .appendingPathComponent("Pasteport-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(
                at: tempDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
            )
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

    private func extractFileURLs() -> [URL] {
        guard let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else {
            return []
        }
        return objects.filter(\.isFileURL)
    }

    private func fileSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    private func imageMetadata(from data: Data) -> (NSImage?, Int, Int) {
        if let rep = NSBitmapImageRep(data: data) {
            let image = NSImage(size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
            image.addRepresentation(rep)
            return (image, rep.pixelsWide, rep.pixelsHigh)
        }
        let image = NSImage(data: data)
        return (image, Int(image?.size.width ?? 0), Int(image?.size.height ?? 0))
    }

    private func estimatePNGSize(from tiffData: Data) -> Int64? {
        // Avoid expensive re-encoding for huge images during quick panel preview.
        guard tiffData.count <= 4_000_000,
              let rep = NSBitmapImageRep(data: tiffData),
              let png = rep.representation(using: .png, properties: [:]) else {
            return nil
        }
        return Int64(png.count)
    }

    private func makeThumbnail(forFile url: URL) -> NSImage? {
        if let type = UTType(filenameExtension: url.pathExtension),
           type.conforms(to: .image),
           let img = NSImage(contentsOf: url) {
            return downscaledThumbnail(from: img)
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 48, height: 48)
        return icon
    }

    private func downscaledThumbnail(from image: NSImage, maxDimension: CGFloat = 128) -> NSImage {
        let src = image.size
        guard src.width > 0, src.height > 0 else { return image }
        let ratio = min(1.0, maxDimension / max(src.width, src.height))
        let target = NSSize(width: max(1, round(src.width * ratio)), height: max(1, round(src.height * ratio)))
        return NSImage(size: target, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            image.draw(in: rect, from: NSRect(origin: .zero, size: src), operation: .copy, fraction: 1.0)
            return true
        }
    }
}
