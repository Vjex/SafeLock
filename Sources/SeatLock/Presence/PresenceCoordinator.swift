import AppKit
import Foundation

final class PresenceCoordinator {
    let settings: Settings
    let eventLog: EventLog
    let cameraService: CameraService
    let detector: PresenceDetector
    let lockController: LockController
    let powerMonitor: PowerMonitor
    let systemEvents: SystemEvents
    let overlay: CountdownOverlay
    let notifier: AutoLockNotifier

    var onStateChanged: (() -> Void)?

    private(set) var machine: PresenceStateMachine
    private(set) var resolvedProfile: ResolvedProfile
    private(set) var lastFrontmostApplication: NSRunningApplication?
    private var tickTimer: Timer?
    private var pausedByUser = false
    private var pausedUntilUnlock = false
    private var pausedByApp = false
    private var thermalDegraded = false
    private var calibrating = false
    private var lastAutoLock: Date?
    private var darkFrames = 0
    private var brightFrames = 0
    private let degradedFrameThreshold = 3
    private let cameraWarmUp: TimeInterval = 1.5
    private var framesSinceCameraStart = 0
    private var frameRateProbeStart: TimeInterval = 0
    private var calibrationSink: ((DetectionResult) -> Void)?
    private var recentDetectionSummaries: [String] = []
    private var lastLoggedPresence: Bool?
    private var consecutivePresentFrames = 0
    private var visionRateReduced = false
    private let stablePresenceFrames = 6
    private let reducedFramesPerSecond = 2

    var phase: PresencePhase { machine.phase }
    var cameraRunning: Bool { cameraService.isRunning }
    var isPaused: Bool {
        if case .paused = machine.phase { return true }
        return false
    }

    init(settings: Settings, eventLog: EventLog) {
        self.settings = settings
        self.eventLog = eventLog
        cameraService = CameraService()
        detector = PresenceDetector()
        lockController = LockController(eventLog: eventLog)
        powerMonitor = PowerMonitor()
        systemEvents = SystemEvents()
        overlay = CountdownOverlay()
        notifier = AutoLockNotifier()
        resolvedProfile = ResolvedProfile.resolve(kind: settings.profileKind, power: powerMonitor.snapshot)
        machine = PresenceStateMachine(configuration: resolvedProfile.configuration(windowOverride: settings.windowOverride))
    }

    func start() {
        detector.calibration = settings.calibration
        detector.bodyCountsAsPresent = settings.bodyCountsAsPresent
        cameraService.setPreferredDevice(uniqueID: settings.pinnedCameraID)
        cameraService.onFrame = { [weak self] pixelBuffer, metadataFace in self?.handleFrame(pixelBuffer, metadataFace: metadataFace) }
        cameraService.onFailure = { [weak self] reason in self?.send(.cameraFailed(reason)) }
        cameraService.onDevicesChanged = { [weak self] in self?.handleDevicesChanged() }
        cameraService.onDiagnostic = { [weak self] message in self?.eventLog.record(message) }
        powerMonitor.onChange = { [weak self] snapshot in self?.handlePowerChange(snapshot) }
        systemEvents.onScreenLocked = { [weak self] in self?.send(.screenLocked) }
        systemEvents.onScreenUnlocked = { [weak self] in self?.handleUnlock() }
        systemEvents.onFrontmostApplicationChanged = { [weak self] application in self?.handleFrontmost(application) }
        powerMonitor.start()
        systemEvents.start()
        eventLog.record("Started · \(powerMonitor.snapshot.summary) · profile \(resolvedProfile.title)")
        if !LockController.isScreenLocked {
            send(.screenUnlocked(now: Clock.now()))
        }
    }

    func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        cameraService.stop()
        overlay.hide()
        powerMonitor.stop()
        systemEvents.stop()
    }

    func togglePause() {
        if isPaused {
            resume()
        } else {
            pause(for: nil)
        }
    }

    func pause(for duration: TimeInterval?) {
        pausedByUser = true
        pausedUntilUnlock = duration == nil
        send(.pause(until: duration.map { seconds in Clock.now() + seconds }))
    }

    func resume() {
        pausedByUser = false
        pausedUntilUnlock = false
        pausedByApp = false
        if case .degraded = machine.phase {
            send(.cameraRecovered(now: Clock.now()))
        } else {
            send(.resume(now: Clock.now()))
        }
    }

    func lockNow() {
        eventLog.record("Lock now requested")
        lockController.lock { [weak self] succeeded in
            if !succeeded {
                self?.eventLog.record("Manual lock failed")
            }
        }
    }

    func selectCamera(uniqueID: String?) {
        settings.pinnedCameraID = uniqueID
        cameraService.setPreferredDevice(uniqueID: uniqueID)
        eventLog.record("Camera pinned: \(uniqueID ?? "automatic")")
        if case .degraded = machine.phase {
            send(.cameraRecovered(now: Clock.now()))
        }
    }

    func selectProfile(_ kind: ProfileKind) {
        settings.profileKind = kind
        applyProfile()
    }

    func selectWindowOverride(_ seconds: TimeInterval?) {
        settings.windowOverride = seconds
        applyProfile()
    }

    func toggleBodyCountsAsPresent() {
        settings.bodyCountsAsPresent.toggle()
        detector.bodyCountsAsPresent = settings.bodyCountsAsPresent
        eventLog.record("Body without face counts as present: \(settings.bodyCountsAsPresent)")
    }

    func togglePauseApplication(bundleID: String) {
        var identifiers = settings.pauseBundleIDs
        if let index = identifiers.firstIndex(of: bundleID) {
            identifiers.remove(at: index)
        } else {
            identifiers.append(bundleID)
        }
        settings.pauseBundleIDs = identifiers
        if let lastFrontmostApplication {
            handleFrontmost(lastFrontmostApplication)
        }
    }

    func beginCalibration(sink: @escaping (DetectionResult) -> Void) {
        calibrating = true
        calibrationSink = sink
        send(.pause(until: nil))
        cameraService.start(framesPerSecond: 3)
        eventLog.record("Calibration started")
    }

    func endCalibration(saved: Calibration?) {
        calibrating = false
        calibrationSink = nil
        cameraService.stop()
        if let saved {
            settings.calibration = saved
            detector.calibration = saved
            eventLog.record("Calibration saved: ROI \(saved.regionOfInterest.integralDescription), face ≥ \(saved.minimumFaceHeight.twoDecimals), body ≥ \(saved.minimumBodyHeight.twoDecimals)")
        } else {
            eventLog.record("Calibration closed without saving")
        }
        if !pausedByUser && !pausedByApp {
            send(.resume(now: Clock.now()))
        }
    }

    private func send(_ event: PresenceEvent) {
        let effects = machine.handle(event)
        for effect in effects {
            apply(effect)
        }
        updateTimer()
        onStateChanged?()
    }

    private func apply(_ effect: PresenceEffect) {
        switch effect {
        case .cameraOn:
            framesSinceCameraStart = 0
            darkFrames = 0
            brightFrames = 0
            consecutivePresentFrames = 0
            visionRateReduced = false
            cameraService.start(framesPerSecond: machine.configuration.framesPerSecond)
        case .cameraOff:
            if !calibrating {
                cameraService.stop()
            }
        case let .showCountdown(seconds):
            overlay.show(seconds: seconds)
            eventLog.record("Last frames: " + recentDetectionSummaries.joined(separator: " | "))
        case .hideCountdown:
            overlay.hide()
        case .lock:
            lastAutoLock = Date()
            lockController.lock { [weak self] succeeded in
                guard let self else { return }
                if !succeeded {
                    self.lastAutoLock = nil
                    self.send(.lockFailed(now: Clock.now()))
                }
            }
        case let .log(message):
            eventLog.record(message)
        }
    }

    private func updateTimer() {
        if machine.needsTicks {
            guard tickTimer == nil else { return }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                self?.send(.tick(now: Clock.now(), idleSeconds: IdleMonitor.secondsSinceLastInput()))
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            tickTimer = timer
        } else {
            tickTimer?.invalidate()
            tickTimer = nil
        }
    }

    private func handleFrame(_ pixelBuffer: CVPixelBuffer, metadataFace: CGRect?) {
        guard Clock.now() - cameraService.startedAt >= cameraWarmUp else { return }
        if calibrating {
            let result = detector.detect(in: pixelBuffer, collectAllBoxes: true)
            DispatchQueue.main.async { [weak self] in self?.calibrationSink?(result) }
            return
        }
        let result = detector.detect(in: pixelBuffer, metadataFace: metadataFace)
        DispatchQueue.main.async { [weak self] in self?.handleDetection(result) }
    }

    private func handleDetection(_ result: DetectionResult) {
        guard !calibrating else { return }
        recordFrameRate()
        rememberSummary(of: result)
        if result.isBlocked || result.isDark {
            brightFrames = 0
            darkFrames += 1
            if darkFrames >= degradedFrameThreshold {
                if case .degraded = machine.phase {
                } else {
                    send(.cameraFailed(result.isBlocked ? .blocked : .dark))
                }
            }
            return
        }
        darkFrames = 0
        if case let .degraded(reason) = machine.phase, reason.keepsCameraRunning {
            brightFrames += 1
            if brightFrames >= degradedFrameThreshold {
                brightFrames = 0
                send(.cameraRecovered(now: Clock.now()))
            }
            return
        }
        adaptVisionRate(present: result.present)
        if lastLoggedPresence != result.present {
            lastLoggedPresence = result.present
            eventLog.record("\(result.present ? "Seen" : "Not seen"): \(recentDetectionSummaries.last ?? "")")
        }
        send(.frame(present: result.present, now: Clock.now()))
    }

    private func adaptVisionRate(present: Bool) {
        if present {
            consecutivePresentFrames += 1
            if !visionRateReduced, consecutivePresentFrames >= stablePresenceFrames,
               machine.configuration.framesPerSecond > reducedFramesPerSecond {
                visionRateReduced = true
                cameraService.setFramesPerSecond(reducedFramesPerSecond)
            }
        } else {
            consecutivePresentFrames = 0
            if visionRateReduced {
                visionRateReduced = false
                cameraService.setFramesPerSecond(machine.configuration.framesPerSecond)
            }
        }
    }

    private func rememberSummary(of result: DetectionResult) {
        let face = result.faceBoxes.map { box in box.height }.max().map { height in String(format: "f%.2f", height) } ?? "f-"
        let body = result.bodyBoxes.map { box in box.height }.max().map { height in String(format: "b%.2f", height) } ?? "b-"
        let method = result.method == .none ? "" : "/\(result.method.rawValue)"
        recentDetectionSummaries.append("\(result.present ? "P" : "A")\(method) \(face) \(body) L\(Int(result.brightness))")
        if recentDetectionSummaries.count > 8 {
            recentDetectionSummaries.removeFirst(recentDetectionSummaries.count - 8)
        }
    }

    private func recordFrameRate() {
        if framesSinceCameraStart == 0 {
            frameRateProbeStart = Clock.now()
        }
        framesSinceCameraStart += 1
        if framesSinceCameraStart == 30 {
            let elapsed = Clock.now() - frameRateProbeStart
            eventLog.record(String(format: "Camera delivering %.1f fps (profile %d, reduced while present: %@)", 29 / max(elapsed, 0.001), machine.configuration.framesPerSecond, visionRateReduced ? "yes" : "no"))
            eventLog.record("Recent frames: " + recentDetectionSummaries.joined(separator: " | "))
        }
    }

    private func handleDevicesChanged() {
        onStateChanged?()
        guard case let .degraded(reason) = machine.phase, !reason.keepsCameraRunning, reason != .permissionDenied, reason != .thermal else { return }
        send(.cameraRecovered(now: Clock.now()))
    }

    private func handlePowerChange(_ snapshot: PowerSnapshot) {
        eventLog.record("Power: \(snapshot.summary)")
        if snapshot.thermalState == .critical {
            if !thermalDegraded {
                thermalDegraded = true
                send(.cameraFailed(.thermal))
            }
        } else if thermalDegraded {
            thermalDegraded = false
            send(.cameraRecovered(now: Clock.now()))
        }
        applyProfile()
    }

    private func applyProfile() {
        resolvedProfile = ResolvedProfile.resolve(kind: settings.profileKind, power: powerMonitor.snapshot)
        let configuration = resolvedProfile.configuration(windowOverride: settings.windowOverride)
        guard configuration != machine.configuration else {
            onStateChanged?()
            return
        }
        send(.configurationChanged(configuration))
        visionRateReduced = false
        consecutivePresentFrames = 0
        if cameraService.isRunning {
            cameraService.setFramesPerSecond(configuration.framesPerSecond)
        }
    }

    private func handleUnlock() {
        send(.screenUnlocked(now: Clock.now()))
        if pausedUntilUnlock {
            resume()
        }
        if let lastAutoLock {
            notifier.notifyAutoLock(at: lastAutoLock, window: machine.configuration.window)
            self.lastAutoLock = nil
        }
    }

    private func handleFrontmost(_ application: NSRunningApplication) {
        if application.bundleIdentifier != Bundle.main.bundleIdentifier {
            lastFrontmostApplication = application
        }
        let shouldPause = application.bundleIdentifier.map(settings.pauseBundleIDs.contains) ?? false
        if shouldPause {
            guard !pausedByApp, !pausedByUser, !calibrating else { return }
            pausedByApp = true
            eventLog.record("Paused while \(application.localizedName ?? "app") is frontmost")
            send(.pause(until: nil))
        } else if pausedByApp {
            pausedByApp = false
            send(.resume(now: Clock.now()))
        }
    }
}

private extension CGRect {
    var integralDescription: String {
        "(\(origin.x.twoDecimals), \(origin.y.twoDecimals), \(width.twoDecimals)×\(height.twoDecimals))"
    }
}

private extension CGFloat {
    var twoDecimals: String {
        String(format: "%.2f", Double(self))
    }
}
