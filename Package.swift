// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "dualsense-remote",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "dualsense-remote",
            path: "Sources/dualsense-remote",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
