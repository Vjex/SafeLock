import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Settings()
    private let eventLog = EventLog()
    private var coordinator: PresenceCoordinator!
    private var statusItemController: StatusItemController!
    private var calibrationWindowController: CalibrationWindowController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator = PresenceCoordinator(settings: settings, eventLog: eventLog)
        calibrationWindowController = CalibrationWindowController(coordinator: coordinator)
        statusItemController = StatusItemController(
            coordinator: coordinator, settings: settings, eventLog: eventLog,
            openCalibration: { [weak self] in self?.calibrationWindowController.open() })
        coordinator.onStateChanged = { [weak self] in self?.statusItemController.refresh() }
        coordinator.start()
        warnIfScreenLockIsDelayed()
        if !settings.hasCompletedFirstRun {
            calibrationWindowController.open()
        }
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
                alert.informativeText = "SeatLock's fallback (display sleep) only locks the Mac if System Settings → Lock Screen → \"Require password after screen saver begins or display is turned off\" is set to Immediately."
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
