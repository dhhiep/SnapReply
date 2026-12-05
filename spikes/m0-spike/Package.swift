// swift-tools-version: 6.0
import PackageDescription

// M0 spike: throwaway CLI to measure capture + LLM latency. Not the real app.
let package = Package(
    name: "spike",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "spike",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
