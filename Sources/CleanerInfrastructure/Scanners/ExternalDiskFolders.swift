import CleanerApplication
import CleanerDomain
import Foundation

/// An external disk's top folders that hold no project location, and its Trash, for Other data: listed for the space
/// they take, never cleaned here. Projects on the disk, and big files anywhere on it, have their own categories.
struct ExternalDiskFolders {
    let disk: URL
    let context: ScanContext

    /// What macOS keeps at the top of every disk, for itself.
    static let macOSFolders: Set<String> = [
        ".Spotlight-V100", ".DocumentRevisions-V100", ".fseventsd", ".TemporaryItems", ".Trashes", ".PKInstallSandboxManager",
    ]

    /// The top folders to name. A project location, and the folders right inside one, are Your projects' files.
    var folders: [URL] {
        let locations = Set(context.projectLocations.map(\.standardizedFileURL.path))
        return FileInfo.subdirectories(of: disk).filter { folder in
            !Self.macOSFolders.contains(folder.lastPathComponent)
                && !locations.contains(folder.standardizedFileURL.path)
                && !locations.contains(disk.standardizedFileURL.path)
        }
    }

    /// Your own Trash on this disk: what you move to the Trash stays on the disk it was on.
    var trash: URL { disk.appendingPathComponent(".Trashes/\(getuid())", isDirectory: true) }

    func items(measurer: any FolderMeasuring, lineMinimum: Int64) -> [CleanupItem] {
        let hasTrash = FileInfo.isDirectory(trash)
        let places = folders + (hasTrash ? [trash] : [])
        guard !places.isEmpty else { return [] }
        let sizes = zip(places, measurer.measure(places)).map(Self.measuredHere)
        var items: [CleanupItem] = []
        var smaller: [FolderSize] = []
        for (folder, size) in zip(places, sizes) {
            if folder == trash {
                if size.bytes > 0 { items.append(item(id: "trash", title: "Trash", folders: [folder], sizes: [size], reason: Self.trashReason)) }
            } else if !size.closed, size.bytes < lineMinimum {
                smaller.append(size)
            } else {
                items.append(item(id: folder.lastPathComponent, title: folder.lastPathComponent, folders: [folder], sizes: [size], reason: Self.reason))
            }
        }
        if smaller.contains(where: { $0.bytes > 0 }) {
            let folders = smaller.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
            var line = item(id: "//smaller", title: "Smaller folders on \(disk.lastPathComponent)", folders: folders, sizes: smaller, reason: Self.reason)
            line.detail = "\(folders.count) folders under \(ByteFormat.short(lineMinimum)) · kept"
            line.revealURL = disk
            items.append(line)
        }
        return items
    }

    static let reason = "A folder on this disk without projects: your documents, media or backups. "
        + "What other lines list inside it, like big files, is taken out."
    static let trashReason = "What you moved to the Trash from this disk: it still takes space on it until you empty the Trash."

    /// Without the helper's Full Disk Access, an ordinary folder on an external disk can still be measured here. A
    /// Photos library can't: opening one makes macOS ask, and wait for the answer.
    private static func measuredHere(_ folder: URL, _ size: FolderSize) -> FolderSize {
        guard size.closed, folder.pathExtension != "photoslibrary",
              (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
        else { return size }
        let measured = DirectorySize.measure([folder], sharingOnce: true)
        return FolderSize(path: folder.path, bytes: measured.bytes, unreadableFolders: measured.unreadableFolders, closed: false)
    }

    private func item(id: String, title: String, folders: [URL], sizes: [FolderSize], reason: String) -> CleanupItem {
        let coverage: Coverage? = sizes.allSatisfy(\.closed) ? .unreadable
            : (sizes.contains { $0.closed || $0.unreadableFolders > 0 } ? .partial : nil)
        let isTrash = folders == [trash]
        let detail = switch coverage {
        case .unreadable: "Can't measure · macOS keeps it private"
        case .partial: "At least this · macOS keeps part of it private"
        case nil: "Kept · on \(disk.lastPathComponent)"
        }
        return CleanupItem(
            id: "other.disk:\(disk.standardizedFileURL.path)/\(id)",
            title: title,
            detail: detail,
            size: sizes.reduce(0) { $0 + $1.bytes },
            safety: .personal,
            action: .keep,
            reason: reason,
            cost: "Your own files: what isn't backed up elsewhere can't be recovered",
            costLevel: .dataLoss,
            afterCleaning: isTrash ? "Empty the Trash in Finder to free it." : "Your own files: move what you don't need to the Trash from Finder.",
            revealURL: folders.first,
            lastUsed: folders.count == 1 && !isTrash ? FileInfo.modificationDate(folders[0]) : nil,
            dateKind: .modified,
            measuredFolders: folders,
            coverage: coverage
        )
    }
}
