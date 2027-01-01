import Foundation

/// The `AppGroup` members the released `Models.swift` uses. The harness always passes its own store URL.
enum AppGroup {
    static var containerURL: URL { .temporaryDirectory }
    static var isUITesting: Bool { false }
}
