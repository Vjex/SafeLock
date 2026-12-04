import AVFoundation
import CoreVideo
import Foundation

struct CameraInfo: Equatable {
    let uniqueID: String
    let name: String
    let isContinuity: Bool
}

final class CameraService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureMetadataOutputObjectsDelegate {
    var onFrame: ((CVPixelBuffer, CGRect?) -> Void)?
    var onFailure: ((DegradedReason) -> Void)?
    var onDevicesChanged: (() -> Void)?
    var onDiagnostic: ((String) -> Void)?

    let session = AVCaptureSession()
    private(set) var isRunning = false
    private(set) var activeDeviceID: String?
    private(set) var startedAt: TimeInterval = 0

    private let sessionQueue = DispatchQueue(label: "in.vjex.seatlock.camera", qos: .utility)
    private let output = AVCaptureVideoDataOutput()
    private let metadataOutput = AVCaptureMetadataOutput()
    private var latestMetadataFace: CGRect?
    private var latestMetadataTime: TimeInterval = 0
    private let metadataFreshness: TimeInterval = 0.5
    private var currentInput: AVCaptureDeviceInput?
    private var preferredDeviceID: String?
    private var framesPerSecond = 3
    private var lastFrameTime: TimeInterval = 0
    private var nextAcceptedFrameTime: TimeInterval = 0
    private var watchdog: Timer?
    private var restartAttempts = 0
    private let watchdogInterval: TimeInterval = 5
    private let stallThreshold: TimeInterval = 10
    private let maximumRestarts = 3
    private var deviceObservers: [NSObjectProtocol] = []

    override init() {
        super.init()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.setSampleBufferDelegate(self, queue: sessionQueue)
        metadataOutput.setMetadataObjectsDelegate(self, queue: sessionQueue)
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            deviceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                self?.handleDeviceChange(notification)
            })
        }
    }

    static var authorizationStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    static func availableCameras() -> [CameraInfo] {
        var deviceTypes: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .external]
        deviceTypes.append(.continuityCamera)
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: deviceTypes, mediaType: .video, position: .unspecified)
        return discovery.devices.map { device in
            CameraInfo(uniqueID: device.uniqueID, name: device.localizedName, isContinuity: device.deviceType == .continuityCamera)
        }
    }

    func setPreferredDevice(uniqueID: String?) {
        preferredDeviceID = uniqueID
        if isRunning {
            stop()
            start(framesPerSecond: framesPerSecond)
        }
    }

    func start(framesPerSecond requestedFramesPerSecond: Int) {
        framesPerSecond = requestedFramesPerSecond
        guard !isRunning else {
            setFramesPerSecond(requestedFramesPerSecond)
            return
        }
        switch Self.authorizationStatus {
        case .authorized:
            startAuthorized()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.startAuthorized()
                    } else {
                        self?.onFailure?(.permissionDenied)
                    }
                }
            }
        default:
            onFailure?(.permissionDenied)
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        watchdog?.invalidate()
        watchdog = nil
        sessionQueue.async { [session] in
            session.stopRunning()
        }
    }

    func setFramesPerSecond(_ requestedFramesPerSecond: Int) {
        framesPerSecond = requestedFramesPerSecond
        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentInput?.device else { return }
            self.applyFrameRate(to: device)
        }
    }

    private func startAuthorized() {
        guard let device = selectDevice() else {
            onFailure?(.noCamera)
            return
        }
        isRunning = true
        startedAt = Clock.now()
        lastFrameTime = startedAt
        restartAttempts = 0
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let configured = self.configureSession(with: device)
            DispatchQueue.main.async {
                guard self.isRunning else { return }
                if configured {
                    self.activeDeviceID = device.uniqueID
                    self.startWatchdog()
                } else {
                    self.isRunning = false
                    self.onFailure?(.sessionFailed)
                }
            }
        }
    }

    private func selectDevice() -> AVCaptureDevice? {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified)
        let devices = discovery.devices
        if let preferredDeviceID, let pinned = devices.first(where: { device in device.uniqueID == preferredDeviceID }) {
            return pinned
        }
        return devices.first(where: { device in device.deviceType == .builtInWideAngleCamera })
            ?? devices.first(where: { device in device.deviceType != .continuityCamera })
    }

    private func configureSession(with device: AVCaptureDevice) -> Bool {
        session.beginConfiguration()
        if let currentInput {
            session.removeInput(currentInput)
            self.currentInput = nil
        }
        session.outputs.forEach(session.removeOutput)
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        currentInput = input
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            return false
        }
        session.addOutput(output)
        if session.canAddOutput(metadataOutput) {
            session.addOutput(metadataOutput)
            if metadataOutput.availableMetadataObjectTypes.contains(.face) {
                metadataOutput.metadataObjectTypes = [.face]
                report("Camera face metadata available, Vision runs only when no face is reported")
            } else {
                report("Camera face metadata not available on this device, Vision runs every frame")
            }
        }
        session.commitConfiguration()
        session.startRunning()
        selectSmallFormat(on: device)
        applyFrameRate(to: device)
        return session.isRunning
    }

    private var hasDumpedFormats = false

    private func selectSmallFormat(on device: AVCaptureDevice) {
        if !hasDumpedFormats {
            hasDumpedFormats = true
            for format in device.formats {
                report("Format: \(Self.describe(format))")
            }
            report("Reactions enabled system-wide: \(AVCaptureDevice.reactionEffectsEnabled), gestures: \(AVCaptureDevice.reactionEffectGesturesEnabled)")
        }
        let candidates = device.formats.filter { format in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            return dimensions.width >= 320 && dimensions.width <= 640 && subtype == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
        let ranked = candidates.sorted { first, second in
            let firstCost = Self.featureCost(of: first)
            let secondCost = Self.featureCost(of: second)
            if firstCost != secondCost { return firstCost < secondCost }
            let firstDimensions = CMVideoFormatDescriptionGetDimensions(first.formatDescription)
            let secondDimensions = CMVideoFormatDescriptionGetDimensions(second.formatDescription)
            return firstDimensions.width * firstDimensions.height < secondDimensions.width * secondDimensions.height
        }
        guard let chosen = ranked.first, (try? device.lockForConfiguration()) != nil else {
            report("No small 420v format found, keeping \(Self.describe(device.activeFormat))")
            return
        }
        device.activeFormat = chosen
        device.unlockForConfiguration()
        report("Chosen format: \(Self.describe(chosen))")
    }

    private static func featureCost(of format: AVCaptureDevice.Format) -> Int {
        var cost = 0
        if format.reactionEffectsSupported { cost += 2 }
        if format.isCenterStageSupported { cost += 1 }
        return cost
    }

    private static func describe(_ format: AVCaptureDevice.Format) -> String {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
        let fourCC = String(bytes: [UInt8(subtype >> 24 & 0xFF), UInt8(subtype >> 16 & 0xFF), UInt8(subtype >> 8 & 0xFF), UInt8(subtype & 0xFF)], encoding: .ascii) ?? "?"
        let ranges = format.videoSupportedFrameRateRanges.map { range in String(format: "%.0f–%.0f", range.minFrameRate, range.maxFrameRate) }.joined(separator: ",")
        return "\(dimensions.width)x\(dimensions.height) \(fourCC) fps \(ranges) reactions=\(format.reactionEffectsSupported) centerStage=\(format.isCenterStageSupported)"
    }

    private func applyFrameRate(to device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
        } catch {
            report("Camera lockForConfiguration failed: \(error.localizedDescription)")
            return
        }
        defer { device.unlockForConfiguration() }
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        let minimumSupported = ranges.map { range in range.minFrameRate }.min() ?? 1
        let maximumSupported = ranges.map { range in range.maxFrameRate }.max() ?? 30
        let clamped = min(max(Double(framesPerSecond), minimumSupported), maximumSupported)
        let duration = CMTime(value: 1, timescale: CMTimeScale(clamped.rounded()))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        report(String(format: "Camera %@ %dx%d, hardware range %.0f–%.0f fps, hardware cap %.0f fps, software cap %d fps",
                      device.localizedName, dimensions.width, dimensions.height, minimumSupported, maximumSupported, clamped, framesPerSecond))
    }

    private func report(_ message: String) {
        DispatchQueue.main.async { [weak self] in self?.onDiagnostic?(message) }
    }

    private func startWatchdog() {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: watchdogInterval, repeats: true) { [weak self] _ in
            self?.checkForStall()
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func checkForStall() {
        guard isRunning, Clock.now() - lastFrameTime > stallThreshold else { return }
        restartAttempts += 1
        if restartAttempts > maximumRestarts {
            stop()
            onFailure?(.stalled)
            return
        }
        let attempts = restartAttempts
        stop()
        start(framesPerSecond: framesPerSecond)
        restartAttempts = attempts
    }

    private func handleDeviceChange(_ notification: Notification) {
        onDevicesChanged?()
        guard notification.name == AVCaptureDevice.wasDisconnectedNotification,
              let device = notification.object as? AVCaptureDevice,
              device.uniqueID == activeDeviceID else { return }
        stop()
        onFailure?(.noCamera)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Clock.now()
        lastFrameTime = now
        guard now >= nextAcceptedFrameTime else { return }
        nextAcceptedFrameTime = now + 1.0 / Double(max(framesPerSecond, 1)) - 0.02
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let metadataFace = now - latestMetadataTime <= metadataFreshness ? latestMetadataFace : nil
        onFrame?(pixelBuffer, metadataFace)
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        latestMetadataTime = Clock.now()
        let faces = metadataObjects.compactMap { object in object as? AVMetadataFaceObject }
        latestMetadataFace = faces.map { face in face.bounds }.max { first, second in first.height < second.height }
    }
}
