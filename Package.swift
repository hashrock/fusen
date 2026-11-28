// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Fusen",
    platforms: [.macOS(.v14)],
    products: [
        // アプリ本体。CLI の `fusen` と大文字小文字だけ違う名前は衝突するので FusenApp にしている
        .executable(name: "FusenApp", targets: ["FusenApp"]),
        .executable(name: "fusen", targets: ["FusenCLI"]),
    ],
    targets: [
        .target(name: "FusenCore"),
        .executableTarget(name: "FusenApp", dependencies: ["FusenCore"]),
        .executableTarget(name: "FusenCLI", dependencies: ["FusenCore"]),
        .testTarget(name: "FusenCoreTests", dependencies: ["FusenCore"]),
    ],
    swiftLanguageModes: [.v5]
)
