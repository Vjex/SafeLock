import AppKit
import AVFoundation

final class CalibrationWindowController: NSWindowController, NSWindowDelegate {
    private let coordinator: PresenceCoordinator
    private let previewLayer: AVCaptureVideoPreviewLayer
    private let boxesLayer = CAShapeLayer()
    private let statusLabel = NSTextField(labelWithString: "")
    private let seatedButton = NSButton(title: "Save Seated Position", target: nil, action: nil)
    private let standingButton = NSButton(title: "Save Standing Position", target: nil, action: nil)
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)

    private var recentFaceBoxes: [CGRect] = []
    private var recentBodyBoxes: [CGRect] = []
    private var seatedFaces: [CGRect] = []
    private var seatedBodies: [CGRect] = []
    private var standingFaces: [CGRect] = []
    private var standingBodies: [CGRect] = []
    private var framesWithoutPerson = 0
    private let recentLimit = 20
    private var isOpen = false

    init(coordinator: PresenceCoordinator) {
        self.coordinator = coordinator
        previewLayer = AVCaptureVideoPreviewLayer(session: coordinator.cameraService.session)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 600),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Calibrate Camera"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildContent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func open() {
        guard !isOpen else {
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        isOpen = true
        resetCollections()
        coordinator.beginCalibration { [weak self] result in self?.handle(result) }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard isOpen else { return }
        isOpen = false
        coordinator.endCalibration(saved: nil)
    }

    private func buildContent() {
        guard let window, let content = window.contentView else { return }
        let previewView = NSView(frame: NSRect(x: 0, y: 120, width: 720, height: 480))
        previewView.wantsLayer = true
        previewView.layer?.backgroundColor = NSColor.black.cgColor
        previewLayer.frame = previewView.bounds
        previewLayer.videoGravity = .resizeAspect
        previewLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        boxesLayer.frame = previewView.bounds
        boxesLayer.fillColor = nil
        boxesLayer.lineWidth = 2
        boxesLayer.strokeColor = NSColor.systemGreen.cgColor
        previewView.layer?.addSublayer(previewLayer)
        previewView.layer?.addSublayer(boxesLayer)
        content.addSubview(previewView)

        statusLabel.frame = NSRect(x: 20, y: 76, width: 680, height: 36)
        statusLabel.maximumNumberOfLines = 2
        statusLabel.lineBreakMode = .byWordWrapping
        content.addSubview(statusLabel)

        let buttons = [seatedButton, standingButton, doneButton]
        let selectors: [Selector] = [#selector(saveSeated), #selector(saveStanding), #selector(finish)]
        for (index, button) in buttons.enumerated() {
            button.target = self
            button.action = selectors[index]
            button.bezelStyle = .rounded
            button.frame = NSRect(x: 20 + index * 230, y: 24, width: 220, height: 32)
            content.addSubview(button)
        }
        doneButton.keyEquivalent = "\r"
        updateStatus(prefix: "Sit normally and wait for the green boxes.")
    }

    private func handle(_ result: DetectionResult) {
        if result.isBlocked || result.isDark {
            boxesLayer.path = nil
            updateStatus(prefix: result.isBlocked ? "Camera looks covered." : "Too dark — the camera cannot see you.")
            return
        }
        let largestFace = result.faceBoxes.max(by: { first, second in first.height < second.height })
        let largestBody = result.bodyBoxes.max(by: { first, second in first.height < second.height })
        if let largestFace { append(largestFace, to: &recentFaceBoxes) }
        if let largestBody { append(largestBody, to: &recentBodyBoxes) }
        framesWithoutPerson = largestFace == nil && largestBody == nil ? framesWithoutPerson + 1 : 0

        let path = CGMutablePath()
        for box in result.faceBoxes + result.bodyBoxes {
            path.addRect(layerRect(for: box))
        }
        boxesLayer.path = path

        if framesWithoutPerson > 10 {
            updateStatus(prefix: "Nothing detected. Tilt the lid so your head and shoulders are in view.")
        } else {
            let face = largestFace.map { box in "face \(Int(box.height * 100)) %" } ?? "no face"
            let body = largestBody.map { box in "body \(Int(box.height * 100)) %" } ?? "no body"
            updateStatus(prefix: "Seeing you: \(face), \(body) of frame height.")
        }
    }

    private func append(_ box: CGRect, to collection: inout [CGRect]) {
        collection.append(box)
        if collection.count > recentLimit {
            collection.removeFirst(collection.count - recentLimit)
        }
    }

    private func layerRect(for visionRect: CGRect) -> CGRect {
        let metadataRect = CGRect(x: visionRect.minX, y: 1 - visionRect.maxY, width: visionRect.width, height: visionRect.height)
        return previewLayer.layerRectConverted(fromMetadataOutputRect: metadataRect)
    }

    private func updateStatus(prefix: String) {
        var parts = [prefix]
        parts.append("Seated: \(seatedFaces.isEmpty && seatedBodies.isEmpty ? "not saved" : "saved")")
        parts.append("Standing: \(standingFaces.isEmpty && standingBodies.isEmpty ? "optional" : "saved")")
        statusLabel.stringValue = parts.joined(separator: "   ·   ")
    }

    @objc private func saveSeated() {
        seatedFaces = recentFaceBoxes
        seatedBodies = recentBodyBoxes
        updateStatus(prefix: seatedFaces.isEmpty && seatedBodies.isEmpty ? "Nothing to save yet, wait for boxes." : "Seated position saved.")
    }

    @objc private func saveStanding() {
        standingFaces = recentFaceBoxes
        standingBodies = recentBodyBoxes
        updateStatus(prefix: standingFaces.isEmpty && standingBodies.isEmpty ? "Nothing to save yet, wait for boxes." : "Standing position saved.")
    }

    @objc private func finish() {
        let calibration = buildCalibration()
        isOpen = false
        coordinator.endCalibration(saved: calibration)
        coordinator.settings.hasCompletedFirstRun = true
        close()
    }

    private func buildCalibration() -> Calibration? {
        let faces = seatedFaces + standingFaces
        let bodies = seatedBodies + standingBodies
        guard !faces.isEmpty || !bodies.isEmpty else { return nil }
        var union = (faces + bodies).reduce(CGRect.null) { accumulated, box in accumulated.union(box) }
        union = union.insetBy(dx: -union.width * 0.25, dy: -union.height * 0.25)
        union = union.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        var calibration = Calibration.default
        calibration.regionOfInterest = union
        if let faceMedian = Self.medianHeight(of: seatedFaces, standingFaces) {
            calibration.minimumFaceHeight = max(0.04, faceMedian * 0.55)
        }
        if let bodyMedian = Self.medianHeight(of: seatedBodies, standingBodies) {
            calibration.minimumBodyHeight = max(0.10, bodyMedian * 0.5)
        }
        calibration.calibratedAt = Date()
        return calibration
    }

    private static func medianHeight(of seated: [CGRect], _ standing: [CGRect]) -> CGFloat? {
        let medians = [seated, standing].compactMap { boxes -> CGFloat? in
            guard !boxes.isEmpty else { return nil }
            let sorted = boxes.map { box in box.height }.sorted()
            return sorted[sorted.count / 2]
        }
        return medians.min()
    }

    private func resetCollections() {
        recentFaceBoxes.removeAll()
        recentBodyBoxes.removeAll()
        seatedFaces.removeAll()
        seatedBodies.removeAll()
        standingFaces.removeAll()
        standingBodies.removeAll()
        framesWithoutPerson = 0
        boxesLayer.path = nil
        updateStatus(prefix: "Sit normally and wait for the green boxes.")
    }
}
