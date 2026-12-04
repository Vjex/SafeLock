import CoreVideo
import Foundation
import Vision

struct DetectionResult {
    enum Method: String {
        case metadataFace
        case face
        case body
        case pose
        case none
    }

    let present: Bool
    let method: Method
    let faceBoxes: [CGRect]
    let bodyBoxes: [CGRect]
    let brightness: Double
    let isDark: Bool
    let isBlocked: Bool
}

final class PresenceDetector {
    private let faceRequest = VNDetectFaceRectanglesRequest()
    private let bodyRequest = VNDetectHumanRectanglesRequest()
    private let poseRequest = VNDetectHumanBodyPoseRequest()
    private var consecutiveMisses = 0
    private let poseEveryNthMiss = 3
    private let darkThreshold = 25.0
    private let blockedMeanThreshold = 8.0
    private let blockedDeviationThreshold = 4.0
    private let minimumShoulderConfidence: Float = 0.3
    private let minimumShoulderWidth: CGFloat = 0.12
    private let lock = NSLock()
    private var storedCalibration: Calibration = .default
    private var storedBodyCountsAsPresent = false

    var calibration: Calibration {
        get { lock.lock(); defer { lock.unlock() }; return storedCalibration }
        set { lock.lock(); storedCalibration = newValue; lock.unlock() }
    }

    var bodyCountsAsPresent: Bool {
        get { lock.lock(); defer { lock.unlock() }; return storedBodyCountsAsPresent }
        set { lock.lock(); storedBodyCountsAsPresent = newValue; lock.unlock() }
    }

    init() {
        bodyRequest.upperBodyOnly = true
    }

    func detect(in pixelBuffer: CVPixelBuffer, metadataFace: CGRect? = nil, collectAllBoxes: Bool = false) -> DetectionResult {
        let (mean, deviation) = Self.lumaStatistics(pixelBuffer)
        let isBlocked = mean < blockedMeanThreshold && deviation < blockedDeviationThreshold
        let isDark = !isBlocked && mean < darkThreshold
        if isBlocked || isDark {
            return DetectionResult(present: false, method: .none, faceBoxes: [], bodyBoxes: [],
                                   brightness: mean, isDark: isDark, isBlocked: isBlocked)
        }

        let calibration = self.calibration
        if !collectAllBoxes, let metadataFace, let visionFace = Self.visionRect(fromMetadataRect: metadataFace),
           visionFace.height >= calibration.minimumFaceHeight,
           calibration.regionOfInterest.contains(CGPoint(x: visionFace.midX, y: visionFace.midY)) {
            consecutiveMisses = 0
            return DetectionResult(present: true, method: .metadataFace, faceBoxes: [visionFace], bodyBoxes: [],
                                   brightness: mean, isDark: false, isBlocked: false)
        }
        let region = collectAllBoxes ? CGRect(x: 0, y: 0, width: 1, height: 1) : calibration.regionOfInterest
        faceRequest.regionOfInterest = region
        bodyRequest.regionOfInterest = region
        poseRequest.regionOfInterest = region
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)

        var faceBoxes: [CGRect] = []
        var bodyBoxes: [CGRect] = []

        try? handler.perform([faceRequest])
        faceBoxes = (faceRequest.results ?? []).map { observation in observation.boundingBox }
        if !collectAllBoxes, faceBoxes.contains(where: { box in box.height >= calibration.minimumFaceHeight }) {
            consecutiveMisses = 0
            return DetectionResult(present: true, method: .face, faceBoxes: faceBoxes, bodyBoxes: [],
                                   brightness: mean, isDark: false, isBlocked: false)
        }

        let faceHit = faceBoxes.contains(where: { box in box.height >= calibration.minimumFaceHeight })
        let useBody = collectAllBoxes || bodyCountsAsPresent
        if useBody {
            try? handler.perform([bodyRequest])
            bodyBoxes = (bodyRequest.results ?? []).map { observation in observation.boundingBox }
        }
        let bodyHit = useBody && bodyBoxes.contains(where: { box in box.height >= calibration.minimumBodyHeight })
        if faceHit || bodyHit {
            consecutiveMisses = 0
            return DetectionResult(present: true, method: faceHit ? .face : .body, faceBoxes: faceBoxes, bodyBoxes: bodyBoxes,
                                   brightness: mean, isDark: false, isBlocked: false)
        }

        consecutiveMisses += 1
        if useBody, consecutiveMisses % poseEveryNthMiss == 0 {
            try? handler.perform([poseRequest])
            if let observations = poseRequest.results, observations.contains(where: shouldersVisible) {
                consecutiveMisses = 0
                return DetectionResult(present: true, method: .pose, faceBoxes: faceBoxes, bodyBoxes: bodyBoxes,
                                       brightness: mean, isDark: false, isBlocked: false)
            }
        }
        return DetectionResult(present: false, method: .none, faceBoxes: faceBoxes, bodyBoxes: bodyBoxes,
                               brightness: mean, isDark: false, isBlocked: false)
    }

    private static func visionRect(fromMetadataRect metadataRect: CGRect) -> CGRect? {
        guard metadataRect.width > 0, metadataRect.height > 0 else { return nil }
        return CGRect(x: metadataRect.minX, y: 1 - metadataRect.maxY, width: metadataRect.width, height: metadataRect.height)
    }

    private func shouldersVisible(_ observation: VNHumanBodyPoseObservation) -> Bool {
        guard let left = try? observation.recognizedPoint(.leftShoulder),
              let right = try? observation.recognizedPoint(.rightShoulder),
              left.confidence >= minimumShoulderConfidence,
              right.confidence >= minimumShoulderConfidence else { return false }
        return abs(left.location.x - right.location.x) >= minimumShoulderWidth
    }

    private static func lumaStatistics(_ pixelBuffer: CVPixelBuffer) -> (mean: Double, deviation: Double) {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return (128, 64) }
        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        let pointer = baseAddress.assumingMemoryBound(to: UInt8.self)
        let stride = 16
        var sum = 0.0
        var squareSum = 0.0
        var count = 0.0
        var row = 0
        while row < height {
            var column = 0
            let rowStart = row * bytesPerRow
            while column < width {
                let value = Double(pointer[rowStart + column])
                sum += value
                squareSum += value * value
                count += 1
                column += stride
            }
            row += stride
        }
        guard count > 0 else { return (128, 64) }
        let mean = sum / count
        let variance = max(0, squareSum / count - mean * mean)
        return (mean, variance.squareRoot())
    }
}
