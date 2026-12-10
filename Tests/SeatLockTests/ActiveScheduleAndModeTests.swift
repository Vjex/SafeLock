import XCTest
@testable import SeatLock

final class ActiveScheduleAndModeTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(hour: Int, minute: Int = 0, day: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testOfficeHoursAreTheDefaultWindow() {
        let schedule = ActiveSchedule.officeHours
        XCTAssertFalse(schedule.isActive(at: date(hour: 9, minute: 59), calendar: calendar))
        XCTAssertTrue(schedule.isActive(at: date(hour: 10), calendar: calendar))
        XCTAssertTrue(schedule.isActive(at: date(hour: 18, minute: 59), calendar: calendar))
        XCTAssertFalse(schedule.isActive(at: date(hour: 19), calendar: calendar))
    }

    func testOvernightWindowWrapsPastMidnight() {
        let schedule = ActiveSchedule(isAlwaysActive: false, startMinute: 22 * 60, endMinute: 6 * 60)
        XCTAssertTrue(schedule.isActive(at: date(hour: 23), calendar: calendar))
        XCTAssertTrue(schedule.isActive(at: date(hour: 3), calendar: calendar))
        XCTAssertFalse(schedule.isActive(at: date(hour: 12), calendar: calendar))
    }

    func testAlwaysActiveHasNoTransitions() {
        let schedule = ActiveSchedule(isAlwaysActive: true, startMinute: 600, endMinute: 1140)
        XCTAssertTrue(schedule.isActive(at: date(hour: 3), calendar: calendar))
        XCTAssertNil(schedule.nextTransition(after: date(hour: 3), calendar: calendar))
    }

    func testNextTransitionIsTheNearestBoundary() {
        let schedule = ActiveSchedule.officeHours
        XCTAssertEqual(schedule.nextTransition(after: date(hour: 8), calendar: calendar), date(hour: 10))
        XCTAssertEqual(schedule.nextTransition(after: date(hour: 12), calendar: calendar), date(hour: 19))
        XCTAssertEqual(schedule.nextTransition(after: date(hour: 20), calendar: calendar), date(hour: 10, day: 11))
    }

    func testKeyboardOnlyLocksAfterIdleWithoutCamera() {
        let configuration = ResolvedProfile.inputOnly.configuration(windowOverride: nil, inputOnlyLockAfter: 120)
        var machine = PresenceStateMachine(configuration: configuration)
        _ = machine.handle(.screenUnlocked(now: 0))
        let watchingEffects = machine.handle(.tick(now: 15, idleSeconds: 1))
        XCTAssertEqual(machine.phase, .watching)
        XCTAssertFalse(watchingEffects.contains(.cameraOn))
        _ = machine.handle(.tick(now: 100, idleSeconds: 90))
        XCTAssertEqual(machine.phase, .watching)
        let countdownEffects = machine.handle(.tick(now: 130, idleSeconds: 120))
        XCTAssertTrue(countdownEffects.contains(.showCountdown(configuration.countdown)))
        XCTAssertFalse(countdownEffects.contains(.cameraOn))
        let cancelEffects = machine.handle(.tick(now: 132, idleSeconds: 0.5))
        XCTAssertEqual(machine.phase, .watching)
        XCTAssertTrue(cancelEffects.contains(.hideCountdown))
    }

    func testSlackGuardNeverLocksOnAbsenceAndKeepsCameraOff() {
        let configuration = ResolvedProfile.slackGuard.configuration(windowOverride: 4, inputOnlyLockAfter: 120)
        var machine = PresenceStateMachine(configuration: configuration)
        _ = machine.handle(.screenUnlocked(now: 0))
        var allEffects: [PresenceEffect] = []
        for second in stride(from: 15.0, through: 3600, by: 60) {
            allEffects += machine.handle(.tick(now: second, idleSeconds: second))
        }
        XCTAssertEqual(machine.phase, .watching)
        XCTAssertFalse(allEffects.contains(.cameraOn))
        XCTAssertFalse(allEffects.contains(.lock))
    }

    func testAutoDropsToUltraSaverOnVeryLowBattery() {
        let power = PowerSnapshot(onACPower: false, batteryPercent: 8, lowPowerMode: false, thermalState: .nominal)
        XCTAssertEqual(ResolvedProfile.resolve(kind: .auto, power: power), .ultraSaver)
    }
}

final class CalibrationPositionTests: XCTestCase {
    func testMultipleSeatedPositionsWidenRegionAndUseSmallestFace() {
        let normal = SavedPosition(isStanding: false,
                                   faceBoxes: [CGRect(x: 0.40, y: 0.40, width: 0.20, height: 0.30)],
                                   bodyBoxes: [])!
        let leaningBack = SavedPosition(isStanding: false,
                                        faceBoxes: [CGRect(x: 0.45, y: 0.50, width: 0.12, height: 0.18)],
                                        bodyBoxes: [])!
        let calibration = Calibration.build(from: [normal, leaningBack])
        XCTAssertEqual(calibration.minimumFaceHeight, 0.18 * 0.55, accuracy: 0.0001)
        XCTAssertTrue(calibration.regionOfInterest.contains(normal.bounds))
        XCTAssertTrue(calibration.regionOfInterest.contains(leaningBack.bounds))
        XCTAssertEqual(calibration.positions?.count, 2)
    }

    func testNoPositionsMeansDefaultCalibration() {
        XCTAssertEqual(Calibration.build(from: []), .default)
        XCTAssertNil(SavedPosition(isStanding: false, faceBoxes: [], bodyBoxes: []))
    }

    func testCalibrationSavedBeforePositionsExistedStillDecodes() throws {
        let legacyJSON = #"{"regionOfInterest":[[0,0],[1,1]],"minimumFaceHeight":0.06,"minimumBodyHeight":0.15}"#
        let decoded = try JSONDecoder().decode(Calibration.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decoded.positions)
    }
}

final class LaunchCooldownTests: XCTestCase {
    func testLaunchIsReadyInTwoSecondsButUnlockKeepsFullCooldown() {
        let configuration = ResolvedProfile.gated.configuration(windowOverride: nil, inputOnlyLockAfter: 120)
        var launchedMachine = PresenceStateMachine(configuration: configuration)
        _ = launchedMachine.handle(.launched(now: 100))
        XCTAssertEqual(launchedMachine.phase, .cooldown(until: 102))
        _ = launchedMachine.handle(.tick(now: 102, idleSeconds: 0))
        XCTAssertEqual(launchedMachine.phase, .watching)

        var unlockedMachine = PresenceStateMachine(configuration: configuration)
        _ = unlockedMachine.handle(.screenUnlocked(now: 100))
        XCTAssertEqual(unlockedMachine.phase, .cooldown(until: 100 + configuration.cooldown))
    }
}

final class UpdateDecisionTests: XCTestCase {
    private func manifest(latest: String, minimum: String) -> UpdateManifest {
        UpdateManifest(latestVersion: latest, minimumVersion: minimum,
                       downloadURL: URL(string: "https://example.com/SafeLock.dmg")!, releaseNotes: nil)
    }

    func testVersionsCompareNumericallyNotAlphabetically() {
        XCTAssertTrue(AppVersion("0.4.1") < AppVersion("0.10.0"))
        XCTAssertTrue(AppVersion("0.5") == AppVersion("0.5.0"))
        XCTAssertFalse(AppVersion("1.0.0") < AppVersion("0.9.9"))
    }

    func testBelowMinimumIsMandatoryEvenIfSkipped() {
        let decision = UpdateDecision.decide(currentVersion: "0.4.1", manifest: manifest(latest: "0.6.0", minimum: "0.5.0"), skippedVersion: "0.6.0")
        XCTAssertEqual(decision, .mandatory(manifest(latest: "0.6.0", minimum: "0.5.0")))
    }

    func testNewerButAboveMinimumIsOptionalUnlessSkipped() {
        let available = manifest(latest: "0.6.0", minimum: "0.4.0")
        XCTAssertEqual(UpdateDecision.decide(currentVersion: "0.5.0", manifest: available, skippedVersion: nil), .optional(available))
        XCTAssertEqual(UpdateDecision.decide(currentVersion: "0.5.0", manifest: available, skippedVersion: "0.6.0"), .upToDate)
    }

    func testSameOrNewerIsUpToDate() {
        XCTAssertEqual(UpdateDecision.decide(currentVersion: "0.6.0", manifest: manifest(latest: "0.6.0", minimum: "0.6.0"), skippedVersion: nil), .upToDate)
        XCTAssertEqual(UpdateDecision.decide(currentVersion: "0.7.0", manifest: manifest(latest: "0.6.0", minimum: "0.5.0"), skippedVersion: nil), .upToDate)
    }
}
