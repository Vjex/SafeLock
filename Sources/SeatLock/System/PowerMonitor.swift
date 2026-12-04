import Foundation
import IOKit.ps

struct PowerSnapshot: Equatable {
    var onACPower: Bool
    var batteryPercent: Int?
    var lowPowerMode: Bool
    var thermalState: ProcessInfo.ThermalState

    var summary: String {
        var parts = [onACPower ? "AC" : "Battery"]
        if let batteryPercent { parts.append("\(batteryPercent) %") }
        if lowPowerMode { parts.append("Low Power Mode") }
        switch thermalState {
        case .nominal: break
        case .fair: parts.append("thermal fair")
        case .serious: parts.append("thermal serious")
        case .critical: parts.append("thermal critical")
        @unknown default: break
        }
        return parts.joined(separator: ", ")
    }
}

final class PowerMonitor {
    var onChange: ((PowerSnapshot) -> Void)?
    private(set) var snapshot: PowerSnapshot
    private var runLoopSource: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []

    init() {
        snapshot = Self.readSnapshot()
    }

    func start() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            monitor.refresh()
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() })
        observers.append(center.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() })
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }
        runLoopSource = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    private func refresh() {
        let updated = Self.readSnapshot()
        guard updated != snapshot else { return }
        snapshot = updated
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onChange?(self.snapshot)
        }
    }

    private static func readSnapshot() -> PowerSnapshot {
        var onACPower = true
        var batteryPercent: Int?
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            if let providing = IOPSGetProvidingPowerSourceType(info)?.takeRetainedValue() as String? {
                onACPower = providing == kIOPSACPowerValue
            }
            if let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
                for source in sources {
                    guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                          description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                    batteryPercent = description[kIOPSCurrentCapacityKey] as? Int
                }
            }
        }
        return PowerSnapshot(
            onACPower: onACPower,
            batteryPercent: batteryPercent,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState)
    }
}
