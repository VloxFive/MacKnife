// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "MacPilot",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "MacPilotCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "MacPilot", dependencies: ["MacPilotCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "MacPilotCoreTests", dependencies: ["MacPilotCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
