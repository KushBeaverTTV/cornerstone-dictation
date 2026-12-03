// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CornerstoneDictation",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DictationCore"),
        .executableTarget(name: "CornerstoneDictation", dependencies: ["DictationCore"]),
        .testTarget(name: "DictationCoreTests", dependencies: ["DictationCore"]),
    ]
)
