// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Fusen",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Fusen", targets: ["FusenApp"]),
        .executable(name: "fusen-mcp", targets: ["FusenMCP"]),
    ],
    targets: [
        .target(name: "FusenCore"),
        .executableTarget(name: "FusenApp", dependencies: ["FusenCore"]),
        .executableTarget(name: "FusenMCP", dependencies: ["FusenCore"]),
        .testTarget(name: "FusenCoreTests", dependencies: ["FusenCore"]),
    ],
    swiftLanguageModes: [.v5]
)
