import AppKit

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let coordinator: PresenceCoordinator
    private let settings: Settings
    private let eventLog: EventLog
    private let openCalibration: () -> Void
    private let showWelcomeBanner: () -> Void
    private let refreshStatusItem: () -> Void
    private let checkForUpdates: () -> Void

    private var window: NSWindow?
    private var modeButtons: [ProfileKind: NSButton] = [:]
    private let currentModeLabel = NSTextField(labelWithString: "")
    private let alwaysActiveButton = NSButton(radioButtonWithTitle: "Always (24×7)", target: nil, action: nil)
    private let timeWindowButton = NSButton(radioButtonWithTitle: "Only during these hours", target: nil, action: nil)
    private let startPicker = NSDatePicker()
    private let endPicker = NSDatePicker()
    private let scheduleStatusLabel = NSTextField(labelWithString: "")
    private let slackModeLabel = NSTextField(labelWithString: "")
    private let useSlackGuardButton = NSButton(title: "Use Slack Guard Mode", target: nil, action: nil)
    private let faceStatusLabel = NSTextField(labelWithString: "")
    private let testResultLabel = NSTextField(labelWithString: "")
    private let testButton = NSButton(title: "Test Now", target: nil, action: nil)
    private let forgetFaceButton = NSButton(title: "Forget My Face", target: nil, action: nil)
    private let watchWhileOpenCheckbox = NSButton(checkboxWithTitle: "Keep checking while Slack is open (uses more battery)", target: nil, action: nil)

    private static let contentWidth: CGFloat = 560
    private static let textWidth: CGFloat = contentWidth - 56

    private let absenceWindowChoices: [(title: String, seconds: TimeInterval?)] = [
        ("Mode default", nil), ("1.5 s (fastest)", 1.5), ("4 s", 4), ("8 s (most forgiving)", 8),
    ]
    private let inputOnlyChoices: [TimeInterval] = [60, 120, 180, 300, 600, 900]

    init(coordinator: PresenceCoordinator, settings: Settings, eventLog: EventLog,
         openCalibration: @escaping () -> Void, showWelcomeBanner: @escaping () -> Void,
         refreshStatusItem: @escaping () -> Void, checkForUpdates: @escaping () -> Void) {
        self.coordinator = coordinator
        self.settings = settings
        self.eventLog = eventLog
        self.openCalibration = openCalibration
        self.showWelcomeBanner = showWelcomeBanner
        self.refreshStatusItem = refreshStatusItem
        self.checkForUpdates = checkForUpdates
        super.init()
    }

    func open() {
        if let window, window.isVisible {
            refreshDynamicValues()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let tabController = NSTabViewController()
        tabController.tabStyle = .toolbar
        let tabs = [
            ("Slack Guard", "lock.shield", makeSlackGuardViews()),
            ("Modes", "battery.75percent", makeModesViews()),
            ("Schedule", "clock", makeScheduleViews()),
            ("Camera", "camera", makeCameraViews()),
            ("General", "gearshape", makeGeneralViews()),
        ]
        for tab in tabs {
            let stack = Self.stack(tab.2, spacing: 10)
            tabController.addTabViewItem(Self.tabItem(title: tab.0, symbol: tab.1, stack: stack, height: stack.fittingSize.height + 48))
        }

        let settingsWindow = NSWindow(contentViewController: tabController)
        settingsWindow.styleMask = [.titled, .closable]
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.delegate = self
        window = settingsWindow
        refreshDynamicValues()
        settingsWindow.center()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        refreshDynamicValues()
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        modeButtons.removeAll()
    }

    private func makeSlackGuardViews() -> [NSView] {
        slackModeLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        useSlackGuardButton.target = self
        useSlackGuardButton.action = #selector(useSlackGuard)
        faceStatusLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        testResultLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        testResultLabel.textColor = .secondaryLabelColor
        testButton.target = self
        testButton.action = #selector(testIdentity)
        forgetFaceButton.target = self
        forgetFaceButton.action = #selector(forgetFace)
        let registerButton = NSButton(title: "Register / Update My Face…", target: self, action: #selector(calibrate))
        registerButton.keyEquivalent = ""
        let faceButtons = NSStackView(views: [registerButton, testButton, forgetFaceButton])
        faceButtons.spacing = 8

        let strictnessPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for strictness in SlackGuardStrictness.allCases {
            strictnessPopup.addItem(withTitle: strictness.title)
        }
        strictnessPopup.selectItem(at: SlackGuardStrictness.allCases.firstIndex(of: settings.slackGuardStrictness) ?? 1)
        strictnessPopup.target = self
        strictnessPopup.action = #selector(selectStrictness(_:))

        watchWhileOpenCheckbox.target = self
        watchWhileOpenCheckbox.action = #selector(toggleWatchWhileOpen(_:))
        watchWhileOpenCheckbox.font = .systemFont(ofSize: 13, weight: .semibold)
        watchWhileOpenCheckbox.state = settings.slackGuardWatchWhileOpen ? .on : .off

        return [
            Self.heading("Slack Guard"),
            Self.note("Whenever Slack comes to the front, or someone starts typing in Slack after 30 s with no input, the camera looks for a moment. If the face is not yours, the Mac locks instantly. The rest of the time the camera stays off."),
            Self.stack([slackModeLabel, useSlackGuardButton], spacing: 6),
            Self.separator(),
            watchWhileOpenCheckbox,
            Self.indented(Self.note("⚠️ Without this: if you leave with Slack already open and someone just reads it without typing, the Mac does NOT lock. With this on, while Slack is in front the camera stays on (2 checks per second): it locks if someone else's face is seen, or if nobody is in front of the Mac for 8 s. The camera turns off as soon as you switch to another app.", width: Self.textWidth - 20)),
            Self.separator(),
            Self.heading("Your face"),
            faceStatusLabel,
            faceButtons,
            testResultLabel,
            Self.note("How to: 1) Click Register / Update My Face…  2) In Step 1 click Start and slowly turn your head a little left and right until the bar fills  3) Come back here and click Test Now: it should say \"It's you ✅\". Ask a colleague to click Test Now: it should say \"Not you ❌\". Only a face fingerprint (numbers) is stored on this Mac, never a photo."),
            Self.separator(),
            Self.row("Strictness", strictnessPopup),
            Self.note("Locks when a different face is seen, or when no face is seen within about 4 s. Never locks when it is too dark or the camera is covered. Works with the Slack desktop app, not Slack in a browser. If it locks you by mistake, choose Relaxed or register again in different lighting."),
        ]
    }

    private func makeModesViews() -> [NSView] {
        var views: [NSView] = [
            Self.heading("Mode"),
            Self.note("Slack Guard only protects Slack. Auto Lock modes lock the Mac by themselves when you leave your seat; lower power means the camera is used less, so locking takes a little longer."),
        ]
        for kind in ProfileKind.allCases {
            if let groupHeading = kind.groupHeading {
                let groupLabel = NSTextField(labelWithString: groupHeading)
                groupLabel.font = .systemFont(ofSize: 13, weight: .bold)
                groupLabel.textColor = .controlAccentColor
                views.append(groupLabel)
            }
            let button = NSButton(radioButtonWithTitle: kind.title, target: self, action: #selector(selectMode(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
            button.font = .systemFont(ofSize: 13, weight: .semibold)
            modeButtons[kind] = button
            let explanation = Self.note("\(kind.powerUse) · \(kind.explanation)", width: Self.textWidth - 20)
            views.append(Self.stack([button, Self.indented(explanation)], spacing: 2))
        }
        currentModeLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        currentModeLabel.textColor = .controlAccentColor
        views.append(currentModeLabel)
        views.append(Self.separator())

        let inputOnlyPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for seconds in inputOnlyChoices {
            inputOnlyPopup.addItem(withTitle: "\(Int(seconds / 60)) min without input")
        }
        inputOnlyPopup.selectItem(at: inputOnlyChoices.firstIndex(of: settings.inputOnlyLockAfter) ?? 1)
        inputOnlyPopup.target = self
        inputOnlyPopup.action = #selector(selectInputOnlyLockAfter(_:))
        views.append(Self.row("Keyboard Only locks after", inputOnlyPopup))

        let absencePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for choice in absenceWindowChoices {
            absencePopup.addItem(withTitle: choice.title)
        }
        absencePopup.selectItem(at: absenceWindowChoices.firstIndex { choice in choice.seconds == settings.windowOverride } ?? 0)
        absencePopup.target = self
        absencePopup.action = #selector(selectAbsenceWindow(_:))
        views.append(Self.row("Absence window (camera modes)", absencePopup))
        views.append(Self.note("How long your face must be missing before the countdown starts. Raise it if it locks while you are still there."))
        return views
    }

    private func makeScheduleViews() -> [NSView] {
        alwaysActiveButton.target = self
        alwaysActiveButton.action = #selector(scheduleControlChanged)
        timeWindowButton.target = self
        timeWindowButton.action = #selector(scheduleControlChanged)
        for picker in [startPicker, endPicker] {
            picker.datePickerElements = .hourMinute
            picker.datePickerStyle = .textFieldAndStepper
            picker.target = self
            picker.action = #selector(scheduleControlChanged)
        }
        loadSchedulePickers(settings.schedule)
        scheduleStatusLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        scheduleStatusLabel.textColor = .controlAccentColor

        let timeRow = NSStackView(views: [NSTextField(labelWithString: "From"), startPicker, NSTextField(labelWithString: "to"), endPicker])
        timeRow.spacing = 8
        let resetButton = NSButton(title: "Reset to 10:00 AM – 7:00 PM", target: self, action: #selector(resetSchedule))
        return [
            Self.heading("When should Safe Lock be on?"),
            alwaysActiveButton,
            timeWindowButton,
            Self.indented(timeRow),
            Self.note("Outside these hours Safe Lock sleeps: camera off, no auto-lock, no CPU use. Overnight hours work too, for example 10:00 PM to 6:00 AM. Clicking Resume in the menu bar starts it early, until the next start or end time."),
            scheduleStatusLabel,
            resetButton,
        ]
    }

    private func makeCameraViews() -> [NSView] {
        let cameraPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        cameraPopup.addItem(withTitle: "Automatic (built-in preferred)")
        cameraPopup.lastItem?.representedObject = nil
        for camera in CameraService.availableCameras() {
            cameraPopup.addItem(withTitle: camera.isContinuity ? "\(camera.name) (Continuity)" : camera.name)
            cameraPopup.lastItem?.representedObject = camera.uniqueID
            if camera.uniqueID == settings.pinnedCameraID {
                cameraPopup.select(cameraPopup.lastItem)
            }
        }
        cameraPopup.target = self
        cameraPopup.action = #selector(selectCamera(_:))

        let bodyCheckbox = NSButton(checkboxWithTitle: "Body without face counts as present", target: self, action: #selector(toggleBodyCountsAsPresent(_:)))
        bodyCheckbox.state = settings.bodyCountsAsPresent ? .on : .off

        let calibrateButton = NSButton(title: "Set Up Camera & Face…", target: self, action: #selector(calibrate))
        return [
            Self.heading("Camera"),
            Self.row("Use camera", cameraPopup),
            Self.separator(),
            bodyCheckbox,
            Self.indented(Self.note("Off by default: only a face counts, so standing up next to the desk locks. Turn on if you often look down at your phone for long.", width: Self.textWidth - 20)),
            Self.separator(),
            calibrateButton,
            Self.note("Shows what the camera sees, registers your face for Slack Guard and saves your seat positions. \(Self.positionsSummary(settings.calibration)) Add more after moving desks or changing the lid angle."),
        ]
    }

    private func makeGeneralViews() -> [NSView] {
        let launchCheckbox = NSButton(checkboxWithTitle: "Launch at login", target: self, action: #selector(toggleLaunchAtLogin(_:)))
        launchCheckbox.state = LaunchAtLogin.isEnabled ? .on : .off
        let statusTextCheckbox = NSButton(checkboxWithTitle: "Show status text in the menu bar", target: self, action: #selector(toggleStatusText(_:)))
        statusTextCheckbox.state = settings.showStatusText ? .on : .off
        let bannerCheckbox = NSButton(checkboxWithTitle: "Show welcome banner at launch", target: self, action: #selector(toggleWelcomeBanner(_:)))
        bannerCheckbox.state = settings.showWelcomeBanner ? .on : .off
        let showBannerButton = NSButton(title: "Show Welcome Banner Now", target: self, action: #selector(showBannerNow))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return [
            Self.heading("General"),
            launchCheckbox,
            statusTextCheckbox,
            bannerCheckbox,
            showBannerButton,
            Self.separator(),
            NSButton(title: "Check for Updates…", target: self, action: #selector(checkUpdatesNow)),
            Self.note("Safe Lock checks for a new version every time it opens (it downloads a small update.json from github.com/Vjex/SeatLock). Required updates must be installed; optional ones can be skipped."),
            Self.separator(),
            Self.note("Safe Lock \(version) · Everything runs on this Mac. No frames are saved or sent anywhere."),
        ]
    }

    private func refreshDynamicValues() {
        if settings.profileKind == .slackGuard {
            slackModeLabel.stringValue = "✅ Slack Guard is on (current mode)"
            slackModeLabel.textColor = .systemGreen
            useSlackGuardButton.isHidden = true
        } else {
            slackModeLabel.stringValue = "Slack Guard is off. Current mode: \(settings.profileKind.title)"
            slackModeLabel.textColor = .secondaryLabelColor
            useSlackGuardButton.isHidden = false
        }
        let faceIdentity = coordinator.faceIdentity
        if faceIdentity.isEnrolled {
            faceStatusLabel.stringValue = "✅ Registered (\(faceIdentity.sampleCount) samples)"
            faceStatusLabel.textColor = .systemGreen
        } else {
            faceStatusLabel.stringValue = "⚠️ Not registered yet. Slack Guard cannot work until you do this."
            faceStatusLabel.textColor = .systemOrange
        }
        testButton.isEnabled = faceIdentity.isEnrolled
        watchWhileOpenCheckbox.state = settings.slackGuardWatchWhileOpen ? .on : .off
        forgetFaceButton.isEnabled = faceIdentity.sampleCount > 0
        for (kind, button) in modeButtons {
            button.state = settings.profileKind == kind ? .on : .off
        }
        currentModeLabel.stringValue = "Right now: \(coordinator.resolvedProfile.title) · \(coordinator.powerMonitor.snapshot.summary)"

        let schedule = settings.schedule
        alwaysActiveButton.state = schedule.isAlwaysActive ? .on : .off
        timeWindowButton.state = schedule.isAlwaysActive ? .off : .on
        startPicker.isEnabled = !schedule.isAlwaysActive
        endPicker.isEnabled = !schedule.isAlwaysActive
        if schedule.isAlwaysActive {
            scheduleStatusLabel.stringValue = "Right now: on, all the time"
        } else if schedule.isActive(at: Date()) {
            scheduleStatusLabel.stringValue = "Right now: on · sleeps at \(schedule.endText)"
        } else {
            scheduleStatusLabel.stringValue = "Right now: sleeping · wakes at \(schedule.startText)"
        }
    }

    private func loadSchedulePickers(_ schedule: ActiveSchedule) {
        startPicker.dateValue = Self.date(forMinute: schedule.startMinute)
        endPicker.dateValue = Self.date(forMinute: schedule.endMinute)
    }

    @objc private func selectMode(_ sender: NSButton) {
        guard let rawValue = sender.identifier?.rawValue, let kind = ProfileKind(rawValue: rawValue) else { return }
        coordinator.selectProfile(kind)
        refreshDynamicValues()
        refreshStatusItem()
    }

    @objc private func useSlackGuard() {
        coordinator.selectProfile(.slackGuard)
        refreshDynamicValues()
        refreshStatusItem()
    }

    @objc private func testIdentity() {
        testButton.isEnabled = false
        testResultLabel.stringValue = "Looking… sit normally and look at the screen"
        testResultLabel.textColor = .secondaryLabelColor
        coordinator.testIdentity { [weak self] outcome in
            guard let self else { return }
            self.testButton.isEnabled = true
            self.testResultLabel.stringValue = "Result: \(outcome.summary)"
            switch outcome {
            case .verified: self.testResultLabel.textColor = .systemGreen
            case .stranger, .noFace: self.testResultLabel.textColor = .systemRed
            default: self.testResultLabel.textColor = .systemOrange
            }
        }
    }

    @objc private func toggleWatchWhileOpen(_ sender: NSButton) {
        coordinator.selectSlackGuardWatchWhileOpen(sender.state == .on)
    }

    @objc private func forgetFace() {
        let alert = NSAlert()
        alert.messageText = "Forget your face?"
        alert.informativeText = "Slack Guard will stop working until you register again."
        alert.addButton(withTitle: "Forget")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        coordinator.forgetOwnerFace()
        testResultLabel.stringValue = ""
        refreshDynamicValues()
    }

    @objc private func selectStrictness(_ sender: NSPopUpButton) {
        coordinator.selectSlackGuardStrictness(SlackGuardStrictness.allCases[sender.indexOfSelectedItem])
    }

    @objc private func selectInputOnlyLockAfter(_ sender: NSPopUpButton) {
        coordinator.selectInputOnlyLockAfter(inputOnlyChoices[sender.indexOfSelectedItem])
    }

    @objc private func selectAbsenceWindow(_ sender: NSPopUpButton) {
        coordinator.selectWindowOverride(absenceWindowChoices[sender.indexOfSelectedItem].seconds)
    }

    @objc private func scheduleControlChanged(_ sender: Any) {
        let isAlwaysActive = (sender as? NSButton) === alwaysActiveButton
        coordinator.selectSchedule(ActiveSchedule(
            isAlwaysActive: isAlwaysActive,
            startMinute: Self.minute(of: startPicker.dateValue),
            endMinute: Self.minute(of: endPicker.dateValue)))
        refreshDynamicValues()
        refreshStatusItem()
    }

    @objc private func resetSchedule() {
        loadSchedulePickers(.officeHours)
        coordinator.selectSchedule(.officeHours)
        refreshDynamicValues()
        refreshStatusItem()
    }

    @objc private func selectCamera(_ sender: NSPopUpButton) {
        coordinator.selectCamera(uniqueID: sender.selectedItem?.representedObject as? String)
    }

    @objc private func toggleBodyCountsAsPresent(_ sender: NSButton) {
        if settings.bodyCountsAsPresent != (sender.state == .on) {
            coordinator.toggleBodyCountsAsPresent()
        }
    }

    @objc private func calibrate() {
        openCalibration()
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSButton) {
        LaunchAtLogin.setEnabled(sender.state == .on, eventLog: eventLog)
        sender.state = LaunchAtLogin.isEnabled ? .on : .off
    }

    @objc private func toggleStatusText(_ sender: NSButton) {
        settings.showStatusText = sender.state == .on
        refreshStatusItem()
    }

    @objc private func toggleWelcomeBanner(_ sender: NSButton) {
        settings.showWelcomeBanner = sender.state == .on
    }

    @objc private func checkUpdatesNow() {
        checkForUpdates()
    }

    @objc private func showBannerNow() {
        showWelcomeBanner()
    }

    private static func positionsSummary(_ calibration: Calibration) -> String {
        let positions = calibration.positions ?? []
        guard !positions.isEmpty else {
            return calibration.calibratedAt == nil ? "No seat positions saved yet." : "An older single-position calibration is in use."
        }
        let standingCount = positions.filter { position in position.isStanding }.count
        let seatedCount = positions.count - standingCount
        return "Saved: \(seatedCount) seated" + (standingCount > 0 ? ", \(standingCount) standing." : ".")
    }

    private static func tabItem(title: String, symbol: String, stack: NSStackView, height: CGFloat) -> NSTabViewItem {
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -28),
            container.widthAnchor.constraint(equalToConstant: contentWidth),
            container.heightAnchor.constraint(equalToConstant: height),
        ])
        let viewController = NSViewController()
        viewController.view = container
        viewController.preferredContentSize = NSSize(width: contentWidth, height: height)
        viewController.title = title
        let item = NSTabViewItem(viewController: viewController)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }

    private static func stack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private static func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 15, weight: .bold)
        return label
    }

    private static func note(_ text: String, width: CGFloat = textWidth) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.isSelectable = false
        label.preferredMaxLayoutWidth = width
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: width).isActive = true
        return label
    }

    private static func indented(_ view: NSView) -> NSView {
        let wrapper = NSStackView(views: [view])
        wrapper.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
        return wrapper
    }

    private static func row(_ title: String, _ control: NSView) -> NSView {
        let label = NSTextField(labelWithString: title + ":")
        let row = NSStackView(views: [label, control])
        row.spacing = 8
        return row
    }

    private static func separator() -> NSView {
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.widthAnchor.constraint(equalToConstant: textWidth).isActive = true
        return separator
    }

    private static func date(forMinute minuteOfDay: Int) -> Date {
        Calendar.current.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: Date()) ?? Date()
    }

    private static func minute(of date: Date) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }
}
