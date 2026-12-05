// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SnapReply",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "SnapReply",
            path: "Sources/SnapReply",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SnapReplyTests",
            dependencies: ["SnapReply"],
            path: "Tests/SnapReplyTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
