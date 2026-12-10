import CoreVideo
import Foundation
import Vision

enum SlackGuardStrictness: String, CaseIterable {
    case relaxed
    case normal
    case strict

    var title: String {
        switch self {
        case .relaxed: return "Relaxed (fewer false locks)"
        case .normal: return "Normal"
        case .strict: return "Strict (harder to fool)"
        }
    }

    var thresholdMultiplier: Float {
        switch self {
        case .relaxed: return 1.35
        case .normal: return 1.1
        case .strict: return 0.9
        }
    }
}

enum IdentityMatch: Equatable {
    case owner(distance: Float, limit: Float)
    case stranger(distance: Float, limit: Float)
    case noFace
    case cannotSee
}

enum IdentityCheckOutcome: Equatable {
    case verified(distance: Float, limit: Float)
    case stranger(distance: Float, limit: Float)
    case noFace
    case cannotSee
    case notEnrolled
    case busy

    var shouldLock: Bool {
        switch self {
        case .stranger, .noFace: return true
        default: return false
        }
    }

    var summary: String {
        switch self {
        case let .verified(distance, limit):
            return String(format: "It's you ✅ (difference %.2f, limit %.2f)", distance, limit)
        case let .stranger(distance, limit):
            return String(format: "Not you ❌ (difference %.2f, limit %.2f)", distance, limit)
        case .noFace: return "No face seen"
        case .cannotSee: return "Too dark or camera covered, not locking"
        case .notEnrolled: return "Teach My Face first"
        case .busy: return "Camera busy, try again"
        }
    }
}

final class FaceIdentity {
    private let lock = NSLock()
    private var ownerPrints: [VNFeaturePrintObservation] = []
    private var baselineDistance: Float = 0
    private var storedStrictness: SlackGuardStrictness = .normal
    private let maximumSamples = 60
    private let minimumFaceHeight: CGFloat = 0.08
    private let storageURL: URL

    static let defaultStorageURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SeatLock", isDirectory: true)
        .appendingPathComponent("owner-face-prints.data")

    private static let archiveClasses: [AnyClass] = [
        NSArray.self, NSDictionary.self, NSString.self, NSNumber.self, NSValue.self, NSData.self, NSUUID.self,
        VNFeaturePrintObservation.self,
    ]

    init(storageURL: URL = FaceIdentity.defaultStorageURL) {
        self.storageURL = storageURL
        load()
    }

    var strictness: SlackGuardStrictness {
        get { lock.lock(); defer { lock.unlock() }; return storedStrictness }
        set { lock.lock(); storedStrictness = newValue; lock.unlock() }
    }

    var sampleCount: Int {
        lock.lock(); defer { lock.unlock() }
        return ownerPrints.count
    }

    var isEnrolled: Bool { sampleCount >= 5 }

    func faceprints(in pixelBuffer: CVPixelBuffer, largestOnly: Bool) -> [VNFeaturePrintObservation] {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)
        let faceRequest = VNDetectFaceRectanglesRequest()
        try? handler.perform([faceRequest])
        let faces = (faceRequest.results ?? [])
            .filter { face in face.boundingBox.height >= minimumFaceHeight }
            .sorted { first, second in first.boundingBox.height > second.boundingBox.height }
            .prefix(largestOnly ? 1 : 3)
        return faces.compactMap { face in
            let printRequest = VNGenerateImageFeaturePrintRequest()
            printRequest.imageCropAndScaleOption = .scaleFill
            printRequest.regionOfInterest = Self.paddedFaceRegion(face.boundingBox)
            try? handler.perform([printRequest])
            return printRequest.results?.first
        }
    }

    func match(_ candidates: [VNFeaturePrintObservation]) -> IdentityMatch {
        lock.lock()
        let owners = ownerPrints
        let limit = baselineDistance * storedStrictness.thresholdMultiplier
        lock.unlock()
        guard !candidates.isEmpty else { return .noFace }
        let closest = candidates
            .compactMap { candidate in owners.compactMap { owner in Self.distance(candidate, owner) }.min() }
            .min()
        guard let closest else { return .noFace }
        return closest <= limit ? .owner(distance: closest, limit: limit) : .stranger(distance: closest, limit: limit)
    }

    func addOwnerSamples(_ samples: [VNFeaturePrintObservation]) {
        lock.lock()
        ownerPrints.append(contentsOf: samples)
        if ownerPrints.count > maximumSamples {
            ownerPrints.removeFirst(ownerPrints.count - maximumSamples)
        }
        baselineDistance = Self.baseline(for: ownerPrints)
        let snapshot = ownerPrints
        lock.unlock()
        save(snapshot)
    }

    func forgetOwner() {
        lock.lock()
        ownerPrints.removeAll()
        baselineDistance = 0
        lock.unlock()
        try? FileManager.default.removeItem(at: storageURL)
    }

    private static func paddedFaceRegion(_ box: CGRect) -> CGRect {
        box.insetBy(dx: -box.width * 0.15, dy: -box.height * 0.15)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private static func distance(_ first: VNFeaturePrintObservation, _ second: VNFeaturePrintObservation) -> Float? {
        var distance: Float = 0
        do {
            try first.computeDistance(&distance, to: second)
            return distance
        } catch {
            return nil
        }
    }

    private static func baseline(for prints: [VNFeaturePrintObservation]) -> Float {
        var distances: [Float] = []
        for firstIndex in prints.indices {
            for secondIndex in prints.indices where secondIndex > firstIndex {
                if let distance = distance(prints[firstIndex], prints[secondIndex]) {
                    distances.append(distance)
                }
            }
        }
        guard !distances.isEmpty else { return 0 }
        let sorted = distances.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: Self.archiveClasses, from: data) as? [Any] else { return }
        let prints = decoded.compactMap { item in item as? VNFeaturePrintObservation }
        ownerPrints = prints
        baselineDistance = Self.baseline(for: prints)
    }

    private func save(_ prints: [VNFeaturePrintObservation]) {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: prints as NSArray, requiringSecureCoding: true) else { return }
        try? FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: storageURL, options: .atomic)
    }
}
