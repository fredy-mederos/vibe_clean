import CleanerApplication
import CleanerDomain
import Foundation

/// Last line of defence before anything is deleted: only paths deep inside the home folder,
/// and never the well-known folders themselves. When cleaning is given your own temp folder, what's inside it too, and
/// when it's given the external disks connected now, what's inside their folders.
public enum PathGuard {
    public enum Violation: Error, LocalizedError, Equatable {
        case outsideHome(String)
        case tooShallow(String)
        case protected(String)

        public var errorDescription: String? {
            switch self {
            case .outsideHome(let path): "Refused to delete \(path): it is outside your home folder and the connected disks."
            case .tooShallow(let path): "Refused to delete \(path): it is a top-level folder."
            case .protected(let path): "Refused to delete \(path): it is a protected folder."
            }
        }
    }

    static let protectedRelativePaths: Set<String> = [
        "Library/Caches", "Library/Application Support", "Library/Developer", "Library/Logs",
        "Library/Preferences", "Library/Containers", "Library/Group Containers", "Library/Mobile Documents",
        "Library/CloudStorage", "Library/Mail", "Library/Messages", "Library/Keychains", "Library/Android",
        "Library/pnpm", "Library/Developer/Xcode", "Library/Developer/CoreSimulator",
        "Documents/projects", ".gradle/caches", ".gradle/wrapper", ".android/avd",
    ]

    /// - Parameter toTrash: it can still be put back, so a file (not a folder) at the top of an external disk may go.
    public static func validate(
        _ url: URL, home: URL, temporaryDirectory: URL? = nil, externalDisks: [URL] = [], toTrash: Bool = false
    ) throws {
        if let temporaryDirectory, isInside(url, temporaryDirectory) { return }
        if let components = ExternalDisk.components(of: url, on: externalDisks) {
            return try validate(url, components: components, toTrash: toTrash)
        }
        let path = url.standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        guard path.hasPrefix(homePath + "/") else { throw Violation.outsideHome(path) }
        let relative = String(path.dropFirst(homePath.count + 1))
        guard relative.split(separator: "/").count >= 2 else { throw Violation.tooShallow(path) }
        guard !protectedRelativePaths.contains(relative) else { throw Violation.protected(path) }
    }

    /// The same rule on an external disk: never a top-level folder, nor macOS's own or hidden ones (its Trash).
    private static func validate(_ url: URL, components: [String], toTrash: Bool) throws {
        let path = url.standardizedFileURL.path
        guard !ExternalDisk.systemFolders.contains(components[0]), !components[0].hasPrefix(".") else {
            throw Violation.protected(path)
        }
        // A disk another Mac starts from has home folders in Users.
        let minimum = components[0] == "Users" ? 4 : 2
        let isLooseFile = toTrash && components.count == 1 && FileInfo.exists(url) && !FileInfo.isDirectory(url)
        guard components.count >= minimum || isLooseFile else { throw Violation.tooShallow(path) }
    }

    /// Whether `url` is inside `folder`, not the folder itself. Compares real paths (/var is a link to
    /// /private/var) but resolves only the parent, so a link inside is removed rather than followed.
    static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let item = url.standardizedFileURL
        guard !["", "/", ".", ".."].contains(item.lastPathComponent),
              let parent = FileInfo.realPath(item.deletingLastPathComponent()),
              let root = FileInfo.realPath(folder), root != "/"
        else { return false }
        return parent == root || parent.hasPrefix(root + "/")
    }
}


public struct Cleaner: ItemCleaning {
    public var home: URL
    /// Your own temp folder, whose contents may be removed too. Nil allows only paths in home.
    public var temporaryDirectory: URL?
    /// Where the external disks connected now are mounted: asked again for each item, as one may have been unplugged.
    public var externalDisks: @Sendable () -> [URL]
    /// How files are moved to the Trash. Replaced in tests so they never touch the real Trash.
    public var trash: @Sendable (URL) throws -> Void

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        temporaryDirectory: URL? = nil,
        trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
        externalDisks: @escaping @Sendable () -> [URL] = { [] }
    ) {
        self.home = home
        self.temporaryDirectory = temporaryDirectory
        self.externalDisks = externalDisks
        self.trash = trash
    }

    /// Cleans one item. Blocking: call it off the main thread.
    public func clean(_ item: CleanupItem) -> CleanupOutcome {
        do {
            let disks = externalDisks()
            switch item.action {
            case .removePaths(let urls):
                // Validate everything first so an item is never half-deleted because of a bad path.
                for url in urls { try PathGuard.validate(url, home: home, temporaryDirectory: temporaryDirectory, externalDisks: disks) }
                var failures: [String] = []
                for url in urls where FileInfo.exists(url) || isSymlink(url) {
                    do {
                        try FileManager.default.removeItem(at: url)
                    } catch {
                        failures.append(url.lastPathComponent)
                    }
                }
                if !failures.isEmpty {
                    return CleanupOutcome(item: item, error: "Couldn't remove everything in \(failures.joined(separator: ", ")).")
                }
            case .moveToTrash(let urls):
                for url in urls { try PathGuard.validate(url, home: home, externalDisks: disks, toTrash: true) }
                var failures: [String] = []
                for url in urls where FileInfo.exists(url) {
                    do {
                        try trash(url)
                    } catch {
                        failures.append(url.lastPathComponent)
                    }
                }
                if !failures.isEmpty {
                    return CleanupOutcome(item: item, error: "Couldn't move \(failures.joined(separator: ", ")) to the Trash.")
                }
            case .removeWorktree(let gitDir, let worktree, let head):
                try PathGuard.validate(worktree, home: home, externalDisks: disks)
                if let error = GitWorktrees.remove(worktree, gitDir: gitDir, head: head) {
                    return CleanupOutcome(item: item, error: error)
                }
            case .command(let executable, let arguments):
                let output = try CommandRunner.run(executable, arguments, timeout: 600)
                if output.status != 0 {
                    let message = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    return CleanupOutcome(item: item, error: message.isEmpty ? "The command failed (\(output.status))." : message)
                }
            case .keep:
                return CleanupOutcome(item: item, error: "It's kept: nothing was cleaned.")
            }
            return CleanupOutcome(item: item, error: nil)
        } catch {
            return CleanupOutcome(item: item, error: error.localizedDescription)
        }
    }

    private func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }
}
