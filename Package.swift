// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Recorder",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Recorder", path: "Sources/Recorder"),
        .testTarget(name: "RecorderTests", dependencies: ["Recorder"], path: "Tests/RecorderTests"),
    ]
)
