// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Sidelight",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "SidelightCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Sidelight", dependencies: ["SidelightCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SidelightCoreTests", dependencies: ["SidelightCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
