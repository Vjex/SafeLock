import Foundation
import ServiceManagement

enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool, eventLog: EventLog) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            eventLog.record("Launch at login \(enabled ? "enabled" : "disabled")")
        } catch {
            eventLog.record("Launch at login failed: \(error.localizedDescription)")
        }
    }
}
