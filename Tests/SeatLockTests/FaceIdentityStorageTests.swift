import CoreGraphics
import Vision
import XCTest
@testable import SeatLock

final class FaceIdentityStorageTests: XCTestCase {
    private func featurePrint(seed: Int) throws -> VNFeaturePrintObservation {
        let side = 64
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: CGFloat(seed % 7) / 7, green: 0.4, blue: CGFloat(seed % 3) / 3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: seed % 20, y: 10, width: 30, height: 40))
        let request = VNGenerateImageFeaturePrintRequest()
        try VNImageRequestHandler(cgImage: context.makeImage()!).perform([request])
        return try XCTUnwrap(request.results?.first)
    }

    func testRegisteredFaceSurvivesRestart() throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("FaceIdentityStorageTests-\(UUID().uuidString)")
            .appendingPathComponent("owner-face-prints.data")
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }

        let beforeRestart = FaceIdentity(storageURL: storageURL)
        beforeRestart.addOwnerSamples(try (0..<6).map { seed in try featurePrint(seed: seed) })
        XCTAssertTrue(beforeRestart.isEnrolled)

        let afterRestart = FaceIdentity(storageURL: storageURL)
        XCTAssertEqual(afterRestart.sampleCount, 6)
        XCTAssertTrue(afterRestart.isEnrolled)
        guard case .owner = afterRestart.match([try featurePrint(seed: 2)]) else {
            return XCTFail("a saved sample should still match after reloading")
        }
    }
}
