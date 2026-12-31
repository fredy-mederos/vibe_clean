import AppKit
import CleanerApplication
import CleanerDomain
import Foundation

/// The startup disk and the external disks connected to the Mac.
public struct MountedDisks: DiskListing {
    public init() {}

    static let keys: Set<URLResourceKey> = [
        .volumeNameKey, .volumeUUIDStringKey, .volumeIsBrowsableKey, .volumeIsLocalKey, .volumeIsInternalKey,
        .volumeIsReadOnlyKey, .volumeIsRootFileSystemKey,
    ]

    public func disks() -> [Disk] {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(Self.keys), options: [.skipHiddenVolumes]) ?? []
        var startup: [Disk] = []
        var external: [Disk] = []
        for volume in volumes {
            guard let values = try? volume.resourceValues(forKeys: Self.keys) else { continue }
            let isStartup = values.volumeIsRootFileSystem == true
            guard isStartup || Self.isExternalDisk(values, at: volume), let space = try? VolumeSpace(volume: volume).read(), space.total > 0
            else { continue }
            let disk = Disk(
                id: isStartup ? Disk.startupID : values.volumeUUIDString ?? volume.standardizedFileURL.path,
                name: values.volumeName ?? volume.lastPathComponent,
                root: volume.standardizedFileURL,
                space: space
            )
            if isStartup { startup.append(disk) } else { external.append(disk) }
        }
        return startup.isEmpty ? [] : startup + external.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A device you plugged in and can write to. A mounted disk image (a DMG) doesn't say whether it's internal, a
    /// network folder isn't local, and a Time Machine disk is macOS's to fill and clean.
    static func isExternalDisk(_ values: URLResourceValues, at root: URL) -> Bool {
        values.volumeIsInternal == false && values.volumeIsBrowsable == true && values.volumeIsLocal == true
            && values.volumeIsReadOnly != true && !isTimeMachine(root)
    }

    static func isTimeMachine(_ root: URL) -> Bool {
        ["Backups.backupdb", "backup_manifest.plist"].contains { FileInfo.exists(root.appendingPathComponent($0)) }
    }

    public func realLocation(of folder: URL) -> URL {
        // Only for what's on another disk: on the Mac itself the path stays as you gave it.
        guard let real = FileInfo.realPath(folder), real.hasPrefix("/Volumes/") else { return folder }
        return URL(fileURLWithPath: real, isDirectory: true)
    }

    @MainActor public func changes() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(forName: name, object: nil, queue: nil) { _ in continuation.yield() }
        }
        return stream
    }
}

/// What an external disk's top folders are, for scanning and for cleaning.
public enum ExternalDisk {
    /// macOS's own folders, on a disk another Mac starts from: never searched, never cleaned.
    static let systemFolders: Set<String> = [
        "System", "Library", "Applications", "private", "usr", "sbin",
    ]

    /// Where `url` really is on one of `disks`, as the folders under the disk's root. Nil when it's on none of them.
    /// The links in its parent are resolved, not its own, so a link is removed rather than followed.
    static func components(of url: URL, on disks: [URL]) -> [String]? {
        let item = url.standardizedFileURL
        guard !["", "/", ".", ".."].contains(item.lastPathComponent),
              let parent = FileInfo.realPath(item.deletingLastPathComponent())
        else { return nil }
        for disk in disks {
            guard let root = FileInfo.realPath(disk), root != "/", parent == root || parent.hasPrefix(root + "/") else { continue }
            return parent.dropFirst(root.count).split(separator: "/").map(String.init) + [item.lastPathComponent]
        }
        return nil
    }
}
