import Foundation
import CoreGraphics

struct SavedPosition: Codable, Equatable {
    var isStanding: Bool
    var bounds: CGRect
    var medianFaceHeight: CGFloat?
    var medianBodyHeight: CGFloat?
    var savedAt: Date

    init?(isStanding: Bool, faceBoxes: [CGRect], bodyBoxes: [CGRect], savedAt: Date = Date()) {
        let boxes = faceBoxes + bodyBoxes
        guard !boxes.isEmpty else { return nil }
        self.isStanding = isStanding
        bounds = boxes.reduce(CGRect.null) { accumulated, box in accumulated.union(box) }
        medianFaceHeight = Self.medianHeight(of: faceBoxes)
        medianBodyHeight = Self.medianHeight(of: bodyBoxes)
        self.savedAt = savedAt
    }

    private static func medianHeight(of boxes: [CGRect]) -> CGFloat? {
        guard !boxes.isEmpty else { return nil }
        let sortedHeights = boxes.map { box in box.height }.sorted()
        return sortedHeights[sortedHeights.count / 2]
    }
}

struct Calibration: Codable, Equatable {
    var regionOfInterest: CGRect
    var minimumFaceHeight: CGFloat
    var minimumBodyHeight: CGFloat
    var calibratedAt: Date?
    var positions: [SavedPosition]?

    static let `default` = Calibration(
        regionOfInterest: CGRect(x: 0, y: 0, width: 1, height: 1),
        minimumFaceHeight: 0.06,
        minimumBodyHeight: 0.15,
        calibratedAt: nil,
        positions: nil)

    static func build(from positions: [SavedPosition], at date: Date = Date()) -> Calibration {
        guard !positions.isEmpty else { return .default }
        var calibration = Calibration.default
        var region = positions.reduce(CGRect.null) { accumulated, position in accumulated.union(position.bounds) }
        region = region.insetBy(dx: -region.width * 0.25, dy: -region.height * 0.25)
        calibration.regionOfInterest = region.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        if let smallestFace = positions.compactMap({ position in position.medianFaceHeight }).min() {
            calibration.minimumFaceHeight = max(0.04, smallestFace * 0.55)
        }
        if let smallestBody = positions.compactMap({ position in position.medianBodyHeight }).min() {
            calibration.minimumBodyHeight = max(0.10, smallestBody * 0.5)
        }
        calibration.calibratedAt = date
        calibration.positions = positions
        return calibration
    }
}

final class Settings {
    private let defaults = UserDefaults.standard

    private enum Key {
        static let pinnedCameraID = "pinnedCameraID"
        static let profileKind = "profileKind"
        static let windowOverride = "windowOverride"
        static let pauseBundleIDs = "pauseBundleIDs"
        static let calibration = "calibration"
        static let hasCompletedFirstRun = "hasCompletedFirstRun"
        static let hideStatusText = "hideStatusText"
        static let bodyCountsAsPresent = "bodyCountsAsPresent"
        static let hideWelcomeBanner = "hideWelcomeBanner"
        static let scheduleIsAlways = "scheduleIsAlways"
        static let scheduleStartMinute = "scheduleStartMinute"
        static let scheduleEndMinute = "scheduleEndMinute"
        static let inputOnlyLockAfter = "inputOnlyLockAfter"
        static let slackGuardStrictness = "slackGuardStrictness"
        static let slackGuardWatchWhileOpen = "slackGuardWatchWhileOpen"
        static let hasAppliedLaunchAtLoginDefault = "hasAppliedLaunchAtLoginDefault"
        static let skippedUpdateVersion = "skippedUpdateVersion"
    }

    var pinnedCameraID: String? {
        get { defaults.string(forKey: Key.pinnedCameraID) }
        set { defaults.set(newValue, forKey: Key.pinnedCameraID) }
    }

    var profileKind: ProfileKind {
        get { defaults.string(forKey: Key.profileKind).flatMap(ProfileKind.init(rawValue:)) ?? .slackGuard }
        set { defaults.set(newValue.rawValue, forKey: Key.profileKind) }
    }

    var windowOverride: TimeInterval? {
        get {
            let value = defaults.double(forKey: Key.windowOverride)
            return value > 0 ? value : nil
        }
        set { defaults.set(newValue ?? 0, forKey: Key.windowOverride) }
    }

    var pauseBundleIDs: [String] {
        get { defaults.stringArray(forKey: Key.pauseBundleIDs) ?? [] }
        set { defaults.set(newValue, forKey: Key.pauseBundleIDs) }
    }

    var calibration: Calibration {
        get {
            guard let data = defaults.data(forKey: Key.calibration),
                  let decoded = try? JSONDecoder().decode(Calibration.self, from: data) else {
                return .default
            }
            return decoded
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.calibration)
        }
    }

    var bodyCountsAsPresent: Bool {
        get { defaults.bool(forKey: Key.bodyCountsAsPresent) }
        set { defaults.set(newValue, forKey: Key.bodyCountsAsPresent) }
    }

    var showStatusText: Bool {
        get { !defaults.bool(forKey: Key.hideStatusText) }
        set { defaults.set(!newValue, forKey: Key.hideStatusText) }
    }

    var showWelcomeBanner: Bool {
        get { !defaults.bool(forKey: Key.hideWelcomeBanner) }
        set { defaults.set(!newValue, forKey: Key.hideWelcomeBanner) }
    }

    var schedule: ActiveSchedule {
        get {
            let defaultSchedule = ActiveSchedule.officeHours
            return ActiveSchedule(
                isAlwaysActive: defaults.bool(forKey: Key.scheduleIsAlways),
                startMinute: defaults.object(forKey: Key.scheduleStartMinute) as? Int ?? defaultSchedule.startMinute,
                endMinute: defaults.object(forKey: Key.scheduleEndMinute) as? Int ?? defaultSchedule.endMinute)
        }
        set {
            defaults.set(newValue.isAlwaysActive, forKey: Key.scheduleIsAlways)
            defaults.set(newValue.startMinute, forKey: Key.scheduleStartMinute)
            defaults.set(newValue.endMinute, forKey: Key.scheduleEndMinute)
        }
    }

    var inputOnlyLockAfter: TimeInterval {
        get {
            let value = defaults.double(forKey: Key.inputOnlyLockAfter)
            return value > 0 ? value : 120
        }
        set { defaults.set(newValue, forKey: Key.inputOnlyLockAfter) }
    }

    var slackGuardStrictness: SlackGuardStrictness {
        get { defaults.string(forKey: Key.slackGuardStrictness).flatMap(SlackGuardStrictness.init(rawValue:)) ?? .normal }
        set { defaults.set(newValue.rawValue, forKey: Key.slackGuardStrictness) }
    }

    var slackGuardWatchWhileOpen: Bool {
        get { defaults.bool(forKey: Key.slackGuardWatchWhileOpen) }
        set { defaults.set(newValue, forKey: Key.slackGuardWatchWhileOpen) }
    }

    var hasAppliedLaunchAtLoginDefault: Bool {
        get { defaults.bool(forKey: Key.hasAppliedLaunchAtLoginDefault) }
        set { defaults.set(newValue, forKey: Key.hasAppliedLaunchAtLoginDefault) }
    }

    var skippedUpdateVersion: String? {
        get { defaults.string(forKey: Key.skippedUpdateVersion) }
        set { defaults.set(newValue, forKey: Key.skippedUpdateVersion) }
    }

    var hasCompletedFirstRun: Bool {
        get { defaults.bool(forKey: Key.hasCompletedFirstRun) }
        set { defaults.set(newValue, forKey: Key.hasCompletedFirstRun) }
    }
}
