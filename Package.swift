// swift-tools-version: 6.2
import PackageDescription

let ui: [SwiftSetting] = [.defaultIsolation(MainActor.self)]
// With only the Command Line Tools installed, the testing macros are not found automatically.
let tests: [SwiftSetting] = [.unsafeFlags(["-plugin-path", "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"])]

let package = Package(
    name: "midokoro",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "AnnotationCore"),
        .executableTarget(name: "Midokoro", dependencies: ["AnnotationCore"], swiftSettings: ui),
        .testTarget(name: "AnnotationCoreTests", dependencies: ["AnnotationCore"], swiftSettings: tests),
        .testTarget(name: "MidokoroTests", dependencies: ["Midokoro", "AnnotationCore"], swiftSettings: ui + tests),
    ]
)
