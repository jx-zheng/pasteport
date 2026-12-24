import Foundation

public struct RecentUploadItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let destinationName: String
    public let destinationHost: String
    public let displayFilename: String
    public let fileCount: Int
    public let remotePaths: [String]
    public let formattedClipboardText: String
    public let sizeBytes: Int64
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        destinationName: String,
        destinationHost: String,
        displayFilename: String,
        fileCount: Int,
        remotePaths: [String],
        formattedClipboardText: String,
        sizeBytes: Int64,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.destinationName = destinationName
        self.destinationHost = destinationHost
        self.displayFilename = displayFilename
        self.fileCount = max(1, fileCount)
        self.remotePaths = remotePaths
        self.formattedClipboardText = formattedClipboardText
        self.sizeBytes = max(0, sizeBytes)
        self.timestamp = timestamp
    }

    public init(from result: UploadResult) {
        let first = result.fileSummaries.first ?? "upload"
        let display = result.fileSummaries.count > 1
            ? "\(first) +\(result.fileSummaries.count - 1)"
            : first
        self.init(
            destinationName: result.destinationName,
            destinationHost: result.destinationHost,
            displayFilename: display,
            fileCount: result.remotePaths.count,
            remotePaths: result.remotePaths,
            formattedClipboardText: result.formattedOutput,
            sizeBytes: result.totalBytes,
            timestamp: result.timestamp
        )
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public static let maxRecentUploads = 10
    public static let defaultLargeFileWarningMB = 25

    public var destinations: [Destination]
    public var defaultDestinationID: UUID?
    public var hotkey: HotkeyShortcut?
    public var escapingMode: ShellEscapingMode
    public var typePathAfterUpload: Bool
    public var largeFileWarningMB: Int
    public var recentUploads: [RecentUploadItem]

    public init(
        destinations: [Destination] = [],
        defaultDestinationID: UUID? = nil,
        hotkey: HotkeyShortcut? = .defaultUpload,
        escapingMode: ShellEscapingMode = .terminalSafe,
        typePathAfterUpload: Bool = false,
        largeFileWarningMB: Int = AppSettings.defaultLargeFileWarningMB,
        recentUploads: [RecentUploadItem] = []
    ) {
        self.destinations = destinations
        self.defaultDestinationID = defaultDestinationID
        self.hotkey = hotkey
        self.escapingMode = escapingMode
        self.typePathAfterUpload = typePathAfterUpload
        self.largeFileWarningMB = max(0, largeFileWarningMB)
        self.recentUploads = Array(recentUploads.prefix(Self.maxRecentUploads))
    }

    public var enabledDestinations: [Destination] {
        destinations.filter(\.isEnabled)
    }

    public var activeDestination: Destination? {
        if let id = defaultDestinationID,
           let match = destinations.first(where: { $0.id == id && $0.isEnabled }) {
            return match
        }
        return destinations.first(where: \.isEnabled) ?? destinations.first
    }

    public mutating func upsertDestination(_ destination: Destination, makeDefault: Bool = false) {
        let norm = destination.normalized
        if let idx = destinations.firstIndex(where: { $0.id == norm.id }) {
            destinations[idx] = norm
        } else {
            destinations.append(norm)
        }
        if makeDefault || defaultDestinationID == nil {
            defaultDestinationID = norm.id
        }
    }

    public mutating func removeDestination(id: UUID) {
        destinations.removeAll { $0.id == id }
        if defaultDestinationID == id {
            defaultDestinationID = destinations.first(where: \.isEnabled)?.id ?? destinations.first?.id
        }
    }

    public mutating func recordRecentUpload(_ item: RecentUploadItem) {
        recentUploads.insert(item, at: 0)
        if recentUploads.count > Self.maxRecentUploads {
            recentUploads = Array(recentUploads.prefix(Self.maxRecentUploads))
        }
    }

    public func exceedsLargeFileThreshold(totalBytes: Int64) -> Bool {
        guard largeFileWarningMB > 0 else { return false }
        let thresholdBytes = Int64(largeFileWarningMB) * 1024 * 1024
        return totalBytes >= thresholdBytes
    }
}
