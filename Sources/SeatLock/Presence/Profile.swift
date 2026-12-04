import Foundation

enum ProfileKind: String, CaseIterable, Codable {
    case auto
    case alwaysOn
    case gated
    case saver

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .alwaysOn: return "Always-on (fastest, AC)"
        case .gated: return "Gated (battery)"
        case .saver: return "Saver (slowest, lowest power)"
        }
    }
}

enum ResolvedProfile: String {
    case alwaysOn
    case gated
    case saver

    var title: String {
        switch self {
        case .alwaysOn: return "Always-on"
        case .gated: return "Gated"
        case .saver: return "Saver"
        }
    }

    static func resolve(kind: ProfileKind, power: PowerSnapshot) -> ResolvedProfile {
        switch kind {
        case .alwaysOn: return .alwaysOn
        case .gated: return .gated
        case .saver: return .saver
        case .auto:
            if power.lowPowerMode || power.thermalState == .serious || power.thermalState == .critical {
                return .saver
            }
            if let percent = power.batteryPercent, !power.onACPower, percent < 20 {
                return .saver
            }
            return power.onACPower ? .alwaysOn : .gated
        }
    }

    func configuration(windowOverride: TimeInterval?) -> PresenceConfiguration {
        var configuration: PresenceConfiguration
        switch self {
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
        }
        if let windowOverride {
            configuration.window = windowOverride
        }
        return configuration
    }
}
