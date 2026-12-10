import Foundation
import ServiceManagement

enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func enableByDefaultOnce(settings: Settings, eventLog: EventLog) {
        guard !settings.hasAppliedLaunchAtLoginDefault else { return }
        let bundlePath = Bundle.main.bundleURL.path
        let applicationsFolders = ["/Applications/", NSHomeDirectory() + "/Applications/"]
        guard applicationsFolders.contains(where: { folder in bundlePath.hasPrefix(folder) }) else {
            eventLog.record("Launch at login default skipped: not running from Applications (\(bundlePath))")
            return
        }
        settings.hasAppliedLaunchAtLoginDefault = true
        if !isEnabled {
            setEnabled(true, eventLog: eventLog)
        }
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
