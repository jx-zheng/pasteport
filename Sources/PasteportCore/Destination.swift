import Foundation

public struct Destination: Codable, Identifiable, Equatable, Hashable, Sendable {
    public static let defaultRemoteDirectory = "~/pasteport-inbox"

    public var id: UUID
    public var name: String
    public var host: String
    public var username: String?
    public var port: Int?
    public var remoteDirectory: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        host: String,
        username: String? = nil,
        port: Int? = nil,
        remoteDirectory: String = Destination.defaultRemoteDirectory,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.username = username
        self.port = port
        self.remoteDirectory = remoteDirectory
        self.isEnabled = isEnabled
    }

    public var normalized: Destination {
        let trimmedUser = username?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Destination(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            host: host.trimmingCharacters(in: .whitespacesAndNewlines),
            username: (trimmedUser?.isEmpty == false) ? trimmedUser : nil,
            port: port,
            remoteDirectory: remoteDirectory.trimmingCharacters(in: .whitespacesAndNewlines),
            isEnabled: isEnabled
        )
    }

    public var endpointSummary: String {
        let norm = normalized
        let userPrefix = norm.username.map { "\($0)@" } ?? ""
        let portSuffix = norm.port.map { ":\($0)" } ?? ""
        return "\(userPrefix)\(norm.host)\(portSuffix)"
    }

    public func validate() throws {
        let norm = normalized
        if norm.name.isEmpty {
            throw DestinationValidationError.emptyName
        }
        if norm.host.isEmpty {
            throw DestinationValidationError.emptyHost
        }
        if norm.host.hasPrefix("-") {
            throw DestinationValidationError.invalidHost("Host cannot start with '-'.")
        }
        if Self.containsWhitespaceOrControl(norm.host) {
            throw DestinationValidationError.invalidHost("Host cannot contain spaces or control characters.")
        }
        if let user = norm.username {
            if user.hasPrefix("-") {
                throw DestinationValidationError.invalidUsername("Username cannot start with '-'.")
            }
            if Self.containsWhitespaceOrControl(user) || user.contains("@") || user.contains(":") {
                throw DestinationValidationError.invalidUsername("Username contains unsupported characters.")
            }
        }
        if let port = norm.port, !(1...65535).contains(port) {
            throw DestinationValidationError.invalidPort(port)
        }
        if norm.remoteDirectory.isEmpty {
            throw DestinationValidationError.emptyRemoteDirectory
        }
        if Self.containsControlCharacters(norm.remoteDirectory) {
            throw DestinationValidationError.invalidRemoteDirectory("Remote folder cannot contain line breaks or control characters.")
        }
    }

    static func containsWhitespaceOrControl(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || scalar.value == 0x7F || CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
    }

    static func containsControlCharacters(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || scalar.value == 0x7F
        }
    }
}

public enum DestinationValidationError: Error, Equatable, LocalizedError, Sendable {
    case emptyName
    case emptyHost
    case invalidHost(String)
    case invalidUsername(String)
    case invalidPort(Int)
    case emptyRemoteDirectory
    case invalidRemoteDirectory(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName:
            return "Display name is required."
        case .emptyHost:
            return "SSH host or alias is required."
        case .invalidHost(let reason):
            return reason
        case .invalidUsername(let reason):
            return reason
        case .invalidPort(let port):
            return "Port \(port) must be between 1 and 65535."
        case .emptyRemoteDirectory:
            return "Remote folder is required."
        case .invalidRemoteDirectory(let reason):
            return reason
        }
    }
}
