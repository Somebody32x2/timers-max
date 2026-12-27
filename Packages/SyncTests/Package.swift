// swift-tools-version: 6.2
import PackageDescription

// The apps' sync code, built for macOS so two `SyncLink`s can talk in one process.
// Run through test.sh, which links `Shared/` and `Sync/` into `Sources/SyncCore`.
let package = Package(
    name: "SyncTests",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "../TimerKit"),
    ],
    targets: [
        .target(name: "SyncCore", dependencies: [.product(name: "TimerKit", package: "TimerKit")]),
        .testTarget(name: "SyncTests",
                    dependencies: ["SyncCore", .product(name: "TimerKit", package: "TimerKit")]),
    ],
    swiftLanguageModes: [.v6]
)
