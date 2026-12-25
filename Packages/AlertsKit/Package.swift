// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AlertsKit",
    platforms: [.macOS(.v15)],
    products: [.library(name: "AlertsKit", targets: ["BaseCore", "AlertsCore"])],
    targets: [
        .target(name: "BaseCore"),
        .target(name: "AlertsCore", dependencies: ["BaseCore"]),
        .testTarget(name: "BaseCoreTests", dependencies: ["BaseCore"]),
        .testTarget(name: "AlertsCoreTests", dependencies: ["AlertsCore", "TestSupport"], resources: [.copy("Fixtures")]),
        .target(name: "TestSupport", dependencies: ["BaseCore"], path: "Tests/TestSupport"),
    ]
)
