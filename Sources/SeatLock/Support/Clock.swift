import Foundation

enum Clock {
    static func now() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }
}
