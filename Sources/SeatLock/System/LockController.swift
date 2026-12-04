import AppKit
import CoreGraphics

final class LockController {
    private typealias LockScreenFunction = @convention(c) () -> Int32

    private struct Strategy {
        let name: String
        let run: () -> Bool
    }

    private let eventLog: EventLog
    private let verificationDelay: TimeInterval = 2.5
    private lazy var strategies: [Strategy] = [
        Strategy(name: "SACLockScreenImmediate", run: { [weak self] in self?.lockViaLoginFramework() ?? false }),
        Strategy(name: "pmset displaysleepnow", run: { Self.runProcess("/usr/bin/pmset", ["displaysleepnow"]) }),
        Strategy(name: "ScreenSaverEngine", run: { Self.runProcess("/usr/bin/open", ["-a", "ScreenSaverEngine"]) }),
    ]

    init(eventLog: EventLog) {
        self.eventLog = eventLog
    }

    static var isScreenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    static var screenLockIsImmediate: Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/sysadminctl")
        process.arguments = ["-screenLock", "status"]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return true }
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return output.lowercased().contains("immediate")
    }

    func lock(completion: @escaping (Bool) -> Void) {
        attempt(index: 0, completion: completion)
    }

    private func attempt(index: Int, completion: @escaping (Bool) -> Void) {
        guard index < strategies.count else {
            eventLog.record("All lock strategies failed")
            completion(false)
            return
        }
        let strategy = strategies[index]
        let started = strategy.run()
        eventLog.record("Lock via \(strategy.name): \(started ? "issued" : "unavailable")")
        guard started else {
            attempt(index: index + 1, completion: completion)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + verificationDelay) { [weak self] in
            guard let self else { return }
            if Self.isScreenLocked {
                completion(true)
            } else {
                self.eventLog.record("Lock via \(strategy.name) not confirmed")
                self.attempt(index: index + 1, completion: completion)
            }
        }
    }

    private func lockViaLoginFramework() -> Bool {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else {
            return false
        }
        let lockScreen = unsafeBitCast(symbol, to: LockScreenFunction.self)
        return lockScreen() == 0
    }

    private static func runProcess(_ path: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = nil
        process.standardError = nil
        do {
            try process.run()
            return true
        } catch {
            return false
        }
    }
}
