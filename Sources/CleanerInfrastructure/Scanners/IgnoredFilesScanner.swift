import CleanerApplication
import CleanerDomain
import Foundation

/// Big folders git ignores in your projects that aren't build outputs: renders, exported videos, screenshots,
/// drafts. They aren't on GitHub, so cleaning moves them to the Trash. Build folders are left to the projects'
/// own category and worktrees (in hidden folders) to theirs.
public struct IgnoredFilesScanner: CleanupScanner {
    public let categoryID = "ignored"
    public let title = "Files git doesn't keep"
    public let symbol = "eye.slash"

    /// Ignored folders smaller than this aren't listed.
    let minimumSize: Int64

    public init(minimumSize: Int64 = 200_000_000) {
        self.minimumSize = minimumSize
    }

    /// Folder names the other categories own: build outputs, dependencies and the tools' own folders.
    static let skippedNames: Set<String> = Set(ProjectArtifacts.rules.map(\.folderName))
        .union(["node_modules", "Pods", "DerivedData", "build", "Carthage", "target", "xcuserdata", "Packages"])

    public func probes(in context: ScanContext) -> [ItemProbe] {
        guard context.runsSystemCommands else { return [] }
        var roots: [String: URL] = [:]
        for project in context.allProjects() {
            guard let dotGit = GitWorktrees.dotGit(containing: project, home: context.home) else { continue }
            let root = dotGit.deletingLastPathComponent().standardizedFileURL
            roots[root.path] = root
        }
        return roots.values.sorted { $0.path < $1.path }.map { root in
            ItemProbe { Self.ignoredFolders(in: root).compactMap { item(for: $0, in: root, context: context) } }
        }
    }

    /// The top folders git ignores in a repository, without hidden ones or the ones other categories own.
    static func ignoredFolders(in root: URL) -> [URL] {
        guard let output = try? CommandRunner.run(
            "/usr/bin/git", ["-C", root.path, "ls-files", "--others", "--ignored", "--exclude-standard", "--directory", "-z"],
            timeout: 30
        ), output.status == 0 else { return [] }
        return output.stdout.split(separator: "\0").compactMap { entry in
            guard entry.hasSuffix("/") else { return nil }
            let components = entry.split(separator: "/").map(String.init)
            guard !components.contains(where: { $0.hasPrefix(".") || skippedNames.contains($0) }) else { return nil }
            return root.appendingPathComponent(String(entry.dropLast()), isDirectory: true)
        }
    }

    func item(for folder: URL, in root: URL, context: ScanContext) -> CleanupItem? {
        let contents = MediaMix.measure(folder)
        guard contents.total >= minimumSize else { return nil }
        let relative = String(folder.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
        let repository = root.lastPathComponent
        let kind = contents.mainKind
        var reason = "\(kind.map { "Mostly \($0.plural)" } ?? "Files") that git ignores in \(repository), so they aren't on GitHub. "
        if let rerender = Self.remakeHint(folder) {
            reason += rerender
        } else {
            reason += "If a script makes them, like a render or an export, you can make them again; otherwise this may be the only copy."
        }
        return CleanupItem(
            id: "ignored:\(folder.path)",
            title: relative,
            detail: "\(kind?.label ?? "Ignored folder") · \(PathFormat.abbreviated(root, home: context.home))",
            size: contents.total,
            safety: .personal,
            action: .moveToTrash([folder]),
            reason: reason,
            cost: LargeFilesScanner.trashCost,
            afterCleaning: LargeFilesScanner.trashAfterCleaning,
            revealURL: folder,
            lastUsed: contents.newest,
            dateKind: .modified
        )
    }

    /// Remotion writes renders to `out/` next to its `package.json`.
    static func remakeHint(_ folder: URL) -> String? {
        guard folder.lastPathComponent == "out",
              let package = try? String(contentsOf: folder.deletingLastPathComponent().appendingPathComponent("package.json"), encoding: .utf8),
              package.contains("\"remotion\"") || package.contains("@remotion/")
        else { return nil }
        return "They're Remotion renders: npx remotion render makes them again."
    }
}

/// What a folder holds, by kind of file.
struct MediaMix {
    enum Kind: String, CaseIterable {
        case video, image, audio, model3D, archive

        static let extensions: [Kind: Set<String>] = [
            .video: ["mov", "mp4", "m4v", "mkv", "avi", "webm", "prores"],
            .image: ["png", "jpg", "jpeg", "heic", "gif", "webp", "tif", "tiff", "psd", "exr", "bmp", "svg"],
            .audio: ["wav", "aif", "aiff", "mp3", "m4a", "flac", "caf", "ogg", "aac"],
            .model3D: ["blend", "blend1", "fbx", "obj", "glb", "gltf", "usdz", "usd", "usda", "usdc", "abc", "stl"],
            .archive: ["zip", "tar", "gz", "tgz", "xz", "7z", "rar", "dmg"],
        ]

        static func of(_ ext: String) -> Kind? {
            let ext = ext.lowercased()
            return allCases.first { extensions[$0]?.contains(ext) == true }
        }

        var label: String {
            switch self {
            case .video: "Videos"
            case .image: "Images"
            case .audio: "Audio"
            case .model3D: "3D files"
            case .archive: "Archives"
            }
        }

        var plural: String {
            switch self {
            case .video: "videos"
            case .image: "images"
            case .audio: "audio files"
            case .model3D: "3D files"
            case .archive: "archives"
            }
        }
    }

    var total: Int64 = 0
    var byKind: [Kind: Int64] = [:]
    var newest: Date?

    /// The kind that makes up at least half of it, if one does.
    var mainKind: Kind? {
        guard total > 0, let (kind, bytes) = byKind.max(by: { $0.value < $1.value }), bytes * 2 >= total else { return nil }
        return kind
    }

    /// Walks the folder once, as `DirectorySize` counts it: hard links once, no symlinks, one volume.
    static func measure(_ folder: URL) -> MediaMix {
        var mix = MediaMix()
        var cPaths: [UnsafeMutablePointer<CChar>?] = [strdup(folder.path), nil]
        defer { cPaths.forEach { free($0) } }
        guard let fts = fts_open(&cPaths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return mix }
        defer { fts_close(fts) }
        var seen = Set<UInt64>()
        while let entry = fts_read(fts) {
            guard Int32(entry.pointee.fts_info) == FTS_F, let stat = entry.pointee.fts_statp?.pointee else { continue }
            if stat.st_nlink > 1, !seen.insert(UInt64(stat.st_ino)).inserted { continue }
            let bytes = DirectorySize.reclaimableBytes(ofFile: entry.pointee.fts_path, blocks: Int64(stat.st_blocks) * 512)
            mix.total += bytes
            let path = String(cString: entry.pointee.fts_path)
            if let kind = Kind.of((path as NSString).pathExtension) { mix.byKind[kind, default: 0] += bytes }
            let modified = Date(timeIntervalSince1970: TimeInterval(stat.st_mtimespec.tv_sec))
            mix.newest = max(mix.newest ?? modified, modified)
        }
        return mix
    }
}
