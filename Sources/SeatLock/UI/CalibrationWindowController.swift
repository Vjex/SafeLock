import AppKit
import AVFoundation

final class CalibrationWindowController: NSWindowController, NSWindowDelegate {
    private let coordinator: PresenceCoordinator
    private let previewLayer: AVCaptureVideoPreviewLayer
    private let boxesLayer = CAShapeLayer()
    private let liveHintLabel = NSTextField(labelWithString: "")

    private let faceStepBadge = NSTextField(labelWithString: "1")
    private let faceStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let faceProgress = NSProgressIndicator()
    private let faceButton = NSButton(title: "Start", target: nil, action: nil)
    private let faceTestButton = NSButton(title: "Test: is it me?", target: nil, action: nil)
    private let faceTestResultLabel = NSTextField(labelWithString: "")

    private let seatStepBadge = NSTextField(labelWithString: "2")
    private let seatStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let seatedButton = NSButton(title: "Save Seated Position", target: nil, action: nil)
    private let standingButton = NSButton(title: "Save Standing (optional)", target: nil, action: nil)
    private let clearPositionsButton = NSButton(title: "Clear All", target: nil, action: nil)

    private let doneButton = NSButton(title: "Done", target: nil, action: nil)

    private var recentFaceBoxes: [CGRect] = []
    private var recentBodyBoxes: [CGRect] = []
    private var positions: [SavedPosition] = []
    private var positionsChanged = false
    private var freshReadings = 0
    private let minimumFreshReadings = 5
    private var framesWithoutPerson = 0
    private var isRegisteringFace = false
    private let recentLimit = 20
    private let faceSampleTarget = 20
    private var isOpen = false

    private static let previewSize = NSSize(width: 420, height: 236)
    private static let stepTextWidth: CGFloat = 470
    private static let cardWidth: CGFloat = stepTextWidth + 74
    private static let windowWidth: CGFloat = 24 + previewSize.width + 20 + cardWidth + 24

    init(coordinator: PresenceCoordinator) {
        self.coordinator = coordinator
        previewLayer = AVCaptureVideoPreviewLayer(session: coordinator.cameraService.session)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.windowWidth, height: 700),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Set Up Safe Lock"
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
        positions = coordinator.settings.calibration.positions ?? []
        positionsChanged = false
        refreshFaceStep()
        refreshSeatStep()
        coordinator.beginCalibration { [weak self] result in self?.handle(result) }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard isOpen else { return }
        isOpen = false
        isRegisteringFace = false
        coordinator.endCalibration(saved: nil)
    }

    private func buildContent() {
        guard let window, let content = window.contentView else { return }

        let titleLabel = NSTextField(labelWithString: "Set up Safe Lock in 2 quick steps")
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        let subtitleLabel = NSTextField(labelWithString: "Takes under a minute. The camera picture stays on this Mac and is never saved.")
        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = .secondaryLabelColor

        let previewView = NSView(frame: NSRect(origin: .zero, size: Self.previewSize))
        previewView.wantsLayer = true
        previewView.layer?.backgroundColor = NSColor.black.cgColor
        previewView.layer?.cornerRadius = 12
        previewView.layer?.masksToBounds = true
        previewLayer.frame = previewView.bounds
        previewLayer.videoGravity = .resizeAspect
        boxesLayer.frame = previewView.bounds
        boxesLayer.fillColor = nil
        boxesLayer.lineWidth = 3
        boxesLayer.strokeColor = NSColor.systemGreen.cgColor
        previewView.layer?.addSublayer(previewLayer)
        previewView.layer?.addSublayer(boxesLayer)
        previewView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            previewView.widthAnchor.constraint(equalToConstant: Self.previewSize.width),
            previewView.heightAnchor.constraint(equalToConstant: Self.previewSize.height),
        ])

        liveHintLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        liveHintLabel.alignment = .center

        faceButton.target = self
        faceButton.action = #selector(registerFace)
        faceButton.bezelStyle = .rounded
        faceButton.controlSize = .large
        faceProgress.style = .bar
        faceProgress.isIndeterminate = false
        faceProgress.minValue = 0
        faceProgress.maxValue = Double(faceSampleTarget)
        faceProgress.isHidden = true
        faceProgress.translatesAutoresizingMaskIntoConstraints = false
        faceProgress.widthAnchor.constraint(equalToConstant: Self.stepTextWidth).isActive = true
        faceTestButton.target = self
        faceTestButton.action = #selector(testFace)
        faceTestButton.bezelStyle = .rounded
        faceTestButton.controlSize = .large
        faceTestResultLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        let faceButtons = NSStackView(views: [faceButton, faceTestButton])
        faceButtons.spacing = 8
        let faceStep = makeStepCard(
            badge: faceStepBadge,
            title: "Register your face (for Slack Guard)",
            instructions: "Safe Lock learns what you look like, so it can tell when someone else opens your Slack.",
            statusLabel: faceStatusLabel,
            controls: [Self.makeFaceGuide(), faceProgress, faceButtons, faceTestResultLabel])

        seatedButton.target = self
        seatedButton.action = #selector(saveSeated)
        standingButton.target = self
        standingButton.action = #selector(saveStanding)
        clearPositionsButton.target = self
        clearPositionsButton.action = #selector(clearPositions)
        for button in [seatedButton, standingButton, clearPositionsButton] {
            button.bezelStyle = .rounded
        }
        let seatButtons = NSStackView(views: [seatedButton, standingButton, clearPositionsButton])
        seatButtons.spacing = 8
        let seatStep = makeStepCard(
            badge: seatStepBadge,
            title: "Save your seat positions (only for Auto Lock modes)",
            instructions: "Save 2–3 seated positions for better readings and fewer false locks: sit normally → Save, lean back a little → Save, lean forward → Save. Wait for the green box each time. Skip this in Slack Guard mode.",
            statusLabel: seatStatusLabel,
            controls: [seatButtons])

        doneButton.target = self
        doneButton.action = #selector(finish)
        doneButton.bezelStyle = .rounded
        doneButton.controlSize = .large
        doneButton.keyEquivalent = "\r"
        let footerLabel = NSTextField(labelWithString: "Open this again any time: Settings → Camera → Set Up Camera & Face…")
        footerLabel.font = .systemFont(ofSize: 11)
        footerLabel.textColor = .tertiaryLabelColor

        liveHintLabel.preferredMaxLayoutWidth = Self.previewSize.width
        liveHintLabel.lineBreakMode = .byWordWrapping
        liveHintLabel.maximumNumberOfLines = 2
        let previewColumn = NSStackView(views: [previewView, liveHintLabel])
        previewColumn.orientation = .vertical
        previewColumn.spacing = 10
        let stepsColumn = NSStackView(views: [faceStep, seatStep])
        stepsColumn.orientation = .vertical
        stepsColumn.spacing = 12
        let columns = NSStackView(views: [previewColumn, stepsColumn])
        columns.alignment = .top
        columns.spacing = 20

        let stack = NSStackView(views: [titleLabel, subtitleLabel, columns, doneButton, footerLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.setCustomSpacing(16, after: subtitleLabel)
        stack.setCustomSpacing(18, after: columns)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 18, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: Self.windowWidth),
        ])
        content.layoutSubtreeIfNeeded()
        window.setContentSize(content.fittingSize)
    }

    private static func makeFaceGuide() -> NSView {
        let guideSteps = [
            ("🪑", "Sit where you normally work and face the screen. Light in front of you, not a bright window behind you."),
            ("▶️", "Click Start."),
            ("↔️", "Slowly turn your head a little left and right, and a little up and down, until the bar fills (about 7 s)."),
            ("✅", "Click \"Test: is it me?\". It should say \"It's you ✅\". If not, click Add More Samples once more."),
            ("👓", "Wear glasses sometimes? Register once with them and once without."),
        ]
        let rows: [NSView] = guideSteps.enumerated().map { index, step in
            let marker = NSTextField(labelWithString: "\(index + 1). \(step.0)")
            marker.font = .systemFont(ofSize: 12, weight: .bold)
            marker.translatesAutoresizingMaskIntoConstraints = false
            marker.widthAnchor.constraint(equalToConstant: 42).isActive = true
            let text = NSTextField(wrappingLabelWithString: step.1)
            text.font = .systemFont(ofSize: 12)
            text.isSelectable = false
            text.preferredMaxLayoutWidth = stepTextWidth - 70
            text.translatesAutoresizingMaskIntoConstraints = false
            text.widthAnchor.constraint(equalToConstant: stepTextWidth - 70).isActive = true
            let row = NSStackView(views: [marker, text])
            row.alignment = .top
            row.spacing = 6
            return row
        }
        let title = NSTextField(labelWithString: "📖 How to register")
        title.font = .systemFont(ofSize: 12, weight: .bold)
        let guide = NSStackView(views: [title] + rows)
        guide.orientation = .vertical
        guide.alignment = .leading
        guide.spacing = 5
        guide.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        guide.wantsLayer = true
        guide.layer?.cornerRadius = 8
        guide.layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.7).cgColor
        guide.translatesAutoresizingMaskIntoConstraints = false
        guide.widthAnchor.constraint(equalToConstant: stepTextWidth).isActive = true
        return guide
    }

    private func makeStepCard(badge: NSTextField, title: String, instructions: String, statusLabel: NSTextField, controls: [NSView]) -> NSView {
        badge.font = .systemFont(ofSize: 15, weight: .bold)
        badge.alignment = .center
        badge.textColor = .white
        badge.wantsLayer = true
        badge.drawsBackground = true
        badge.backgroundColor = .controlAccentColor
        badge.layer?.cornerRadius = 14
        badge.layer?.masksToBounds = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 28),
            badge.heightAnchor.constraint(equalToConstant: 28),
        ])

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 14, weight: .bold)
        let instructionsLabel = NSTextField(wrappingLabelWithString: instructions)
        instructionsLabel.font = .systemFont(ofSize: 12)
        instructionsLabel.textColor = .secondaryLabelColor
        instructionsLabel.preferredMaxLayoutWidth = Self.stepTextWidth
        instructionsLabel.isSelectable = false
        statusLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        statusLabel.preferredMaxLayoutWidth = Self.stepTextWidth
        statusLabel.isSelectable = false

        let textColumn = NSStackView(views: [titleLabel, instructionsLabel] + controls + [statusLabel])
        textColumn.orientation = .vertical
        textColumn.alignment = .leading
        textColumn.spacing = 8
        textColumn.translatesAutoresizingMaskIntoConstraints = false
        textColumn.widthAnchor.constraint(equalToConstant: Self.stepTextWidth).isActive = true

        let row = NSStackView(views: [badge, textColumn])
        row.alignment = .top
        row.spacing = 14
        row.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        row.wantsLayer = true
        row.layer?.cornerRadius = 12
        row.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.08).cgColor
        row.layer?.borderWidth = 1
        row.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalToConstant: Self.cardWidth).isActive = true
        return row
    }

    private func handle(_ result: DetectionResult) {
        if result.isBlocked || result.isDark {
            boxesLayer.path = nil
            setLiveHint(result.isBlocked ? "🙈 Camera looks covered" : "🌑 Too dark, turn on a light in front of you", color: .systemOrange)
            return
        }
        let largestFace = result.faceBoxes.max(by: { first, second in first.height < second.height })
        let largestBody = result.bodyBoxes.max(by: { first, second in first.height < second.height })
        if let largestFace { append(largestFace, to: &recentFaceBoxes) }
        if let largestBody { append(largestBody, to: &recentBodyBoxes) }
        if largestFace != nil || largestBody != nil {
            freshReadings += 1
        }
        framesWithoutPerson = largestFace == nil && largestBody == nil ? framesWithoutPerson + 1 : 0

        let path = CGMutablePath()
        for box in result.faceBoxes + result.bodyBoxes {
            path.addRect(layerRect(for: box))
        }
        boxesLayer.path = path

        if largestFace != nil {
            setLiveHint("✅ Face found, looking good", color: .systemGreen)
        } else if framesWithoutPerson > 6 {
            setLiveHint("😶 No face seen. Look at the screen and tilt the lid so your head is in view", color: .systemOrange)
        } else {
            setLiveHint("👀 Looking for you…", color: .secondaryLabelColor)
        }
    }

    private func setLiveHint(_ text: String, color: NSColor) {
        liveHintLabel.stringValue = text
        liveHintLabel.textColor = color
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

    private func refreshFaceStep() {
        let samples = coordinator.faceIdentity.sampleCount
        if isRegisteringFace {
            faceButton.title = "Learning… keep turning slowly"
            faceButton.isEnabled = false
            faceTestButton.isEnabled = false
            return
        }
        faceButton.isEnabled = true
        faceTestButton.isEnabled = coordinator.faceIdentity.isEnrolled
        faceProgress.isHidden = true
        if coordinator.faceIdentity.isEnrolled {
            markStep(faceStepBadge, done: true)
            faceStatusLabel.stringValue = "✅ Face registered (\(samples) samples). Tip: add more in different lighting for better accuracy."
            faceStatusLabel.textColor = .systemGreen
            faceButton.title = "Add More Samples"
        } else {
            markStep(faceStepBadge, done: false)
            faceStatusLabel.stringValue = "Not done yet. Slack Guard cannot protect Slack until this is done."
            faceStatusLabel.textColor = .systemOrange
            faceButton.title = "Start"
        }
    }

    private func refreshSeatStep() {
        let seatedCount = positions.filter { position in !position.isStanding }.count
        let standingCount = positions.count - seatedCount
        markStep(seatStepBadge, done: seatedCount > 0)
        clearPositionsButton.isEnabled = !positions.isEmpty
        guard seatedCount > 0 else {
            if coordinator.settings.calibration.calibratedAt != nil, !positionsChanged {
                seatStatusLabel.stringValue = "An older calibration is in use. Positions you save now will replace it."
            } else {
                seatStatusLabel.stringValue = "No positions saved yet. Optional in Slack Guard mode."
            }
            seatStatusLabel.textColor = .secondaryLabelColor
            return
        }
        let standingText = standingCount > 0 ? " + \(standingCount) standing" : ""
        let nextHint: String
        switch seatedCount {
        case 1: nextHint = "Next: lean back a little, wait for the green box, and click Save Seated Position again."
        case 2: nextHint = "Next: lean forward (like typing close to the screen) and save once more."
        default: nextHint = "That's plenty. Add more any time, or click Done."
        }
        seatStatusLabel.stringValue = "✅ \(seatedCount) seated\(standingText) saved. \(nextHint)"
        seatStatusLabel.textColor = .systemGreen
    }

    private func markStep(_ badge: NSTextField, done: Bool) {
        badge.stringValue = done ? "✓" : (badge === faceStepBadge ? "1" : "2")
        badge.backgroundColor = done ? .systemGreen : .controlAccentColor
    }

    @objc private func registerFace() {
        isRegisteringFace = true
        faceProgress.doubleValue = 0
        faceProgress.isHidden = false
        faceStatusLabel.stringValue = "Slowly turn your head a little left, then right. Keep looking at the screen."
        faceStatusLabel.textColor = .controlAccentColor
        refreshFaceStep()
        coordinator.captureOwnerFace(sampleCount: faceSampleTarget, progress: { [weak self] collected, _ in
            self?.faceProgress.doubleValue = Double(collected)
        }, completion: { [weak self] saved in
            guard let self else { return }
            self.isRegisteringFace = false
            self.refreshFaceStep()
            if saved == 0, !self.coordinator.faceIdentity.isEnrolled {
                self.faceStatusLabel.stringValue = "Could not learn your face. Make sure your face is in the green box and try again."
                self.faceStatusLabel.textColor = .systemRed
            }
        })
    }

    @objc private func testFace() {
        faceTestButton.isEnabled = false
        faceTestResultLabel.stringValue = "Looking… keep looking at the screen"
        faceTestResultLabel.textColor = .secondaryLabelColor
        coordinator.testIdentity { [weak self] outcome in
            guard let self else { return }
            self.faceTestButton.isEnabled = self.coordinator.faceIdentity.isEnrolled
            self.faceTestResultLabel.stringValue = "Result: \(outcome.summary)"
            switch outcome {
            case .verified: self.faceTestResultLabel.textColor = .systemGreen
            case .stranger, .noFace: self.faceTestResultLabel.textColor = .systemRed
            default: self.faceTestResultLabel.textColor = .systemOrange
            }
        }
    }

    @objc private func saveSeated() {
        savePosition(isStanding: false)
    }

    @objc private func saveStanding() {
        savePosition(isStanding: true)
    }

    private func savePosition(isStanding: Bool) {
        guard freshReadings >= minimumFreshReadings,
              let position = SavedPosition(isStanding: isStanding, faceBoxes: recentFaceBoxes, bodyBoxes: recentBodyBoxes) else {
            seatStatusLabel.stringValue = isStanding
                ? "Stand next to the desk and hold still until the green box appears, then save."
                : "Hold this position until the green box appears for a couple of seconds, then save."
            seatStatusLabel.textColor = .systemOrange
            return
        }
        positions.append(position)
        positionsChanged = true
        recentFaceBoxes.removeAll()
        recentBodyBoxes.removeAll()
        freshReadings = 0
        refreshSeatStep()
    }

    @objc private func clearPositions() {
        positions.removeAll()
        positionsChanged = true
        refreshSeatStep()
    }

    @objc private func finish() {
        let calibration = positionsChanged ? Calibration.build(from: positions) : nil
        isOpen = false
        isRegisteringFace = false
        coordinator.endCalibration(saved: calibration)
        coordinator.settings.hasCompletedFirstRun = true
        close()
    }

    private func resetCollections() {
        recentFaceBoxes.removeAll()
        recentBodyBoxes.removeAll()
        freshReadings = 0
        framesWithoutPerson = 0
        boxesLayer.path = nil
        faceTestResultLabel.stringValue = ""
        setLiveHint("👀 Starting camera…", color: .secondaryLabelColor)
    }
}
