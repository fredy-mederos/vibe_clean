import CleanerApplication
import CleanerDomain
import Foundation

/// Linked git worktrees: extra checkouts of your repositories, which Claude Code, Codex, Cursor and Conductor make
/// for each task. Each one has its own build outputs, so together they get big.
///
/// Every worktree is listed with what it takes, and what's offered depends on what removing it would lose:
/// - Merged (everything committed is in the main branch, nothing uncommitted): removed whole with
///   `git worktree remove`. Safe when it also has no git-ignored files of its own and nothing has it open or used it
///   lately, otherwise Review.
/// - Not merged, but its commits stay on a branch and nothing is uncommitted: removed whole too, as Review, once it
///   hasn't been used for a while. A worktree in use keeps its folder.
/// - Otherwise its git-ignored build folders, if any; with none, it's listed as kept so you see what it takes.
/// Folders in a repository's `.claude/worktrees` that git doesn't know are offered for the Trash, as Review.
public struct WorktreesScanner: CleanupScanner {
    public let categoryID = "worktrees"
    public let title = "Git worktrees"
    public let symbol = "arrow.triangle.branch"
    /// Listed by last use, so the ones you haven't touched in a while come first.
    public var sortsByLastUsed: Bool { true }

    /// A worktree used more recently than this may still be open in a session or editor: a merged one is Review,
    /// and an unmerged one keeps its folder.
    let inUseWithin: TimeInterval

    public init(inUseWithin: TimeInterval = 2 * 86_400) {
        self.inUseWithin = inUseWithin
    }

    public func probes(in context: ScanContext) -> [ItemProbe] {
        guard context.runsSystemCommands else { return [] }
        let openFiles = OpenFiles.current()
        let folders = context.allProjects() + ProjectDiscovery.repositories(inLocations: context.projectLocations)
        let gitDirs = GitWorktrees.repositories(of: folders, home: context.home)
        let worktrees: [ItemProbe] = gitDirs.flatMap(GitWorktrees.linkedWorktrees(of:))
            .filter { (try? PathGuard.validate($0.path, home: context.home, externalDisks: context.externalDisks)) != nil }
            .map { entry in
                .one {
                    GitWorktrees.inspect(entry).map { item(for: $0, openBy: openFiles?.processes(using: $0.path) ?? []) }
                }
            }
        let leftovers: [ItemProbe] = GitWorktrees.leftovers(of: gitDirs)
            .filter { (try? PathGuard.validate($0.path, home: context.home, externalDisks: context.externalDisks)) != nil }
            .map { leftover in .one { item(for: leftover) } }
        return worktrees + leftovers
    }

    /// What's offered for a worktree: all of it when nothing would be lost, otherwise its build folders, otherwise
    /// nothing (listed as kept).
    /// - Parameter openBy: names of the processes that have something in it open.
    public func item(for info: WorktreeInfo, openBy: [String] = [], now: Date = Date()) -> CleanupItem {
        if info.canBeRemoved { return removal(of: info, openBy: openBy, now: now) }
        let recent = info.lastActivity.map { now.timeIntervalSince($0) < inUseWithin } ?? false
        if info.canBeRemovedKeepingCommits, !recent, openBy.isEmpty {
            var info = info
            if info.ownIgnoredFiles == nil {
                info.ownIgnoredFiles = GitWorktrees.ownIgnoredFiles(in: info.path, mainCheckout: info.mainCheckout)
            }
            return removal(of: info, now: now)
        }
        let whole = DirectorySize.reclaimableSize(of: info.path)
        if var item = buildFolders(of: info) {
            item.footprint = whole
            return item
        }
        return kept(info, size: whole)
    }

    /// The whole worktree, removed with git. Review when it isn't merged, has ignored files of its own, or may still
    /// be open.
    func removal(of info: WorktreeInfo, openBy: [String] = [], now: Date = Date()) -> CleanupItem {
        let base = info.base ?? "main"
        var reason: String
        var details: [String]
        var cost: String
        var costLevel: CostLevel
        if info.isMerged {
            let merged = switch info.merge {
            case .rebased?: "Its commits were rebased into \(base)"
            case .squashed?: "Its commits were squashed into \(base)"
            case .sameFiles?: "\(base) has the same version of every file it changed"
            case .contained?, nil: "Everything committed in it is in \(base)"
            }
            reason = "\(info.summary). \(merged), and nothing is uncommitted."
            details = ["Merged into \(base)"]
            cost = "Its build outputs and other ignored files go with it"
            costLevel = .rebuild
        } else {
            let keeper = info.commitsKeptOn ?? base
            let commits = ProjectFacts.count(info.unmergedCommits, "commit")
            let are = info.unmergedCommits == 1 ? "isn't" : "aren't"
            let they = info.unmergedCommits == 1 ? "it stays" : "they stay"
            reason = "\(info.summary). \(info.unmergedCommits == 0 ? "Its changes \(are) in \(base)" : "\(commits) \(are) in \(base)"), "
                + "but \(they) on \(keeper), and nothing is uncommitted. It wasn't used in the last \(Int(inUseWithin / 86_400)) days."
            details = ["\(commits) not in \(base)", "kept on \(keeper)"]
            cost = "The folder goes; its \(commits) \(info.unmergedCommits == 1 ? "stays" : "stay") on \(keeper)"
            costLevel = .loseOption
        }

        let lastUsed = info.lastActivity.flatMap { now.timeIntervalSince($0) < inUseWithin ? $0 : nil }
        if !openBy.isEmpty {
            reason += " It's open right now in \(Self.list(openBy, limit: 3))."
            details.append("open in \(openBy[0])")
            cost = "\(Self.list(openBy, limit: 3)) loses the folder it has open"
            costLevel = .loseOption
        } else if let lastUsed {
            reason += " It was used \(lastUsed.formatted(.relative(presentation: .named))), so a session or editor may still have it open."
            cost = "If a session or editor still has it open, it loses its folder"
            costLevel = .loseOption
        }
        if let own = info.ownIgnoredFiles {
            if !own.isEmpty {
                let files = ProjectFacts.count(own.count, "file")
                reason += " It also has \(files) git ignores that the main checkout doesn't have (\(Self.list(own, limit: 2))), "
                    + "and removing it deletes them."
                details.append("\(files) only it has")
                cost = "\(files) only it has \(own.count == 1 ? "is" : "are") deleted with it"
                costLevel = .dataLoss
            }
        } else {
            reason += " Its git-ignored files couldn't all be compared with the main checkout, so check them first."
            cost = "Ignored files only it has are deleted with it"
            costLevel = .dataLoss
        }
        let isSafe = info.isMerged && openBy.isEmpty && lastUsed == nil && info.ownIgnoredFiles?.isEmpty == true
        return CleanupItem(
            id: "worktree:\(info.path.path)",
            title: info.name,
            detail: details.joined(separator: " · "),
            size: DirectorySize.reclaimableSize(of: info.path),
            safety: isSafe ? .safe : .review,
            action: .removeWorktree(gitDir: info.gitDir, worktree: info.path, head: info.head),
            reason: reason,
            cost: cost,
            costLevel: costLevel,
            afterCleaning: info.branch.map { "Removed with git worktree remove. The branch \($0) stays, and git worktree add brings the folder back." }
                ?? (info.isMerged ? "Removed with git worktree remove. Its commits stay in \(base)."
                    : "Removed with git worktree remove. Its commits stay on \(info.commitsKeptOn ?? base)."),
            revealURL: info.path,
            lastUsed: info.lastActivity,
            worktree: info
        )
    }

    /// A worktree with nothing to offer: listed with what it takes and why it stays.
    func kept(_ info: WorktreeInfo, size: Int64) -> CleanupItem {
        CleanupItem(
            id: "worktree-kept:\(info.path.path)",
            title: info.name,
            detail: "Kept · \(info.keptSummary)",
            size: size,
            safety: .review,
            action: .keep,
            reason: "\(info.summary). It stays because \(info.keptBecause), and it has no build folders git ignores to clean.",
            revealURL: info.path,
            lastUsed: info.lastActivity,
            worktree: info
        )
    }

    /// A folder in a repository's worktrees folder that git doesn't list: moved to the Trash, as Review.
    public func item(for leftover: GitWorktrees.Leftover) -> CleanupItem {
        var info = WorktreeInfo(
            path: leftover.path,
            gitDir: leftover.gitDir,
            repositoryName: GitWorktrees.repositoryName(of: leftover.gitDir),
            tool: GitWorktrees.tool(for: leftover.path),
            head: ""
        )
        info.isLeftover = true
        let children = FileInfo.childNames(of: leftover.path)
        info.lastActivity = ([leftover.path] + children.map { leftover.path.appendingPathComponent($0) })
            .compactMap(FileInfo.modificationDate).max()
        let what = FileInfo.isDirectory(leftover.path.appendingPathComponent(".git"))
            ? "It's a separate clone, with a git folder of its own"
            : children.contains(".git") ? "Its link to git points to a worktree git no longer has" : "It has no git at all"
        return CleanupItem(
            id: "worktree-leftover:\(leftover.path.path)",
            title: leftover.path.lastPathComponent,
            detail: "Not a git worktree anymore",
            size: DirectorySize.reclaimableSize(of: leftover.path),
            safety: .review,
            action: .moveToTrash([leftover.path]),
            reason: "A folder among \(info.repositoryName)'s worktrees that git doesn't list as one. \(what), "
                + "so git can't tell whether its work is saved elsewhere.",
            cost: "Anything only it has is in the Trash until you empty it",
            costLevel: .loseOption,
            afterCleaning: "Moved to the Trash: put it back from there if you need it.",
            revealURL: leftover.path,
            lastUsed: info.lastActivity,
            worktree: info
        )
    }

    /// "a, b and 3 more".
    static func list(_ names: [String], limit: Int) -> String {
        let shown = Array(names.prefix(limit))
        if names.count > limit { return shown.joined(separator: ", ") + " and \(names.count - limit) more" }
        guard let last = shown.last, shown.count > 1 else { return shown.first ?? "" }
        return shown.dropLast().joined(separator: ", ") + " and " + last
    }

    /// A worktree that's kept: only its build folders that git ignores, as for any project.
    func buildFolders(of info: WorktreeInfo) -> CleanupItem? {
        guard let folders = ProjectsScanner.BuildFolders(in: info.path, runsGit: true), folders.checkedWithGit else { return nil }
        return CleanupItem(
            id: "worktree-build:\(info.path.path)",
            title: info.name,
            detail: "Build folders only · \(info.keptSummary)",
            size: DirectorySize.reclaimableSize(of: folders.urls),
            safety: .safe,
            action: .removePaths(folders.urls),
            reason: "Build outputs (\(folders.kinds)) in this \(info.repositoryName) worktree, all ignored by git. "
                + "The worktree itself stays because \(info.keptBecause).",
            cost: folders.cost(of: "this worktree"),
            costLevel: folders.costLevel,
            afterCleaning: "Build tools recreate these the next time you build. The worktree, its commits and its changes stay.",
            revealURL: info.path,
            lastUsed: info.lastActivity,
            worktree: info,
            checkedWithGit: true,
            skipped: folders.skipped
        )
    }
}
