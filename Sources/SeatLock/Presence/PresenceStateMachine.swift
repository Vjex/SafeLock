import Foundation

struct PresenceConfiguration: Equatable {
    var framesPerSecond: Int
    var inputGate: TimeInterval
    var window: TimeInterval
    var absentRatio: Double
    var countdown: TimeInterval
    var cooldown: TimeInterval
    var cameraAlwaysOn: Bool
    var cameraOffAfterContinuousInput: TimeInterval
    var inputContinuityGap: TimeInterval
    var cameraEnabled = true
    var locksOnAbsence = true

    var minimumSamples: Int {
        max(2, Int(Double(framesPerSecond) * window * 0.5))
    }
}

enum DegradedReason: String, Equatable {
    case noCamera
    case permissionDenied
    case sessionFailed
    case stalled
    case dark
    case blocked
    case thermal

    var keepsCameraRunning: Bool {
        self == .dark || self == .blocked
    }

    var userDescription: String {
        switch self {
        case .noCamera: return "No camera available"
        case .permissionDenied: return "Camera permission denied"
        case .sessionFailed: return "Camera could not start"
        case .stalled: return "Camera stopped delivering frames"
        case .dark: return "Too dark to see you"
        case .blocked: return "Camera appears covered"
        case .thermal: return "Mac is too hot, camera paused"
        }
    }
}

enum PresencePhase: Equatable {
    case idle
    case cooldown(until: TimeInterval)
    case watching
    case countdown(until: TimeInterval)
    case locking
    case paused(until: TimeInterval?)
    case degraded(DegradedReason)
}

enum PresenceEvent: Equatable {
    case tick(now: TimeInterval, idleSeconds: TimeInterval)
    case frame(present: Bool, now: TimeInterval)
    case cameraFailed(DegradedReason)
    case cameraRecovered(now: TimeInterval)
    case screenLocked
    case screenUnlocked(now: TimeInterval)
    case launched(now: TimeInterval)
    case pause(until: TimeInterval?)
    case resume(now: TimeInterval)
    case lockFailed(now: TimeInterval)
    case configurationChanged(PresenceConfiguration)
}

enum PresenceEffect: Equatable {
    case cameraOn
    case cameraOff
    case showCountdown(TimeInterval)
    case hideCountdown
    case lock
    case log(String)
}

struct PresenceStateMachine {
    private(set) var phase: PresencePhase = .idle
    private(set) var configuration: PresenceConfiguration
    private(set) var cameraRequested = false

    private var samples: [(time: TimeInterval, present: Bool)] = []
    private var continuousInputSince: TimeInterval?
    private var lastNow: TimeInterval = 0
    private var lastIdleSeconds: TimeInterval = 0

    static let recoveryCooldown: TimeInterval = 2
    static let launchCooldown: TimeInterval = 2

    init(configuration: PresenceConfiguration) {
        self.configuration = configuration
    }

    var needsTicks: Bool {
        switch phase {
        case .idle, .paused(until: nil), .degraded:
            return false
        default:
            return true
        }
    }

    mutating func handle(_ event: PresenceEvent) -> [PresenceEffect] {
        var effects: [PresenceEffect] = []
        switch event {
        case let .tick(now, idleSeconds):
            handleTick(now: now, idleSeconds: idleSeconds, effects: &effects)
        case let .frame(present, now):
            handleFrame(present: present, now: now, effects: &effects)
        case let .cameraFailed(reason):
            switch phase {
            case .watching, .countdown, .cooldown, .degraded:
                cancelCountdownIfNeeded(effects: &effects)
                phase = .degraded(reason)
                samples.removeAll()
                effects.append(.log("Degraded: \(reason.userDescription)"))
            default:
                break
            }
        case let .cameraRecovered(now):
            if case let .degraded(reason) = phase {
                if reason.keepsCameraRunning {
                    phase = .watching
                    samples.removeAll()
                } else {
                    phase = .cooldown(until: now + Self.recoveryCooldown)
                }
                effects.append(.log("Camera recovered"))
            }
        case .screenLocked:
            cancelCountdownIfNeeded(effects: &effects)
            if case .paused = phase {
            } else {
                phase = .idle
            }
            samples.removeAll()
            effects.append(.log("Screen locked, going idle"))
        case let .launched(now):
            if case .idle = phase {
                phase = .cooldown(until: now + Self.launchCooldown)
                effects.append(.log("Launched, ready in \(Int(Self.launchCooldown)) s"))
            }
        case let .screenUnlocked(now):
            if case .idle = phase {
                phase = .cooldown(until: now + configuration.cooldown)
                effects.append(.log("Screen unlocked, cooldown \(Int(configuration.cooldown)) s"))
            }
        case let .pause(until):
            cancelCountdownIfNeeded(effects: &effects)
            phase = .paused(until: until)
            samples.removeAll()
            effects.append(.log(until == nil ? "Paused" : "Paused for a while"))
        case let .resume(now):
            if case .paused = phase {
                phase = .cooldown(until: now + Self.recoveryCooldown)
                effects.append(.log("Resumed"))
            }
        case let .lockFailed(now):
            if case .locking = phase {
                phase = .cooldown(until: now + configuration.cooldown)
                effects.append(.log("Lock failed, retrying after cooldown"))
            }
        case let .configurationChanged(newConfiguration):
            configuration = newConfiguration
            samples.removeAll()
            cancelCountdownIfNeeded(effects: &effects)
            effects.append(.log(!newConfiguration.locksOnAbsence
                ? "Profile: Slack Guard, no lock on absence"
                : newConfiguration.cameraEnabled
                ? "Profile: \(newConfiguration.framesPerSecond) fps, window \(newConfiguration.window) s, always-on \(newConfiguration.cameraAlwaysOn)"
                : "Profile: keyboard only, lock after \(Int(newConfiguration.window)) s without input"))
        }
        reconcileCamera(effects: &effects)
        return effects
    }

    private mutating func handleTick(now: TimeInterval, idleSeconds: TimeInterval, effects: inout [PresenceEffect]) {
        lastNow = now
        lastIdleSeconds = idleSeconds
        if idleSeconds < configuration.inputContinuityGap {
            if continuousInputSince == nil {
                continuousInputSince = now
            }
        } else {
            continuousInputSince = nil
        }
        let inputPresent = idleSeconds < configuration.inputGate

        switch phase {
        case let .cooldown(until):
            if now >= until {
                phase = .watching
                samples.removeAll()
                effects.append(.log("Watching"))
            }
        case let .paused(until?):
            if now >= until {
                phase = .cooldown(until: now + Self.recoveryCooldown)
                effects.append(.log("Pause ended"))
            }
        case .watching:
            if !configuration.cameraEnabled {
                if configuration.locksOnAbsence, idleSeconds >= configuration.window {
                    phase = .countdown(until: now + configuration.countdown)
                    effects.append(.showCountdown(configuration.countdown))
                    effects.append(.log("No input for \(Int(configuration.window)) s, countdown"))
                }
                break
            }
            if inputPresent {
                samples.append((now, true))
            }
            evaluate(now: now, effects: &effects)
        case let .countdown(until):
            if inputPresent {
                cancelCountdown(effects: &effects, reason: "input")
            } else if now >= until {
                phase = .locking
                effects.append(.hideCountdown)
                effects.append(.lock)
                effects.append(.log(configuration.cameraEnabled
                    ? "Locking: nobody detected for \(configuration.window) s"
                    : "Locking: no input for \(Int(configuration.window)) s"))
            }
        case .idle, .locking, .paused(nil), .degraded:
            break
        }
        pruneSamples(now: now)
    }

    private mutating func handleFrame(present: Bool, now: TimeInterval, effects: inout [PresenceEffect]) {
        switch phase {
        case .watching:
            samples.append((now, present))
            evaluate(now: now, effects: &effects)
        case .countdown:
            if present {
                cancelCountdown(effects: &effects, reason: "you came back")
            }
        default:
            break
        }
    }

    private mutating func evaluate(now: TimeInterval, effects: inout [PresenceEffect]) {
        let windowStart = now - configuration.window
        let recent = samples.filter { sample in sample.time >= windowStart }
        guard recent.count >= configuration.minimumSamples,
              let oldest = recent.first,
              now - oldest.time >= configuration.window * 0.8 else { return }
        let absentCount = recent.filter { sample in !sample.present }.count
        let absentRatio = Double(absentCount) / Double(recent.count)
        if absentRatio >= configuration.absentRatio {
            phase = .countdown(until: now + configuration.countdown)
            effects.append(.showCountdown(configuration.countdown))
            effects.append(.log("Absent \(Int(absentRatio * 100)) % of last \(configuration.window) s, countdown"))
        }
    }

    private mutating func cancelCountdown(effects: inout [PresenceEffect], reason: String) {
        phase = .watching
        samples.removeAll()
        effects.append(.hideCountdown)
        effects.append(.log("Countdown cancelled: \(reason)"))
    }

    private mutating func cancelCountdownIfNeeded(effects: inout [PresenceEffect]) {
        if case .countdown = phase {
            phase = .watching
            effects.append(.hideCountdown)
        }
    }

    private mutating func pruneSamples(now: TimeInterval) {
        let cutoff = now - configuration.window * 2
        samples.removeAll { sample in sample.time < cutoff }
    }

    private func desiredCamera() -> Bool {
        guard configuration.cameraEnabled else { return false }
        switch phase {
        case .watching, .countdown:
            break
        case let .degraded(reason):
            return reason.keepsCameraRunning
        default:
            return false
        }
        if configuration.cameraAlwaysOn {
            return true
        }
        if lastIdleSeconds >= configuration.inputGate {
            return true
        }
        if let since = continuousInputSince,
           lastNow - since >= configuration.cameraOffAfterContinuousInput {
            return false
        }
        return cameraRequested
    }

    private mutating func reconcileCamera(effects: inout [PresenceEffect]) {
        let desired = desiredCamera()
        guard desired != cameraRequested else { return }
        cameraRequested = desired
        effects.append(desired ? .cameraOn : .cameraOff)
    }
}
