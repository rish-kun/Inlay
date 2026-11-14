import ServiceManagement
import os

/// Launch at login via SMAppService.
enum LoginItem {
    @discardableResult
    static func set(_ enabled: Bool) -> Bool {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return true
        } catch {
            Logger(subsystem: "dev.snapline.Snapline", category: "app").error("login item: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
}
