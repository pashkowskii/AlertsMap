// swift-tools-version: 6.0
import PackageDescription

// AlertsCore and TargetsCore must never import each other: targets may not influence the alert state.
let package = Package(
    name: "AlertsKit",
    platforms: [.macOS(.v15)],
    products: [.library(name: "AlertsKit", targets: ["BaseCore", "AlertsCore", "TargetsCore"])],
    targets: [
        .target(name: "BaseCore"),
        .target(name: "AlertsCore", dependencies: ["BaseCore"]),
        .target(name: "TargetsCore", dependencies: ["BaseCore"]),
        .testTarget(name: "BaseCoreTests", dependencies: ["BaseCore"]),
        .testTarget(name: "AlertsCoreTests", dependencies: ["AlertsCore", "TestSupport"], resources: [.copy("Fixtures")]),
        .testTarget(name: "TargetsCoreTests", dependencies: ["TargetsCore", "TestSupport"]),
        .testTarget(name: "IsolationTests", dependencies: ["AlertsCore", "TargetsCore", "TestSupport"]),
        .target(name: "TestSupport", dependencies: ["BaseCore"], path: "Tests/TestSupport"),
    ]
)
