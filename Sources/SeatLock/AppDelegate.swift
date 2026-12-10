import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Settings()
    private let eventLog = EventLog()
    private var coordinator: PresenceCoordinator!
    private var statusItemController: StatusItemController!
    private var calibrationWindowController: CalibrationWindowController!
    private var welcomeBannerController: WelcomeBannerController!
    private var settingsWindowController: SettingsWindowController!
    private var updateWindowController: UpdateWindowController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator = PresenceCoordinator(settings: settings, eventLog: eventLog)
        calibrationWindowController = CalibrationWindowController(coordinator: coordinator)
        updateWindowController = UpdateWindowController(settings: settings, eventLog: eventLog)
        welcomeBannerController = WelcomeBannerController(
            settings: settings,
            isFaceRegistered: { [weak self] in self?.coordinator.faceIdentity.isEnrolled ?? false },
            openSettings: { [weak self] in self?.settingsWindowController.open() },
            useSlackGuard: { [weak self] in
                self?.coordinator.selectProfile(.slackGuard)
                self?.statusItemController.refresh()
            })
        settingsWindowController = SettingsWindowController(
            coordinator: coordinator, settings: settings, eventLog: eventLog,
            openCalibration: { [weak self] in self?.calibrationWindowController.open() },
            showWelcomeBanner: { [weak self] in self?.welcomeBannerController.show() },
            refreshStatusItem: { [weak self] in self?.statusItemController.refresh() },
            checkForUpdates: { [weak self] in self?.updateWindowController.checkManually() })
        statusItemController = StatusItemController(
            coordinator: coordinator, settings: settings, eventLog: eventLog,
            openCalibration: { [weak self] in self?.calibrationWindowController.open() },
            openSettings: { [weak self] in self?.settingsWindowController.open() },
            checkForUpdates: { [weak self] in self?.updateWindowController.checkManually() })
        coordinator.onStateChanged = { [weak self] in self?.statusItemController.refresh() }
        coordinator.start()
        LaunchAtLogin.enableByDefaultOnce(settings: settings, eventLog: eventLog)
        updateWindowController.checkAutomatically()
        welcomeBannerController.showIfEnabled { [weak self] in
            guard let self else { return }
            warnIfScreenLockIsDelayed()
            if !settings.hasCompletedFirstRun {
                calibrationWindowController.open()
            }
            updateWindowController.markStartupFlowFinished()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        updateWindowController.checkAutomatically()
        if settings.showWelcomeBanner {
            welcomeBannerController.show()
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }

    private func warnIfScreenLockIsDelayed() {
        DispatchQueue.global(qos: .utility).async { [eventLog] in
            guard !LockController.screenLockIsImmediate else { return }
            eventLog.record("Warning: 'Require password after screen saver or display off' is not Immediately")
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = "Screen lock is not immediate"
                alert.informativeText = "Safe Lock's fallback (display sleep) only locks the Mac if System Settings → Lock Screen → \"Require password after screen saver begins or display is turned off\" is set to Immediately."
                alert.addButton(withTitle: "Open Lock Screen Settings")
                alert.addButton(withTitle: "Later")
                if alert.runModal() == .alertFirstButtonReturn,
                   let url = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}
