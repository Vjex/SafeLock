import AppKit
import AVFoundation

final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let coordinator: PresenceCoordinator
    private let eventLog: EventLog
    private let settings: Settings
    private let openCalibration: () -> Void

    private let windowChoices: [(title: String, seconds: TimeInterval?)] = [
        ("Profile default (2 s)", nil), ("1.5 s (fastest)", 1.5), ("4 s", 4), ("8 s (most forgiving)", 8),
    ]
    private let pauseChoices: [(title: String, seconds: TimeInterval?)] = [
        ("15 minutes", 15 * 60), ("1 hour", 60 * 60), ("Until next unlock", nil),
    ]

    init(coordinator: PresenceCoordinator, settings: Settings, eventLog: EventLog, openCalibration: @escaping () -> Void) {
        self.coordinator = coordinator
        self.settings = settings
        self.eventLog = eventLog
        self.openCalibration = openCalibration
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        menu.delegate = self
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = NSFont.menuBarFont(ofSize: 0)
        }
        refresh()
    }

    func refresh() {
        guard let button = statusItem.button else { return }
        let (symbol, tooltip, label) = iconDescription()
        if button.image?.accessibilityDescription != tooltip {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
            image?.isTemplate = true
            button.image = image
            button.toolTip = "SeatLock — \(tooltip)"
        }
        let title = settings.showStatusText ? label : ""
        if button.title != title {
            button.title = title
        }
    }

    private func iconDescription() -> (String, String, String) {
        let now = Clock.now()
        switch coordinator.phase {
        case .idle:
            return ("eye", "Idle", "Idle")
        case let .cooldown(until):
            return ("hourglass", "Cooldown after unlock", "Ready in \(Self.seconds(until - now))")
        case .watching:
            return coordinator.cameraRunning
                ? ("eye.fill", "Watching (camera on)", "Watching")
                : ("eye", "Monitoring via keyboard/mouse (camera off)", "Typing")
        case let .countdown(until):
            return ("lock.open.fill", "Locking soon", "Locking in \(Self.seconds(until - now))")
        case .locking:
            return ("lock.fill", "Locking", "Locking…")
        case let .paused(until):
            if let until {
                return ("pause.circle", "Paused", "Paused \(Self.duration(until - now))")
            }
            return ("pause.circle", "Paused", "Paused")
        case let .degraded(reason):
            return ("exclamationmark.triangle", reason.userDescription, Self.shortLabel(for: reason))
        }
    }

    private static func seconds(_ interval: TimeInterval) -> String {
        "\(max(0, Int(interval.rounded(.up))))s"
    }

    private static func duration(_ interval: TimeInterval) -> String {
        let remaining = max(0, Int(interval.rounded(.up)))
        if remaining >= 3600 { return "\(remaining / 3600)h \((remaining % 3600) / 60)m" }
        if remaining >= 60 { return "\(remaining / 60)m" }
        return "\(remaining)s"
    }

    private static func shortLabel(for reason: DegradedReason) -> String {
        switch reason {
        case .noCamera: return "No camera"
        case .permissionDenied: return "No camera access"
        case .sessionFailed: return "Camera error"
        case .stalled: return "Camera stalled"
        case .dark: return "Too dark"
        case .blocked: return "Camera covered"
        case .thermal: return "Too hot"
        }
    }

    @objc private func handleClick() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else if event.modifierFlags.contains(.option) {
            NSApp.terminate(nil)
        } else {
            coordinator.togglePause()
            refresh()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let (_, tooltip, _) = iconDescription()
        let power = coordinator.powerMonitor.snapshot
        menu.addItem(disabled("\(tooltip) · \(coordinator.resolvedProfile.title) · \(power.summary)"))
        menu.addItem(.separator())

        menu.addItem(action(coordinator.isPaused ? "Resume" : "Pause", #selector(togglePause)))
        let pauseMenu = NSMenu()
        for (index, choice) in pauseChoices.enumerated() {
            let item = action(choice.title, #selector(pauseFor(_:)))
            item.tag = index
            pauseMenu.addItem(item)
        }
        menu.addItem(submenu("Pause for", pauseMenu))
        menu.addItem(action("Lock Now", #selector(lockNow)))
        menu.addItem(.separator())

        menu.addItem(action("Calibrate Camera…", #selector(calibrate)))
        menu.addItem(submenu("Camera", cameraMenu()))
        menu.addItem(submenu("Profile", profileMenu()))
        menu.addItem(submenu("Absence Window", windowMenu()))
        let bodyItem = action("Body Without Face Counts as Present", #selector(toggleBodyCountsAsPresent))
        bodyItem.state = settings.bodyCountsAsPresent ? .on : .off
        menu.addItem(bodyItem)
        menu.addItem(submenu("Pause While Frontmost", pauseAppsMenu()))
        menu.addItem(submenu("Recent Events", eventsMenu()))
        menu.addItem(.separator())

        let statusTextItem = action("Show Status Text in Menu Bar", #selector(toggleStatusText))
        statusTextItem.state = settings.showStatusText ? .on : .off
        menu.addItem(statusTextItem)
        let launchItem = action("Launch at Login", #selector(toggleLaunchAtLogin))
        launchItem.state = LaunchAtLogin.isEnabled ? .on : .off
        menu.addItem(launchItem)
        if CameraService.authorizationStatus == .denied || CameraService.authorizationStatus == .restricted {
            menu.addItem(action("Open Camera Privacy Settings…", #selector(openPrivacySettings)))
        }
        menu.addItem(action("Quit SeatLock", #selector(quit)))
    }

    private func cameraMenu() -> NSMenu {
        let submenu = NSMenu()
        let automatic = action("Automatic (built-in preferred)", #selector(selectCamera(_:)))
        automatic.representedObject = nil
        automatic.state = settings.pinnedCameraID == nil ? .on : .off
        submenu.addItem(automatic)
        for camera in CameraService.availableCameras() {
            let item = action(camera.isContinuity ? "\(camera.name) (Continuity)" : camera.name, #selector(selectCamera(_:)))
            item.representedObject = camera.uniqueID
            item.state = settings.pinnedCameraID == camera.uniqueID ? .on : .off
            submenu.addItem(item)
        }
        return submenu
    }

    private func profileMenu() -> NSMenu {
        let submenu = NSMenu()
        for kind in ProfileKind.allCases {
            let item = action(kind.title, #selector(selectProfile(_:)))
            item.representedObject = kind.rawValue
            item.state = settings.profileKind == kind ? .on : .off
            submenu.addItem(item)
        }
        return submenu
    }

    private func windowMenu() -> NSMenu {
        let submenu = NSMenu()
        for (index, choice) in windowChoices.enumerated() {
            let item = action(choice.title, #selector(selectWindow(_:)))
            item.tag = index
            item.state = settings.windowOverride == choice.seconds ? .on : .off
            submenu.addItem(item)
        }
        return submenu
    }

    private func pauseAppsMenu() -> NSMenu {
        let submenu = NSMenu()
        if let frontmost = coordinator.lastFrontmostApplication, let bundleID = frontmost.bundleIdentifier {
            let name = frontmost.localizedName ?? bundleID
            let item = action(settings.pauseBundleIDs.contains(bundleID) ? "Remove \(name)" : "Add \(name)", #selector(togglePauseApp(_:)))
            item.representedObject = bundleID
            submenu.addItem(item)
            submenu.addItem(.separator())
        }
        if settings.pauseBundleIDs.isEmpty {
            submenu.addItem(disabled("No apps added"))
        }
        for bundleID in settings.pauseBundleIDs {
            let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                .flatMap { url in Bundle(url: url)?.localizedInfoDictionary?["CFBundleName"] as? String ?? url.deletingPathExtension().lastPathComponent }
                ?? bundleID
            let item = action(name, #selector(togglePauseApp(_:)))
            item.representedObject = bundleID
            item.state = .on
            submenu.addItem(item)
        }
        return submenu
    }

    private func eventsMenu() -> NSMenu {
        let submenu = NSMenu()
        let entries = eventLog.entries.suffix(20).reversed()
        if entries.isEmpty {
            submenu.addItem(disabled("Nothing yet"))
        }
        for entry in entries {
            submenu.addItem(disabled(eventLog.formatted(entry)))
        }
        return submenu
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func submenu(_ title: String, _ submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    @objc private func togglePause() {
        coordinator.togglePause()
        refresh()
    }

    @objc private func pauseFor(_ sender: NSMenuItem) {
        coordinator.pause(for: pauseChoices[sender.tag].seconds)
        refresh()
    }

    @objc private func lockNow() {
        coordinator.lockNow()
    }

    @objc private func calibrate() {
        openCalibration()
    }

    @objc private func selectCamera(_ sender: NSMenuItem) {
        coordinator.selectCamera(uniqueID: sender.representedObject as? String)
    }

    @objc private func selectProfile(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let kind = ProfileKind(rawValue: raw) else { return }
        coordinator.selectProfile(kind)
    }

    @objc private func selectWindow(_ sender: NSMenuItem) {
        coordinator.selectWindowOverride(windowChoices[sender.tag].seconds)
    }

    @objc private func toggleBodyCountsAsPresent() {
        coordinator.toggleBodyCountsAsPresent()
    }

    @objc private func togglePauseApp(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String else { return }
        coordinator.togglePauseApplication(bundleID: bundleID)
    }

    @objc private func toggleStatusText() {
        settings.showStatusText.toggle()
        refresh()
    }

    @objc private func toggleLaunchAtLogin() {
        LaunchAtLogin.setEnabled(!LaunchAtLogin.isEnabled, eventLog: eventLog)
    }

    @objc private func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
