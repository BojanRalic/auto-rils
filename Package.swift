// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AutoRils",
    platforms: [.macOS("13.3")],
    targets: [
        .target(name: "AutoRilsCore"),
        .executableTarget(name: "AutoRilsApp", dependencies: ["AutoRilsCore"]),
        .executableTarget(name: "auto-rils-cli", dependencies: ["AutoRilsCore"]),
        .testTarget(name: "AutoRilsCoreTests", dependencies: ["AutoRilsCore"]),
    ]
)
