import AppKit
import Foundation
import Vision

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
    let faceIdentity = FaceIdentity()

    var onStateChanged: (() -> Void)?

    private(set) var machine: PresenceStateMachine
    private(set) var resolvedProfile: ResolvedProfile
    private(set) var lastFrontmostApplication: NSRunningApplication?
    private var tickTimer: Timer?
    private var scheduleTimer: Timer?
    private var lastScheduleActive: Bool?
    private(set) var pausedBySchedule = false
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

    private enum FrameRouting {
        case presence
        case identityCheck
        case enrollment
    }

    private struct IdentityCheck {
        let isTest: Bool
        let cameraStartedForCheck: Bool
        var strangerFrames = 0
        var cannotSeeFrames = 0
        var lastStranger: IdentityCheckOutcome?
        var completion: ((IdentityCheckOutcome) -> Void)?
    }

    private struct FaceEnrollment {
        let target: Int
        var collected: [VNFeaturePrintObservation] = []
        var progress: (Int, Int) -> Void
        var completion: (Int) -> Void
    }

    static let slackBundleID = "com.tinyspeck.slackmacgap"
    private let frameRoutingLock = NSLock()
    private var storedFrameRouting = FrameRouting.presence
    private struct SlackWatch {
        let cameraStartedForWatch: Bool
        var lastOwnerOrUnclearAt: TimeInterval
        var strangerFrames = 0
    }

    private var slackWatch: SlackWatch?
    private let slackWatchFramesPerSecond = 2
    let slackWatchNoFaceTimeout: TimeInterval = 8
    private var identityCheck: IdentityCheck?
    private var identityCheckTimer: Timer?
    private var enrollment: FaceEnrollment?
    private var longestRecentIdle: TimeInterval = 0
    private var lastAutoLockReason: String?
    private var enrollmentTimer: Timer?
    private let enrollmentTimeout: TimeInterval = 25
    private let minimumEnrollmentSamples = 5
    private let identityWarmUp: TimeInterval = 0.6
    private let identityCheckTimeout: TimeInterval = 4
    private let strangerFramesToLock = 2
    private let awayBeforeSlackRecheck: TimeInterval = 30
    private let darkLumaThreshold = 25.0

    private var frameRouting: FrameRouting {
        get { frameRoutingLock.lock(); defer { frameRoutingLock.unlock() }; return storedFrameRouting }
        set { frameRoutingLock.lock(); storedFrameRouting = newValue; frameRoutingLock.unlock() }
    }

    var isSlackGuardActive: Bool { resolvedProfile == .slackGuard }
    var isWatchingSlackContinuously: Bool { slackWatch != nil }

    private var shouldWatchSlackContinuously: Bool {
        settings.slackGuardWatchWhileOpen && isSlackGuardActive && faceIdentity.isEnrolled
            && !calibrating && enrollment == nil && machine.phase == .watching
            && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.slackBundleID
    }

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
        machine = PresenceStateMachine(configuration: resolvedProfile.configuration(
            windowOverride: settings.windowOverride, inputOnlyLockAfter: settings.inputOnlyLockAfter))
    }

    func start() {
        detector.calibration = settings.calibration
        detector.bodyCountsAsPresent = settings.bodyCountsAsPresent
        faceIdentity.strictness = settings.slackGuardStrictness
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
        eventLog.record("Started · \(powerMonitor.snapshot.summary) · profile \(resolvedProfile.title) · active hours \(settings.schedule.summary)")
        if !LockController.isScreenLocked {
            send(.screenUnlocked(now: Clock.now()))
        }
        evaluateSchedule()
    }

    func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        scheduleTimer?.invalidate()
        scheduleTimer = nil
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
        if pausedBySchedule {
            eventLog.record("Started manually outside active hours")
        }
        pausedBySchedule = false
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

    func selectInputOnlyLockAfter(_ seconds: TimeInterval) {
        settings.inputOnlyLockAfter = seconds
        applyProfile()
    }

    func selectSchedule(_ schedule: ActiveSchedule) {
        settings.schedule = schedule
        eventLog.record("Active hours: \(schedule.summary)")
        lastScheduleActive = nil
        evaluateSchedule()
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

    func selectSlackGuardStrictness(_ strictness: SlackGuardStrictness) {
        settings.slackGuardStrictness = strictness
        faceIdentity.strictness = strictness
        eventLog.record("Slack Guard strictness: \(strictness.rawValue)")
    }

    func selectSlackGuardWatchWhileOpen(_ enabled: Bool) {
        settings.slackGuardWatchWhileOpen = enabled
        eventLog.record("Slack Guard keep checking while Slack is open: \(enabled)")
        reconcileSlackWatch()
    }

    func forgetOwnerFace() {
        faceIdentity.forgetOwner()
        eventLog.record("Slack Guard: owner face forgotten")
        onStateChanged?()
    }

    func testIdentity(completion: @escaping (IdentityCheckOutcome) -> Void) {
        guard faceIdentity.isEnrolled else { return completion(.notEnrolled) }
        guard identityCheck == nil, enrollment == nil else { return completion(.busy) }
        startIdentityCheck(isTest: true, reason: "test", completion: completion)
    }

    func captureOwnerFace(sampleCount: Int, progress: @escaping (Int, Int) -> Void, completion: @escaping (Int) -> Void) {
        guard calibrating, enrollment == nil else { return completion(0) }
        enrollment = FaceEnrollment(target: sampleCount, progress: progress, completion: completion)
        frameRouting = .enrollment
        eventLog.record("Slack Guard: learning owner face")
        let timer = Timer(timeInterval: enrollmentTimeout, repeats: false) { [weak self] _ in
            self?.finishEnrollment()
        }
        RunLoop.main.add(timer, forMode: .common)
        enrollmentTimer = timer
    }

    func beginCalibration(sink: @escaping (DetectionResult) -> Void) {
        calibrating = true
        calibrationSink = sink
        send(.pause(until: nil))
        cameraService.start(framesPerSecond: 3)
        eventLog.record("Calibration started")
    }

    func endCalibration(saved: Calibration?) {
        if enrollment != nil {
            finishEnrollment()
        }
        calibrating = false
        calibrationSink = nil
        cameraService.stop()
        if let saved {
            settings.calibration = saved
            detector.calibration = saved
            eventLog.record("Calibration saved (\(saved.positions?.count ?? 0) positions): ROI \(saved.regionOfInterest.integralDescription), face ≥ \(saved.minimumFaceHeight.twoDecimals), body ≥ \(saved.minimumBodyHeight.twoDecimals)")
        } else {
            eventLog.record("Calibration closed without saving")
        }
        if !pausedByUser && !pausedByApp && !pausedBySchedule {
            send(.resume(now: Clock.now()))
        }
    }

    private func send(_ event: PresenceEvent) {
        let effects = machine.handle(event)
        for effect in effects {
            apply(effect)
        }
        updateTimer()
        reconcileSlackWatch()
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
                let idleSeconds = IdleMonitor.secondsSinceLastInput()
                self?.watchForReturnToSlack(idleSeconds: idleSeconds)
                self?.send(.tick(now: Clock.now(), idleSeconds: idleSeconds))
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
        let routing = frameRouting
        let warmUp = routing == .identityCheck ? identityWarmUp : cameraWarmUp
        guard Clock.now() - cameraService.startedAt >= warmUp else { return }
        switch routing {
        case .identityCheck:
            let isDark = PresenceDetector.lumaStatistics(pixelBuffer).mean < darkLumaThreshold
            let match = isDark ? IdentityMatch.cannotSee : faceIdentity.match(faceIdentity.faceprints(in: pixelBuffer, largestOnly: false))
            DispatchQueue.main.async { [weak self] in self?.handleIdentitySample(match) }
            return
        case .enrollment:
            let ownerPrint = faceIdentity.faceprints(in: pixelBuffer, largestOnly: true).first
            DispatchQueue.main.async { [weak self] in self?.handleEnrollmentSample(ownerPrint) }
        case .presence:
            break
        }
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
        let configuration = resolvedProfile.configuration(
            windowOverride: settings.windowOverride, inputOnlyLockAfter: settings.inputOnlyLockAfter)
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

    private func watchForReturnToSlack(idleSeconds: TimeInterval) {
        defer { longestRecentIdle = idleSeconds < 2 ? 0 : max(longestRecentIdle, idleSeconds) }
        guard idleSeconds < 2, longestRecentIdle >= awayBeforeSlackRecheck,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.slackBundleID else { return }
        guardSlack(reason: "typing in Slack after \(Int(longestRecentIdle)) s away")
    }

    private func guardSlack(reason: String) {
        guard isSlackGuardActive, identityCheck == nil, slackWatch == nil, !calibrating, case .watching = machine.phase else { return }
        guard faceIdentity.isEnrolled else {
            eventLog.record("Slack Guard: Slack opened but owner face is not set up")
            return
        }
        startIdentityCheck(isTest: false, reason: reason, completion: nil)
    }

    private func startIdentityCheck(isTest: Bool, reason: String, completion: ((IdentityCheckOutcome) -> Void)?) {
        let cameraWasRunning = cameraService.isRunning
        identityCheck = IdentityCheck(isTest: isTest, cameraStartedForCheck: !cameraWasRunning, completion: completion)
        frameRouting = .identityCheck
        if !cameraWasRunning {
            cameraService.start(framesPerSecond: 3)
        }
        eventLog.record("Slack Guard: checking face (\(reason))")
        let timer = Timer(timeInterval: identityCheckTimeout + (cameraWasRunning ? 0 : 1), repeats: false) { [weak self] _ in
            guard let self, let check = self.identityCheck else { return }
            if let lastStranger = check.lastStranger {
                self.finishIdentityCheck(lastStranger)
            } else {
                self.finishIdentityCheck(check.cannotSeeFrames > 0 ? .cannotSee : .noFace)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        identityCheckTimer = timer
    }

    private func handleIdentitySample(_ match: IdentityMatch) {
        guard var check = identityCheck else {
            handleSlackWatchSample(match)
            return
        }
        switch match {
        case let .owner(distance, limit):
            finishIdentityCheck(.verified(distance: distance, limit: limit))
        case let .stranger(distance, limit):
            check.strangerFrames += 1
            check.lastStranger = .stranger(distance: distance, limit: limit)
            identityCheck = check
            if check.strangerFrames >= strangerFramesToLock {
                finishIdentityCheck(.stranger(distance: distance, limit: limit))
            }
        case .cannotSee:
            check.cannotSeeFrames += 1
            identityCheck = check
        case .noFace:
            break
        }
    }

    private func finishIdentityCheck(_ outcome: IdentityCheckOutcome) {
        guard let check = identityCheck else { return }
        identityCheck = nil
        identityCheckTimer?.invalidate()
        identityCheckTimer = nil
        frameRouting = enrollment == nil ? .presence : .enrollment
        eventLog.record("Slack Guard\(check.isTest ? " test" : ""): \(outcome.summary)")
        let handOverToWatch = !check.isTest && !outcome.shouldLock && shouldWatchSlackContinuously
        if handOverToWatch {
            startSlackWatch(cameraAlreadyOwned: check.cameraStartedForCheck)
        } else if check.cameraStartedForCheck, !machine.cameraRequested, !calibrating {
            cameraService.stop()
        }
        if !check.isTest, outcome.shouldLock {
            lockForSlackGuard(reason: outcome == .noFace
                ? "Slack Guard: Slack opened and no face was seen"
                : "Slack Guard: someone else opened Slack")
        }
        check.completion?(outcome)
    }

    private func reconcileSlackWatch() {
        guard shouldWatchSlackContinuously else {
            stopSlackWatch()
            return
        }
        guard let watch = slackWatch else {
            if identityCheck == nil {
                startSlackWatch(cameraAlreadyOwned: false)
            }
            return
        }
        if Clock.now() - watch.lastOwnerOrUnclearAt >= slackWatchNoFaceTimeout {
            lockForSlackGuard(reason: "Slack Guard: nobody in front of the Mac while Slack was open")
        }
    }

    private func startSlackWatch(cameraAlreadyOwned: Bool) {
        let cameraWasRunning = cameraService.isRunning
        slackWatch = SlackWatch(cameraStartedForWatch: cameraAlreadyOwned || !cameraWasRunning, lastOwnerOrUnclearAt: Clock.now())
        frameRouting = .identityCheck
        if cameraWasRunning {
            cameraService.setFramesPerSecond(slackWatchFramesPerSecond)
        } else {
            cameraService.start(framesPerSecond: slackWatchFramesPerSecond)
        }
        eventLog.record("Slack Guard: checking continuously while Slack is open")
    }

    private func stopSlackWatch() {
        guard let watch = slackWatch else { return }
        slackWatch = nil
        if identityCheck == nil {
            frameRouting = enrollment == nil ? .presence : .enrollment
            if watch.cameraStartedForWatch, !machine.cameraRequested, !calibrating {
                cameraService.stop()
            }
        }
        eventLog.record("Slack Guard: continuous check stopped")
    }

    private func handleSlackWatchSample(_ match: IdentityMatch) {
        guard var watch = slackWatch else { return }
        switch match {
        case .owner:
            watch.strangerFrames = 0
            watch.lastOwnerOrUnclearAt = Clock.now()
        case .cannotSee:
            watch.lastOwnerOrUnclearAt = Clock.now()
        case .stranger:
            watch.strangerFrames += 1
        case .noFace:
            break
        }
        slackWatch = watch
        if watch.strangerFrames >= strangerFramesToLock {
            lockForSlackGuard(reason: "Slack Guard: someone else was using Slack")
        }
    }

    private func lockForSlackGuard(reason: String) {
        stopSlackWatch()
        lastAutoLock = Date()
        lastAutoLockReason = reason
        eventLog.record("\(reason), locking")
        lockController.lock { [weak self] succeeded in
            if !succeeded {
                self?.lastAutoLock = nil
                self?.lastAutoLockReason = nil
                self?.eventLog.record("Slack Guard: lock failed")
            }
        }
    }

    private func handleEnrollmentSample(_ ownerPrint: VNFeaturePrintObservation?) {
        guard var current = enrollment else { return }
        if let ownerPrint {
            current.collected.append(ownerPrint)
        }
        current.progress(current.collected.count, current.target)
        enrollment = current
        if current.collected.count >= current.target {
            finishEnrollment()
        }
    }

    private func finishEnrollment() {
        enrollmentTimer?.invalidate()
        enrollmentTimer = nil
        guard let current = enrollment else { return }
        enrollment = nil
        frameRouting = identityCheck == nil ? .presence : .identityCheck
        guard current.collected.count >= minimumEnrollmentSamples else {
            eventLog.record("Slack Guard: face learning stopped, only \(current.collected.count) samples")
            current.completion(0)
            return
        }
        faceIdentity.addOwnerSamples(current.collected)
        eventLog.record("Slack Guard: saved \(current.collected.count) face samples (total \(faceIdentity.sampleCount))")
        current.completion(current.collected.count)
        onStateChanged?()
    }

    private func handleUnlock() {
        send(.screenUnlocked(now: Clock.now()))
        evaluateSchedule()
        if pausedUntilUnlock {
            if pausedBySchedule {
                pausedUntilUnlock = false
                pausedByUser = false
            } else {
                resume()
            }
        }
        if let lastAutoLock {
            notifier.notifyAutoLock(at: lastAutoLock, reason: lastAutoLockReason ?? autoLockReason)
            self.lastAutoLock = nil
            lastAutoLockReason = nil
        }
    }

    private var autoLockReason: String {
        let configuration = machine.configuration
        if configuration.cameraEnabled {
            let seconds = configuration.window == configuration.window.rounded()
                ? "\(Int(configuration.window)) s"
                : String(format: "%.1f s", configuration.window)
            return "nobody detected for \(seconds)"
        }
        return "no keyboard or mouse input for \(Int(configuration.window / 60)) min"
    }

    private func evaluateSchedule() {
        let schedule = settings.schedule
        let now = Date()
        let active = schedule.isActive(at: now)
        if active != lastScheduleActive {
            lastScheduleActive = active
            if active {
                enterActiveHours()
            } else {
                enterOffHours()
            }
        }
        scheduleTimer?.invalidate()
        scheduleTimer = nil
        guard let nextTransition = schedule.nextTransition(after: now) else { return }
        let timer = Timer(fire: nextTransition.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            self?.evaluateSchedule()
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        scheduleTimer = timer
    }

    private func enterOffHours() {
        pausedBySchedule = true
        eventLog.record("Outside active hours (\(settings.schedule.summary)), sleeping")
        if calibrating {
            onStateChanged?()
            return
        }
        send(.pause(until: nil))
    }

    private func enterActiveHours() {
        guard pausedBySchedule else { return }
        pausedBySchedule = false
        eventLog.record("Active hours started")
        guard !pausedByApp, !calibrating else {
            onStateChanged?()
            return
        }
        pausedByUser = false
        pausedUntilUnlock = false
        send(.resume(now: Clock.now()))
        if LockController.isScreenLocked {
            send(.screenLocked)
        }
    }

    private func handleFrontmost(_ application: NSRunningApplication) {
        if application.bundleIdentifier != Bundle.main.bundleIdentifier {
            lastFrontmostApplication = application
        }
        if application.bundleIdentifier == Self.slackBundleID {
            guardSlack(reason: "Slack came to the front")
        }
        reconcileSlackWatch()
        let shouldPause = application.bundleIdentifier.map(settings.pauseBundleIDs.contains) ?? false
        if shouldPause {
            guard !pausedByApp, !pausedByUser, !calibrating else { return }
            pausedByApp = true
            eventLog.record("Paused while \(application.localizedName ?? "app") is frontmost")
            send(.pause(until: nil))
        } else if pausedByApp {
            pausedByApp = false
            guard !pausedBySchedule else { return }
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
