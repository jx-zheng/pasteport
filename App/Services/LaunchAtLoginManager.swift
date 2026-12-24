import Foundation
import ServiceManagement

public struct LaunchAtLoginState: Equatable, Sendable {
    public let isEnabled: Bool
    public let statusDescription: String

    public init(isEnabled: Bool, statusDescription: String) {
        self.isEnabled = isEnabled
        self.statusDescription = statusDescription
    }
}

public enum LaunchAtLoginManager {
    public static func currentState() -> LaunchAtLoginState {
        let status = SMAppService.mainApp.status
        switch status {
        case .enabled:
            return LaunchAtLoginState(isEnabled: true, statusDescription: "Enabled")
        case .requiresApproval:
            return LaunchAtLoginState(
                isEnabled: true,
                statusDescription: "Needs approval in System Settings → General → Login Items"
            )
        case .notRegistered:
            return LaunchAtLoginState(isEnabled: false, statusDescription: "Off")
        case .notFound:
            return LaunchAtLoginState(
                isEnabled: false,
                statusDescription: "Available after installing Pasteport.app"
            )
        @unknown default:
            return LaunchAtLoginState(isEnabled: false, statusDescription: "Unknown")
        }
    }

    public static func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        return currentState()
    }
}
