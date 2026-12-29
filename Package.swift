// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JSONViewer",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "JSONViewerCore", targets: ["JSONViewerCore"]),
        .executable(name: "JSONViewer", targets: ["JSONViewer"])
    ],
    targets: [
        .systemLibrary(name: "CBzip2"),
        .target(name: "JSONViewerCore", dependencies: ["CBzip2"], linkerSettings: [.linkedLibrary("z")]),
        .target(name: "JSONViewerUI", dependencies: ["JSONViewerCore"]),
        .executableTarget(name: "JSONViewer", dependencies: ["JSONViewerUI"]),
        .testTarget(name: "JSONViewerCoreTests", dependencies: ["JSONViewerCore"]),
        .testTarget(name: "JSONViewerUITests", dependencies: ["JSONViewerUI"]),
        .testTarget(name: "JSONViewerPerformanceTests", dependencies: ["JSONViewerCore", "JSONViewerUI"])
    ]
)
