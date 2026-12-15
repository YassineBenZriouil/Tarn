// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Tarn",
    platforms: [.macOS(.v14)],
    targets: [
        // Shared by both processes: files, state, signals. Foundation only, fully tested.
        .target(name: "TarnCore"),
        // The only code that edits macOS's own wallpaper files.
        .target(name: "TarnLockScreen", dependencies: ["TarnCore"]),
        // Always running. AppKit only: never import SwiftUI here.
        .executableTarget(name: "Tarn", dependencies: ["TarnCore", "TarnLockScreen"]),
        // Runs only while the panel is open.
        .executableTarget(name: "TarnPanel", dependencies: ["TarnCore", "TarnLockScreen"]),
        .testTarget(name: "TarnCoreTests", dependencies: ["TarnCore"]),
        .testTarget(name: "TarnLockScreenTests", dependencies: ["TarnLockScreen", "TarnCore"]),
    ]
)
