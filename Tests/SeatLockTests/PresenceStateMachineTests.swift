import XCTest
@testable import SeatLock

final class PresenceStateMachineTests: XCTestCase {
    private func makeConfiguration(alwaysOn: Bool = true) -> PresenceConfiguration {
        PresenceConfiguration(
            framesPerSecond: 3, inputGate: 3, window: 2.5, absentRatio: 0.9, countdown: 2,
            cooldown: 15, cameraAlwaysOn: alwaysOn, cameraOffAfterContinuousInput: 30, inputContinuityGap: 2)
    }

    private func makeWatchingMachine(alwaysOn: Bool = true) -> PresenceStateMachine {
        var machine = PresenceStateMachine(configuration: makeConfiguration(alwaysOn: alwaysOn))
        _ = machine.handle(.screenUnlocked(now: 0))
        _ = machine.handle(.tick(now: 15, idleSeconds: 10))
        XCTAssertEqual(machine.phase, .watching)
        return machine
    }

    private func feedAbsentFrames(_ machine: inout PresenceStateMachine, from start: TimeInterval, seconds: TimeInterval) -> [PresenceEffect] {
        var effects: [PresenceEffect] = []
        var time = start
        while time <= start + seconds {
            effects += machine.handle(.frame(present: false, now: time))
            time += 1.0 / 3.0
        }
        return effects
    }

    func testUnlockEntersCooldownThenWatching() {
        var machine = PresenceStateMachine(configuration: makeConfiguration())
        _ = machine.handle(.screenUnlocked(now: 0))
        XCTAssertEqual(machine.phase, .cooldown(until: 15))
        _ = machine.handle(.tick(now: 10, idleSeconds: 10))
        XCTAssertEqual(machine.phase, .cooldown(until: 15))
        let effects = machine.handle(.tick(now: 15, idleSeconds: 10))
        XCTAssertEqual(machine.phase, .watching)
        XCTAssertTrue(effects.contains(.cameraOn))
    }

    func testAbsenceLeadsToCountdownAndLock() {
        var machine = makeWatchingMachine()
        let effects = feedAbsentFrames(&machine, from: 16, seconds: 3)
        XCTAssertTrue(effects.contains(.showCountdown(2)))
        guard case let .countdown(until) = machine.phase else { return XCTFail("expected countdown") }
        let lockEffects = machine.handle(.tick(now: until, idleSeconds: 20))
        XCTAssertEqual(machine.phase, .locking)
        XCTAssertTrue(lockEffects.contains(.lock))
        XCTAssertTrue(lockEffects.contains(.hideCountdown))
    }

    func testSingleMissedFrameDoesNotLock() {
        var machine = makeWatchingMachine()
        var time: TimeInterval = 16
        for index in 0..<12 {
            _ = machine.handle(.frame(present: index != 5, now: time))
            time += 1.0 / 3.0
        }
        XCTAssertEqual(machine.phase, .watching)
    }

    func testInputCancelsCountdown() {
        var machine = makeWatchingMachine()
        _ = feedAbsentFrames(&machine, from: 16, seconds: 3)
        guard case .countdown = machine.phase else { return XCTFail("expected countdown") }
        let effects = machine.handle(.tick(now: 20, idleSeconds: 0.5))
        XCTAssertEqual(machine.phase, .watching)
        XCTAssertTrue(effects.contains(.hideCountdown))
    }

    func testReappearanceCancelsCountdown() {
        var machine = makeWatchingMachine()
        _ = feedAbsentFrames(&machine, from: 16, seconds: 3)
        let effects = machine.handle(.frame(present: true, now: 20))
        XCTAssertEqual(machine.phase, .watching)
        XCTAssertTrue(effects.contains(.hideCountdown))
    }

    func testLockedGoesIdleAndTurnsCameraOff() {
        var machine = makeWatchingMachine()
        let effects = machine.handle(.screenLocked)
        XCTAssertEqual(machine.phase, .idle)
        XCTAssertTrue(effects.contains(.cameraOff))
        XCTAssertFalse(machine.needsTicks)
    }

    func testGatedProfileKeepsCameraOffWhileTyping() {
        var machine = PresenceStateMachine(configuration: makeConfiguration(alwaysOn: false))
        _ = machine.handle(.screenUnlocked(now: 0))
        let effects = machine.handle(.tick(now: 15, idleSeconds: 0.2))
        XCTAssertEqual(machine.phase, .watching)
        XCTAssertFalse(effects.contains(.cameraOn))
        let idleEffects = machine.handle(.tick(now: 20, idleSeconds: 3.5))
        XCTAssertTrue(idleEffects.contains(.cameraOn))
    }

    func testGatedProfileTurnsCameraOffAfterContinuousInput() {
        var machine = PresenceStateMachine(configuration: makeConfiguration(alwaysOn: false))
        _ = machine.handle(.screenUnlocked(now: 0))
        _ = machine.handle(.tick(now: 20, idleSeconds: 5))
        XCTAssertTrue(machine.cameraRequested)
        var effects: [PresenceEffect] = []
        for second in 21...52 {
            effects += machine.handle(.tick(now: TimeInterval(second), idleSeconds: 0.3))
        }
        XCTAssertTrue(effects.contains(.cameraOff))
        XCTAssertFalse(machine.cameraRequested)
    }

    func testInputWhileWatchingCountsAsPresent() {
        var machine = makeWatchingMachine()
        var time: TimeInterval = 16
        for _ in 0..<10 {
            _ = machine.handle(.frame(present: false, now: time))
            _ = machine.handle(.tick(now: time, idleSeconds: 0.1))
            time += 1.0 / 3.0
        }
        XCTAssertEqual(machine.phase, .watching)
    }

    func testPauseStopsCameraAndTicks() {
        var machine = makeWatchingMachine()
        let effects = machine.handle(.pause(until: nil))
        XCTAssertEqual(machine.phase, .paused(until: nil))
        XCTAssertTrue(effects.contains(.cameraOff))
        XCTAssertFalse(machine.needsTicks)
        _ = machine.handle(.resume(now: 30))
        XCTAssertEqual(machine.phase, .cooldown(until: 32))
    }

    func testTimedPauseExpires() {
        var machine = makeWatchingMachine()
        _ = machine.handle(.pause(until: 100))
        XCTAssertTrue(machine.needsTicks)
        _ = machine.handle(.tick(now: 100, idleSeconds: 50))
        XCTAssertEqual(machine.phase, .cooldown(until: 102))
    }

    func testDegradedDarkKeepsCameraOn() {
        var machine = makeWatchingMachine()
        let effects = machine.handle(.cameraFailed(.dark))
        XCTAssertEqual(machine.phase, .degraded(.dark))
        XCTAssertFalse(effects.contains(.cameraOff))
        let noCameraEffects = machine.handle(.cameraFailed(.noCamera))
        XCTAssertTrue(noCameraEffects.contains(.cameraOff))
        _ = machine.handle(.cameraRecovered(now: 40))
        XCTAssertEqual(machine.phase, .cooldown(until: 42))
    }

    func testDarkRecoveryReturnsToWatchingWithoutCameraCycle() {
        var machine = makeWatchingMachine()
        _ = machine.handle(.cameraFailed(.dark))
        let effects = machine.handle(.cameraRecovered(now: 40))
        XCTAssertEqual(machine.phase, .watching)
        XCTAssertFalse(effects.contains(.cameraOff))
        XCTAssertFalse(effects.contains(.cameraOn))
        XCTAssertTrue(machine.cameraRequested)
    }

    func testLockFailureReturnsToCooldown() {
        var machine = makeWatchingMachine()
        _ = feedAbsentFrames(&machine, from: 16, seconds: 3)
        guard case let .countdown(until) = machine.phase else { return XCTFail("expected countdown") }
        _ = machine.handle(.tick(now: until, idleSeconds: 20))
        _ = machine.handle(.lockFailed(now: until + 3))
        XCTAssertEqual(machine.phase, .cooldown(until: until + 18))
    }

    func testConfigurationChangeCancelsCountdown() {
        var machine = makeWatchingMachine()
        _ = feedAbsentFrames(&machine, from: 16, seconds: 3)
        let effects = machine.handle(.configurationChanged(makeConfiguration(alwaysOn: false)))
        XCTAssertTrue(effects.contains(.hideCountdown))
        XCTAssertEqual(machine.phase, .watching)
    }

    func testUnlockWhilePausedStaysPaused() {
        var machine = makeWatchingMachine()
        _ = machine.handle(.pause(until: nil))
        _ = machine.handle(.screenLocked)
        _ = machine.handle(.screenUnlocked(now: 50))
        XCTAssertEqual(machine.phase, .paused(until: nil))
    }
}
