import Foundation

enum ProfileKind: String, CaseIterable, Codable {
    case slackGuard
    case auto
    case alwaysOn
    case gated
    case saver
    case ultraSaver
    case inputOnly

    var title: String {
        switch self {
        case .slackGuard: return "Slack Guard (default)"
        case .auto: return "Auto Lock (smart)"
        case .alwaysOn: return "Performance"
        case .gated: return "Balanced"
        case .saver: return "Saver"
        case .ultraSaver: return "Ultra Saver"
        case .inputOnly: return "Keyboard Only (no camera)"
        }
    }

    var groupHeading: String? {
        switch self {
        case .slackGuard: return "🛡️ Protect Slack only"
        case .auto: return "🚶 Auto Lock: lock by itself when I leave my seat"
        default: return nil
        }
    }

    var powerUse: String {
        switch self {
        case .slackGuard: return "Power use: almost none"
        case .auto: return "Adapts to power"
        case .alwaysOn: return "Power use: high"
        case .gated: return "Power use: medium"
        case .saver: return "Power use: low"
        case .ultraSaver: return "Power use: very low"
        case .inputOnly: return "Power use: almost none"
        }
    }

    var explanation: String {
        switch self {
        case .slackGuard:
            return "Does not lock when you leave. Whenever Slack comes to the front, the camera checks for a second: if the face is not yours, the Mac locks instantly. Needs your face registered once."
        case .auto:
            return "Locks the Mac by itself when you leave your seat. Picks the speed for you: Performance on the charger, Balanced on battery, Saver in Low Power Mode or below 20 %, Ultra Saver below 10 %."
        case .alwaysOn:
            return "Camera stays on while the Mac is unlocked. Locks about 4 s after you leave."
        case .gated:
            return "Camera turns on only after 2 s without typing. Locks about 5–6 s after you leave."
        case .saver:
            return "Camera turns on after 10 s without input and checks once a second. Locks about 15 s after you leave."
        case .ultraSaver:
            return "Camera turns on after 30 s without input and checks once a second. Locks about 40 s after you leave."
        case .inputOnly:
            return "Never uses the camera. Locks when there is no keyboard or mouse input for the time you choose. Cannot tell if you are just reading."
        }
    }
}

enum ResolvedProfile: String {
    case slackGuard
    case alwaysOn
    case gated
    case saver
    case ultraSaver
    case inputOnly

    var title: String {
        switch self {
        case .slackGuard: return "Slack Guard"
        case .alwaysOn: return "Performance"
        case .gated: return "Balanced"
        case .saver: return "Saver"
        case .ultraSaver: return "Ultra Saver"
        case .inputOnly: return "Keyboard Only"
        }
    }

    static func resolve(kind: ProfileKind, power: PowerSnapshot) -> ResolvedProfile {
        switch kind {
        case .slackGuard: return .slackGuard
        case .alwaysOn: return .alwaysOn
        case .gated: return .gated
        case .saver: return .saver
        case .ultraSaver: return .ultraSaver
        case .inputOnly: return .inputOnly
        case .auto:
            if let percent = power.batteryPercent, !power.onACPower, percent < 10 {
                return .ultraSaver
            }
            if power.lowPowerMode || power.thermalState == .serious || power.thermalState == .critical {
                return .saver
            }
            if let percent = power.batteryPercent, !power.onACPower, percent < 20 {
                return .saver
            }
            return power.onACPower ? .alwaysOn : .gated
        }
    }

    func configuration(windowOverride: TimeInterval?, inputOnlyLockAfter: TimeInterval) -> PresenceConfiguration {
        var configuration: PresenceConfiguration
        switch self {
        case .slackGuard:
            return PresenceConfiguration(
                framesPerSecond: 3, inputGate: 2, window: 0, absentRatio: 1, countdown: 0,
                cooldown: 15, cameraAlwaysOn: false, cameraOffAfterContinuousInput: 30, inputContinuityGap: 2.5,
                cameraEnabled: false, locksOnAbsence: false)
        case .alwaysOn:
            configuration = PresenceConfiguration(
                framesPerSecond: 3, inputGate: 2, window: 2, absentRatio: 0.9, countdown: 1.5,
                cooldown: 15, cameraAlwaysOn: true, cameraOffAfterContinuousInput: 30, inputContinuityGap: 2.5)
        case .gated:
            configuration = PresenceConfiguration(
                framesPerSecond: 3, inputGate: 2, window: 2, absentRatio: 0.9, countdown: 1.5,
                cooldown: 15, cameraAlwaysOn: false, cameraOffAfterContinuousInput: 30, inputContinuityGap: 2.5)
        case .saver:
            configuration = PresenceConfiguration(
                framesPerSecond: 1, inputGate: 10, window: 4, absentRatio: 0.9, countdown: 3,
                cooldown: 15, cameraAlwaysOn: false, cameraOffAfterContinuousInput: 30, inputContinuityGap: 2.5)
        case .ultraSaver:
            configuration = PresenceConfiguration(
                framesPerSecond: 1, inputGate: 30, window: 6, absentRatio: 0.9, countdown: 5,
                cooldown: 15, cameraAlwaysOn: false, cameraOffAfterContinuousInput: 30, inputContinuityGap: 2.5)
        case .inputOnly:
            return PresenceConfiguration(
                framesPerSecond: 1, inputGate: 2, window: inputOnlyLockAfter, absentRatio: 1, countdown: 5,
                cooldown: 15, cameraAlwaysOn: false, cameraOffAfterContinuousInput: 30, inputContinuityGap: 2.5,
                cameraEnabled: false)
        }
        if let windowOverride {
            configuration.window = windowOverride
        }
        return configuration
    }
}
