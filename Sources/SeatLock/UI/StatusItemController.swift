import AppKit
import AVFoundation

final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let coordinator: PresenceCoordinator
    private let eventLog: EventLog
    private let settings: Settings
    private let openCalibration: () -> Void
    private let openSettings: () -> Void
    private let checkForUpdates: () -> Void
    private let pauseChoices: [(title: String, seconds: TimeInterval?)] = [
        ("15 minutes", 15 * 60), ("1 hour", 60 * 60), ("Until next unlock", nil),
    ]

    init(coordinator: PresenceCoordinator, settings: Settings, eventLog: EventLog,
         openCalibration: @escaping () -> Void, openSettings: @escaping () -> Void,
         checkForUpdates: @escaping () -> Void) {
        self.coordinator = coordinator
        self.settings = settings
        self.eventLog = eventLog
        self.openCalibration = openCalibration
        self.openSettings = openSettings
        self.checkForUpdates = checkForUpdates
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
            button.toolTip = "Safe Lock — \(tooltip)"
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
        case .watching where coordinator.isWatchingSlackContinuously:
            return ("eye.fill", "Slack Guard: checking continuously while Slack is open", "Guarding Slack")
        case .watching where coordinator.resolvedProfile == .slackGuard:
            return coordinator.faceIdentity.isEnrolled
                ? ("lock.shield", "Slack Guard: checks the face whenever Slack opens", "Slack Guard")
                : ("exclamationmark.triangle", "Slack Guard: register your face in Settings first", "Setup needed")
        case .watching where coordinator.resolvedProfile == .inputOnly:
            return ("keyboard", "Keyboard Only: locks after no input (camera never used)", "Keyboard")
        case .watching:
            return coordinator.cameraRunning
                ? ("eye.fill", "Watching (camera on)", "Watching")
                : ("eye", "Monitoring via keyboard/mouse (camera off)", "Typing")
        case let .countdown(until):
            return ("lock.open.fill", "Locking soon", "Locking in \(Self.seconds(until - now))")
        case .locking:
            return ("lock.fill", "Locking", "Locking…")
        case .paused where coordinator.pausedBySchedule:
            return ("moon.zzz", "Outside active hours (\(settings.schedule.summary))", "Off till \(settings.schedule.startText)")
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
        menu.addItem(disabled("Active hours: \(settings.schedule.summary)"))
        menu.addItem(.separator())

        let resumeTitle = coordinator.pausedBySchedule ? "Start Now (outside active hours)" : "Resume"
        menu.addItem(action(coordinator.isPaused ? resumeTitle : "Pause", #selector(togglePause)))
        let pauseMenu = NSMenu()
        for (index, choice) in pauseChoices.enumerated() {
            let item = action(choice.title, #selector(pauseFor(_:)))
            item.tag = index
            pauseMenu.addItem(item)
        }
        menu.addItem(submenu("Pause for", pauseMenu))
        menu.addItem(action("Lock Now", #selector(lockNow)))
        menu.addItem(.separator())

        menu.addItem(submenu("Mode", profileMenu()))
        menu.addItem(action("Set Up Camera & Face…", #selector(calibrate)))
        menu.addItem(submenu("Pause While Frontmost", pauseAppsMenu()))
        menu.addItem(submenu("Recent Events", eventsMenu()))
        menu.addItem(.separator())

        let settingsItem = action("Settings…", #selector(showSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(action("Check for Updates…", #selector(checkUpdates)))
        if CameraService.authorizationStatus == .denied || CameraService.authorizationStatus == .restricted {
            menu.addItem(action("Open Camera Privacy Settings…", #selector(openPrivacySettings)))
        }
        menu.addItem(action("Quit Safe Lock", #selector(quit)))
    }

    private func profileMenu() -> NSMenu {
        let submenu = NSMenu()
        for kind in ProfileKind.allCases {
            if let groupHeading = kind.groupHeading {
                if submenu.numberOfItems > 0 {
                    submenu.addItem(.separator())
                }
                submenu.addItem(disabled(groupHeading))
            }
            let item = action(kind.title, #selector(selectProfile(_:)))
            item.indentationLevel = 1
            item.representedObject = kind.rawValue
            item.state = settings.profileKind == kind ? .on : .off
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

    @objc private func showSettings() {
        openSettings()
    }

    @objc private func checkUpdates() {
        checkForUpdates()
    }

    @objc private func selectProfile(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let kind = ProfileKind(rawValue: raw) else { return }
        coordinator.selectProfile(kind)
    }

    @objc private func togglePauseApp(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String else { return }
        coordinator.togglePauseApplication(bundleID: bundleID)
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
