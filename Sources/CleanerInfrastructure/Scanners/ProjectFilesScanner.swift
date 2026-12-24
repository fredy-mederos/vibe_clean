import CleanerApplication
import CleanerDomain
import Foundation

/// What your project folders hold besides what the other categories list: sources, assets, renders you keep.
/// One kept line for each folder in a project location, so "Everything else" doesn't hide them. The engine takes
/// the build folders, worktrees and big files listed elsewhere out of each line.
public struct ProjectFilesScanner: CleanupScanner {
    public let categoryID = DiskBreakdown.projectFilesCategoryID
    public let title = "Your projects' files"
    public let symbol = "folder"

    public init() {}

    public func probes(in context: ScanContext) -> [ItemProbe] {
        context.projectLocations.filter(FileInfo.isDirectory).flatMap { location in
            FileInfo.subdirectories(of: location).map { folder in
                .one { Self.item(for: folder, in: location, home: context.home) }
            }
        }
    }

    static func item(for folder: URL, in location: URL, home: URL) -> CleanupItem? {
        // All the disk the folder takes, clones it shares with a worktree included: the worktree's own line counts
        // only what deleting it frees.
        let size = DirectorySize.measure([folder], sharingOnce: true).bytes
        guard size > 0 else { return nil }
        return CleanupItem(
            id: "sources:\(folder.standardizedFileURL.path)",
            title: folder.lastPathComponent,
            detail: "Kept · in \(PathFormat.abbreviated(location, home: home))",
            size: size,
            safety: .personal,
            action: .keep,
            reason: "What this folder holds besides the build folders, worktrees and big files listed in other "
                + "categories: sources, assets, and renders or exports you keep.",
            cost: "Your own work: what isn't pushed or backed up elsewhere can't be recovered",
            costLevel: .dataLoss,
            afterCleaning: "Your own work: move what you don't need to the Trash from Finder, or archive it elsewhere.",
            revealURL: folder,
            lastUsed: FileInfo.modificationDate(folder),
            dateKind: .modified,
            measuredFolders: [folder]
        )
    }
}
