// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AlertsKit",
    platforms: [.macOS(.v15)],
    products: [.library(name: "AlertsKit", targets: ["BaseCore"])],
    targets: [
        .target(name: "BaseCore"),
        .testTarget(name: "BaseCoreTests", dependencies: ["BaseCore"]),
        .target(name: "TestSupport", dependencies: ["BaseCore"], path: "Tests/TestSupport"),
    ]
)
