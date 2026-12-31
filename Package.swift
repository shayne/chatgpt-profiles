// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CodexProfiles",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "CodexProfiles"),
        .testTarget(name: "CodexProfilesTests", dependencies: ["CodexProfiles"]),
    ]
)
