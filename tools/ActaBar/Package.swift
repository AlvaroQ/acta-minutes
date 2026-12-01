// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ActaBar",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Pinned to an exact tag: the only external dependency (Markdown → HTML, GFM tables).
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.9.0"),
    ],
    targets: [
        .target(name: "ActaBarCore", dependencies: [.product(name: "Markdown", package: "swift-markdown")]),
        .executableTarget(name: "ActaBar", dependencies: ["ActaBarCore"]),
        .testTarget(name: "ActaBarCoreTests", dependencies: ["ActaBarCore"]),
    ]
)
