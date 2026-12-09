// swift-tools-version:5.9
//
// Builds VOLTFORM's Foundation-only engine sources (symlinked from the app
// target) so the recovery, activity, XP and notification-planning logic can
// be unit-tested with `swift test` on macOS or Linux, without a simulator.
// Keep VOLTFORM/Recovery free of SwiftUI / SwiftData / UIKit imports.
import PackageDescription

let package = Package(
    name: "VoltformEngine",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "VoltformEngine", path: "Sources/VoltformEngine"),
        .testTarget(name: "VoltformEngineTests", dependencies: ["VoltformEngine"], path: "Tests/VoltformEngineTests")
    ]
)
