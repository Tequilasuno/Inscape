// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AIWallpaper",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "AIWallpaper",
            path: "Sources/AIWallpaper",
            resources: [.copy("Resources/SeedLibrary"), .copy("Resources/Atmosphere"), .copy("Resources/LabFlow")]
        )
    ]
)
