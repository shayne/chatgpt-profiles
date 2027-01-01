// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChatGPTProfiles",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.2"),
    ],
    targets: [
        .target(name: "ReleaseChannel"),
        .executableTarget(name: "ProfileBridge", dependencies: ["ReleaseChannel"]),
        .executableTarget(
            name: "ChatGPTProfiles",
            dependencies: ["ReleaseChannel", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "ChatGPTProfilesTests", dependencies: ["ChatGPTProfiles"]),
    ]
)
