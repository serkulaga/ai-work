// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AIWork",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AIWork", targets: ["AIWork"]),
    ],
    targets: [
        // Pure logic without AppKit, so it can be tested.
        .target(name: "AIWorkCore"),
        .executableTarget(name: "AIWork", dependencies: ["AIWorkCore"]),
        .testTarget(name: "AIWorkCoreTests", dependencies: ["AIWorkCore"]),
    ]
)
