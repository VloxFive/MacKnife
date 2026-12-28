// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Sidelight",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Updates in der App. Feste Version, damit jeder Build dasselbe Framework einpackt.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        .target(name: "SidelightCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Sidelight", dependencies: ["SidelightCore", .product(name: "Sparkle", package: "Sparkle")],
                          swiftSettings: [.swiftLanguageMode(.v5)],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "SidelightCoreTests", dependencies: ["SidelightCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
