// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AgentAwake",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "AgentAwake", path: "Sources/AgentAwake"),
        .testTarget(name: "AgentAwakeTests", dependencies: ["AgentAwake"], path: "Tests/AgentAwakeTests"),
    ]
)
