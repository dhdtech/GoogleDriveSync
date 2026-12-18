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
        .target(
            name: "DriveSyncUtilities",
            dependencies: ["DriveSyncCore"],
            path: "GoogleDriveSync/Utilities",
            exclude: ["ClickableCursor.swift"]
        ),
        .testTarget(
            name: "DriveSyncCoreTests",
            dependencies: ["DriveSyncCore", "DriveSyncUtilities"],
            path: "Tests/DriveSyncCoreTests"
        ),
    ]
)
