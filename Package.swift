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
        .target(name: "JSONViewerCore"),
        .executableTarget(name: "JSONViewer", dependencies: ["JSONViewerCore"]),
        .testTarget(name: "JSONViewerCoreTests", dependencies: ["JSONViewerCore"])
    ]
)
