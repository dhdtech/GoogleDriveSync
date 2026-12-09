// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DriveSyncCore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "DriveSyncCore",
            path: "GoogleDriveSync/Core"
        ),
        .testTarget(
            name: "DriveSyncCoreTests",
            dependencies: ["DriveSyncCore"],
            path: "Tests/DriveSyncCoreTests"
        ),
    ]
)
