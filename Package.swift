// swift-tools-version:5.9
import PackageDescription

// The parts, and what each may use. See docs/ARCHITECTURE.md.
let core: [String: [String]] = [
    "Document": [],
    "Editing": ["Document"],
    "Capture": ["Document"],
    "Transcription": ["Document"],
    "Render": ["Document"],
    "Assist": ["Document", "Editing"],
    "Interop": ["Document", "Editing", "Render"],
]
let parts = core.keys.sorted().map { Target.Dependency(stringLiteral: $0) }

let package = Package(
    name: "Recorder",
    platforms: [.macOS(.v14)],
    targets: core.keys.sorted().map { name in
        .target(name: name, dependencies: core[name]!.map { .init(stringLiteral: $0) })
    } + [
        .executableTarget(name: "Recorder", dependencies: parts, path: "Sources/App"),
        .testTarget(name: "RecorderTests", dependencies: ["Recorder"] + parts),
    ]
)
