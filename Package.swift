// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeepMyMacClean",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "KeepMyMacClean", targets: ["KeepMyMacClean"]),
        .executable(name: "kmmc", targets: ["kmmc"]),
        .executable(name: "VibeCleanMeasure", targets: ["VibeCleanMeasure"]),
    ],
    targets: [
        // What an item is, how safe it is to clean, and the rules over the history: Foundation only, no disk or clock.
        .target(name: "CleanerDomain"),
        // The scan engine and the ports the outer layers fill: scanners, stores, the cleaner.
        .target(name: "CleanerApplication", dependencies: ["CleanerDomain"]),
        // The adapters: scanners of the disk, git and the system's tools, the cleaner and the stores.
        .target(name: "CleanerInfrastructure", dependencies: ["CleanerDomain", "CleanerApplication"]),
        // The menu bar app. Only its composition root (Composition/) names the adapters.
        .executableTarget(
            name: "KeepMyMacClean",
            dependencies: ["CleanerDomain", "CleanerApplication", "CleanerInfrastructure"]
        ),
        // Read-only CLI to inspect what the app would find (handy while developing).
        .executableTarget(name: "kmmc", dependencies: ["CleanerDomain", "CleanerApplication", "CleanerInfrastructure"]),
        // The helper given Full Disk Access: sandboxed to read only, it measures the folders macOS keeps private.
        .executableTarget(name: "VibeCleanMeasure", dependencies: ["CleanerInfrastructure"]),
        .testTarget(name: "CleanerTests", dependencies: ["CleanerDomain", "CleanerApplication", "CleanerInfrastructure"]),
        // The app's own logic that doesn't touch the disk, like checking GitHub for updates.
        .testTarget(name: "KeepMyMacCleanTests", dependencies: ["KeepMyMacClean"]),
    ]
)
