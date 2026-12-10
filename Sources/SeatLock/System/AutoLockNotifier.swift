import Foundation
import UserNotifications

final class AutoLockNotifier {
    private var authorizationRequested = false
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()

    private var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    func notifyAutoLock(at date: Date, reason: String) {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        let deliver = { [formatter] in
            let content = UNMutableNotificationContent()
            content.title = "Safe Lock locked your Mac"
            content.body = "At \(formatter.string(from: date)) — \(reason)."
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(request)
        }
        if authorizationRequested {
            deliver()
            return
        }
        authorizationRequested = true
        center.requestAuthorization(options: [.alert]) { granted, _ in
            if granted {
                deliver()
            }
        }
    }
}
