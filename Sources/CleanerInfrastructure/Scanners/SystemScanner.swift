import CleanerApplication
import CleanerDomain
import Foundation

/// macOS, what it downloaded, and the apps: listed so the parts add up to what Finder shows, and kept. macOS
/// manages its own; an app goes by moving it to the Trash yourself.
public struct SystemScanner: CleanupScanner {
    public let categoryID = DiskBreakdown.systemCategoryID
    public let title = "macOS and apps"
    public let symbol = "macwindow"

    /// Apps smaller than this are added up on one line.
    let appLineMinimum: Int64

    public init(appLineMinimum: Int64 = 500_000_000) {
        self.appLineMinimum = appLineMinimum
    }

    /// The system's own folders on the data volume, where macOS keeps what it downloads.
    static let assetsFolder = URL(fileURLWithPath: "/System/Volumes/Data/System/Library/AssetsV2", isDirectory: true)

    public func probes(in context: ScanContext) -> [ItemProbe] {
        // Everything here is the real Mac's, never a test's fake home.
        guard context.runsSystemCommands else { return [] }
        return [
            .one { Self.macOSItem() },
            .one { Self.assetsItem() },
            ItemProbe { appItems(in: context.applicationFolders) },
        ]
    }

    // MARK: macOS

    /// The startup disk's system volumes, by role, from `diskutil`: the sealed system, Preboot, Recovery, the swap
    /// files (VM) and software updates being prepared.
    static let systemRoles: Set<String> = ["System", "Preboot", "Recovery", "VM", "Update", "xART", "Hardware"]

    static func macOSItem() -> CleanupItem? {
        guard let info = plist(["info", "-plist", "/"]),
              let container = info["APFSContainerReference"] as? String,
              let list = plist(["apfs", "list", "-plist"])
        else { return nil }
        return macOSItem(apfsList: list, container: container)
    }

    static func macOSItem(apfsList: [String: Any], container: String) -> CleanupItem? {
        let containers = apfsList["Containers"] as? [[String: Any]] ?? []
        guard let volumes = containers.first(where: { $0["ContainerReference"] as? String == container })?["Volumes"] as? [[String: Any]]
        else { return nil }
        let system = volumes.filter { volume in
            let roles = volume["Roles"] as? [String] ?? []
            return roles.contains { systemRoles.contains($0) }
        }
        let size = system.reduce(Int64(0)) { $0 + ((($1["CapacityInUse"] as? NSNumber)?.int64Value) ?? 0) }
        guard size > 0 else { return nil }
        let names = system.compactMap { ($0["Roles"] as? [String])?.first }
        return CleanupItem(
            id: "system.macos",
            title: "macOS",
            detail: "Kept · \(names.joined(separator: ", ")) volumes",
            size: size,
            safety: .review,
            action: .keep,
            reason: "macOS itself, the startup and recovery systems, and the swap files it writes when memory runs short.",
            afterCleaning: "macOS manages these volumes; restarting empties the swap files."
        )
    }

    static func plist(_ arguments: [String]) -> [String: Any]? {
        guard let output = try? CommandRunner.run("/usr/sbin/diskutil", arguments, timeout: 20), output.status == 0 else { return nil }
        return (try? PropertyListSerialization.propertyList(from: Data(output.stdout.utf8), format: nil)) as? [String: Any]
    }

    static func assetsItem() -> CleanupItem? {
        let size = DirectorySize.reclaimableSize(of: assetsFolder)
        guard size > 0 else { return nil }
        return CleanupItem(
            id: "system.assets",
            title: "macOS downloads",
            detail: "Kept · Apple Intelligence models, voices, dictionaries and more",
            size: size,
            safety: .review,
            action: .keep,
            reason: "Parts macOS downloads when a feature needs them: Apple Intelligence and dictation models, voices, "
                + "fonts, wallpapers. macOS removes them itself when space runs short.",
            afterCleaning: "Turning off a feature, like Apple Intelligence in System Settings, lets macOS remove what it downloaded.",
            revealURL: assetsFolder
        )
    }

    // MARK: Apps

    func appItems(in folders: [URL]) -> [CleanupItem] {
        var apps: [(url: URL, size: Int64)] = []
        for folder in folders {
            for child in FileInfo.subdirectories(of: folder) {
                if child.pathExtension == "app" {
                    apps.append((child, DirectorySize.reclaimableSize(of: child)))
                } else if !child.lastPathComponent.hasPrefix(".") {
                    // Apps in a folder of their own, like Utilities or a vendor's folder.
                    for app in FileInfo.subdirectories(of: child) where app.pathExtension == "app" {
                        apps.append((app, DirectorySize.reclaimableSize(of: app)))
                    }
                }
            }
        }
        let big = apps.filter { $0.size >= appLineMinimum }
        let small = apps.filter { $0.size < appLineMinimum }
        var items = big.map { app in
            let opened = FileDates.lastOpened(app.url)
            return CleanupItem(
                id: "system.app:\(app.url.path)",
                title: app.url.deletingPathExtension().lastPathComponent,
                detail: "Kept · app in \(app.url.deletingLastPathComponent().lastPathComponent)",
                size: app.size,
                safety: .review,
                action: .keep,
                reason: "An app you installed. If you don't use it, move it to the Trash from Finder or use its own uninstaller.",
                afterCleaning: "Its settings and data in your Library stay until you remove them.",
                revealURL: app.url,
                lastUsed: opened,
                dateKind: .opened
            )
        }
        let smallSize = small.reduce(Int64(0)) { $0 + $1.size }
        if smallSize > 0 {
            items.append(CleanupItem(
                id: "system.apps.other",
                title: "Other apps",
                detail: "Kept · \(small.count) apps under \(ByteFormat.short(appLineMinimum))",
                size: smallSize,
                safety: .review,
                action: .keep,
                reason: "The rest of the apps in your Applications folders, added up.",
                revealURL: folders.first
            ))
        }
        return items
    }
}
