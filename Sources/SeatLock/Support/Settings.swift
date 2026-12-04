import Foundation
import CoreGraphics

struct Calibration: Codable, Equatable {
    var regionOfInterest: CGRect
    var minimumFaceHeight: CGFloat
    var minimumBodyHeight: CGFloat
    var calibratedAt: Date?

    static let `default` = Calibration(
        regionOfInterest: CGRect(x: 0, y: 0, width: 1, height: 1),
        minimumFaceHeight: 0.06,
        minimumBodyHeight: 0.15,
        calibratedAt: nil)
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
    }

    var pinnedCameraID: String? {
        get { defaults.string(forKey: Key.pinnedCameraID) }
        set { defaults.set(newValue, forKey: Key.pinnedCameraID) }
    }

    var profileKind: ProfileKind {
        get { defaults.string(forKey: Key.profileKind).flatMap(ProfileKind.init(rawValue:)) ?? .auto }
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

    var hasCompletedFirstRun: Bool {
        get { defaults.bool(forKey: Key.hasCompletedFirstRun) }
        set { defaults.set(newValue, forKey: Key.hasCompletedFirstRun) }
    }
}
