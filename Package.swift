// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SeatLock",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SeatLock",
            path: "Sources/SeatLock",
            swiftSettings: [.unsafeFlags(["-Osize"], .when(configuration: .release))]
        ),
        .testTarget(
            name: "SeatLockTests",
            dependencies: ["SeatLock"],
            path: "Tests/SeatLockTests"
        ),
    ]
)
