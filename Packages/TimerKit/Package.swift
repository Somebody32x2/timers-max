// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TimerKit",
    platforms: [.iOS(.v26), .macOS(.v26), .watchOS(.v26)],
    products: [
        .library(name: "TimerKit", targets: ["TimerKit"]),
    ],
    targets: [
        .target(name: "TimerKit"),
        .testTarget(name: "TimerKitTests", dependencies: ["TimerKit"]),
    ]
)
