import Foundation

/// The `AppGroup` members the current `Models.swift` uses. The harness always passes its own
/// store URL and chooses `allowsSave` itself.
enum AppGroup {
    static var containerURL: URL { .temporaryDirectory }
    static var isExtension: Bool { false }
    static var isUITesting: Bool { false }
}
