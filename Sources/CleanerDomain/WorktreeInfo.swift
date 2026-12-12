import Foundation

/// A linked git worktree: an extra checkout of a repository made with `git worktree add`. Claude Code, Codex,
/// Cursor and Conductor make one per task, each with its own build outputs, so they add up quickly.
public struct WorktreeInfo: Sendable, Hashable, Codable {
    /// How everything committed in a worktree got into the base branch.
    public enum Merge: Sendable, Hashable, Codable {
        /// Its commit is in the base branch's history: merged, fast-forwarded, or nothing new was committed.
        case contained
        /// Every commit has a twin in the base branch with the same changes (rebased or cherry-picked).
        case rebased
        /// One commit in the base branch has all its changes together (squash merge).
        case squashed
        /// The base branch has the exact version of every file it changed.
        case sameFiles
    }

    public var path: URL
    /// The repository's git folder, shared by all its worktrees (usually the main checkout's `.git`).
    public var gitDir: URL
    /// The main checkout's folder name.
    public var repositoryName: String
    /// The app that made it, when its location says so ("Claude Code", "Codex"...).
    public var tool: String?
    public var head: String
    /// Short branch name; nil when HEAD is detached.
    public var branch: String?
    /// For a detached HEAD that isn't in the base branch: a branch or tag that has its commits.
    public var containingRef: String?
    /// A folder in a tool's worktrees folder that git no longer lists as a worktree of the repository.
    public var isLeftover = false
    /// The branch it's compared with, like "main" or "origin/develop"; nil when the repository has none.
    public var base: String?
    /// How its commits got into `base`; nil when some aren't there.
    public var merge: Merge?
    /// Commits not in `base`, not counting merge commits.
    public var unmergedCommits = 0
    /// Files git shows as changed or untracked. Ignored files (build outputs) don't count.
    public var uncommitted: [String] = []
    public var isLocked = false
    public var hasSubmodules = false
    /// When it was last worked in: commits and checkouts, or editing a file that's still uncommitted.
    public var lastActivity: Date?
    /// Files git ignores that only this worktree has, biggest first: not build outputs or editor state, and not
    /// copies of the main checkout's files. Removing the worktree deletes them. Only checked for merged worktrees;
    /// nil when they weren't or couldn't be.
    public var ownIgnoredFiles: [String]?

    public init(
        path: URL,
        gitDir: URL,
        repositoryName: String,
        tool: String? = nil,
        head: String,
        branch: String? = nil,
        containingRef: String? = nil,
        isLeftover: Bool = false,
        base: String? = nil,
        merge: Merge? = nil,
        unmergedCommits: Int = 0,
        uncommitted: [String] = [],
        isLocked: Bool = false,
        hasSubmodules: Bool = false,
        lastActivity: Date? = nil,
        ownIgnoredFiles: [String]? = nil
    ) {
        self.path = path
        self.gitDir = gitDir
        self.repositoryName = repositoryName
        self.tool = tool
        self.head = head
        self.branch = branch
        self.containingRef = containingRef
        self.isLeftover = isLeftover
        self.base = base
        self.merge = merge
        self.unmergedCommits = unmergedCommits
        self.uncommitted = uncommitted
        self.isLocked = isLocked
        self.hasSubmodules = hasSubmodules
        self.lastActivity = lastActivity
        self.ownIgnoredFiles = ownIgnoredFiles
    }

    /// Nothing in it is lost by removing it: its commits are in the base branch and nothing is uncommitted.
    public var isMerged: Bool { merge != nil && uncommitted.isEmpty }

    /// Merged, and `git worktree remove` takes it: it isn't locked and has no submodules (git refuses those).
    public var canBeRemoved: Bool { isMerged && !isLocked && !hasSubmodules }

    /// Where its commits stay when the folder is removed: its branch, or a branch or tag that has a detached
    /// HEAD's commits. Nil when they'd be left without a name.
    public var commitsKeptOn: String? { branch ?? containingRef }

    /// The repository's main checkout, when the shared git folder is a `.git` folder in it.
    public var mainCheckout: URL? {
        gitDir.lastPathComponent == ".git" ? gitDir.deletingLastPathComponent() : nil
    }

    /// Not merged, but removing it loses no commit and nothing uncommitted: they stay on `commitsKeptOn`.
    public var canBeRemovedKeepingCommits: Bool {
        !isMerged && !isLeftover && uncommitted.isEmpty && commitsKeptOn != nil && !isLocked && !hasSubmodules
    }

    /// How it's listed: its folder name, or the branch when the app names folders after the repository
    /// (Codex: `<id>/<repository>`) or with random ids (Cursor).
    public var name: String {
        let folder = path.lastPathComponent
        if folder == repositoryName {
            return branch ?? "\(folder) (\(path.deletingLastPathComponent().lastPathComponent))"
        }
        return tool == "Cursor" ? branch ?? folder : folder
    }

    /// "Codex worktree of pokequiz, detached at 0c2d760".
    public var summary: String {
        let kind = tool.map { "\($0) worktree" } ?? "Worktree"
        let at = branch.map { "on \($0)" } ?? "detached at \(head.prefix(7))"
        return "\(kind) of \(repositoryName), \(at)"
    }

    /// What keeps it, for list rows: "2 uncommitted changes, 1 commit not in main".
    public var keptSummary: String {
        keptParts.map(\.short).joined(separator: ", ")
    }

    /// What keeps it, to finish "The worktree stays because …": "it has 1 uncommitted change (Notes.md)".
    public var keptBecause: String {
        let clauses = keptParts.map(\.long)
        guard let last = clauses.last else { return "it isn't merged" }
        return clauses.count == 1 ? last : clauses.dropLast().joined(separator: ", ") + " and " + last
    }

    private var keptParts: [(short: String, long: String)] {
        var parts: [(String, String)] = []
        if !uncommitted.isEmpty {
            let count = uncommitted.count == 1 ? "1 uncommitted change" : "\(uncommitted.count) uncommitted changes"
            let names = uncommitted.prefix(2).joined(separator: ", ") + (uncommitted.count > 2 ? " and \(uncommitted.count - 2) more" : "")
            parts.append((count, "it has \(count) (\(names))"))
        }
        if merge == nil {
            if let base {
                let onNoBranch = branch == nil && containingRef == nil
                switch unmergedCommits {
                case 0: parts.append(("changes not in \(base)", "its changes aren't in \(base)"))
                case 1: parts.append(("1 commit not in \(base)", "1 commit isn't in \(base)"))
                default: parts.append(("\(unmergedCommits) commits not in \(base)", "\(unmergedCommits) commits aren't in \(base)"))
                }
                if onNoBranch, unmergedCommits > 0 {
                    parts[parts.count - 1].0 += ", on no branch"
                    parts[parts.count - 1].1 += " or on any branch"
                }
            } else {
                parts.append(("no main branch", "the repository has no main branch to compare it with"))
            }
        }
        if isLocked { parts.append(("locked", "it's locked with git worktree lock")) }
        if hasSubmodules { parts.append(("has submodules", "it has submodules, which git worktree remove won't take")) }
        return parts
    }
}
