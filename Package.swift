// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Dozebot",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Dozebot", targets: ["Dozebot"]),
    ],
    targets: [
        // Pure logic without AppKit, so it can be tested.
        .target(name: "DozebotCore"),
        .executableTarget(name: "Dozebot", dependencies: ["DozebotCore"]),
        .testTarget(name: "DozebotCoreTests", dependencies: ["DozebotCore"]),
    ]
)
