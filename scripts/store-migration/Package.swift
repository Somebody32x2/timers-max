// swift-tools-version: 6.2
import PackageDescription

// Store migration check, run through check.sh: it generates the current `Models.swift` copy.
// The released-store writer (OldStore/) is built by check.sh against the released TimerKit.
let package = Package(
    name: "StoreMigration",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "../../Packages/TimerKit"),
    ],
    targets: [
        .executableTarget(name: "OpenNewStore", dependencies: [.product(name: "TimerKit", package: "TimerKit")]),
    ]
)
