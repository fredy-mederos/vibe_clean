import Foundation

/// How much judgment an item needs before cleaning it.
public enum Safety: String, Sendable, Codable, Hashable {
    /// Regenerated automatically by the owning tool. The only cost is a slower next build or a re-download.
    case safe
    /// Probably not needed, but you may want to keep some of it (old OS symbols, old IDE versions, downloaded deps).
    case review
    /// Your own files (large videos, installers, downloads). Only ever moved to the Trash.
    case personal
}

/// What cleaning an item actually does.
public enum CleanupAction: Sendable, Hashable, Codable {
    /// Permanently remove these files or folders.
    case removePaths([URL])
    /// Run a tool's own cleanup command (preferred when one exists, e.g. `xcrun simctl delete unavailable`).
    case command(executable: String, arguments: [String])
    /// Move to the Trash so you can still change your mind. Used for your own files.
    case moveToTrash([URL])
    /// Remove a linked git worktree with `git worktree remove`, if it's still on the commit that was scanned.
    /// Git refuses when files changed since; the branch stays. `gitDir` is the repository's shared git folder.
    case removeWorktree(gitDir: URL, worktree: URL, head: String)
    /// Nothing: the item is listed so you see the space it takes, and it's never cleaned. Simulator runtimes you
    /// keep, or a worktree holding work that exists nowhere else.
    case keep

    public var movesToTrash: Bool {
        if case .moveToTrash = self { return true }
        return false
    }

    public var removesWorktree: Bool {
        if case .removeWorktree = self { return true }
        return false
    }

    /// The files or folders it deletes or moves to the Trash. Empty for commands, worktrees and kept items.
    public var paths: [URL] {
        switch self {
        case .removePaths(let urls), .moveToTrash(let urls): urls
        case .command, .removeWorktree, .keep: []
        }
    }
}

/// What cleaning an item costs you, from cheapest to most serious.
public enum CostLevel: Int, Sendable, Hashable, Comparable, CaseIterable, Codable {
    /// Recreated locally; the next build is slower.
    case rebuild
    /// Fetched again from the network when needed.
    case redownload
    /// No data is lost, but you lose a possibility (rolling back, re-exporting a build, an old IDE's settings).
    case loseOption
    /// The contents can't be recovered.
    case dataLoss

    public static func < (lhs: CostLevel, rhs: CostLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    public var label: String {
        switch self {
        case .rebuild: "Rebuild"
        case .redownload: "Re-download"
        case .loseOption: "Lose an option"
        case .dataLoss: "Data loss"
        }
    }
}

/// What `CleanupItem.lastUsed` means for this item, for display ("used 2 days ago", "added 3 months ago").
public enum DateKind: String, Sendable, Hashable, Codable {
    case used, opened, added, modified

    public var label: String {
        switch self {
        case .used: "used"
        case .opened: "opened"
        case .added: "added"
        case .modified: "changed"
        }
    }
}

/// Something that should not be running while an item is cleaned (Xcode, Android Studio, the Gradle daemon...).
public struct Blocker: Sendable, Hashable, Codable {
    public var name: String
    public var bundleIDs: [String]
    /// Matched with `pgrep -f` for things that are not regular apps.
    public var processPattern: String?

    public init(name: String, bundleIDs: [String] = [], processPattern: String? = nil) {
        self.name = name
        self.bundleIDs = bundleIDs
        self.processPattern = processPattern
    }

    public static let xcode = Blocker(name: "Xcode", bundleIDs: ["com.apple.dt.Xcode"])
    public static let simulator = Blocker(name: "Simulator", bundleIDs: ["com.apple.iphonesimulator"])
    public static let androidStudio = Blocker(name: "Android Studio", bundleIDs: ["com.google.android.studio", "com.google.android.studio-EAP"])
    public static let gradleDaemon = Blocker(name: "Gradle daemon", processPattern: "GradleDaemon")
    public static let androidEmulator = Blocker(name: "Android Emulator", processPattern: "qemu-system")
    public static let vsCode = Blocker(name: "VS Code", bundleIDs: ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"])
    public static let instruments = Blocker(name: "Instruments", bundleIDs: ["com.apple.dt.Instruments"], processPattern: "xctrace")
    /// A render in progress: Remotion's headless browser and compositor run from folders named remotion.
    public static let remotion = Blocker(name: "Remotion renders", processPattern: "remotion")
}

public struct CleanupItem: Identifiable, Sendable, Hashable, Codable {
    /// Stable across scans (usually derived from the path) so selections survive a rescan.
    public let id: String
    public var title: String
    /// Short secondary line, e.g. the project path or "Newest for this device".
    public var detail: String?
    /// Bytes cleaning it frees. For a kept item, what it takes.
    public var size: Int64
    /// What the whole thing takes when cleaning frees only part of it, like a worktree whose build folders are
    /// offered. Nil when cleaning frees all of it.
    public var footprint: Int64?
    public var safety: Safety
    public var action: CleanupAction
    /// Why it's listed, and for Review items why it needs a look. One sentence.
    public var reason: String?
    /// What you pay if you clean it ("~8.8 GB re-download from Apple").
    public var cost: String?
    public var costLevel: CostLevel?
    /// What happens after cleaning ("Xcode copies them again when you connect the device").
    public var afterCleaning: String?
    /// Where "Reveal in Finder" goes.
    public var revealURL: URL?
    public var blockers: [Blocker]
    public var lastUsed: Date?
    public var dateKind: DateKind
    /// For project build folders: what the project is and how active it is.
    public var project: ProjectProfile?
    /// For git worktrees: its repository, branch, and whether everything in it is merged.
    public var worktree: WorktreeInfo?
    /// Every folder in the action was confirmed ignored by git, with nothing tracked inside.
    public var checkedWithGit: Bool
    /// Folders that matched a rule but were left out, and why (for example "not ignored by git").
    public var skipped: [SkippedFolder]
    /// For a kept item that adds up whole folders (a project's own files, the apps' data): the folders measured.
    /// What other categories list inside them is taken out of its size, so nothing is counted twice.
    public var measuredFolders: [URL]?
    /// How much of it could be read. Nil when all of it: macOS keeps some folders (Photos, Mail, other apps'
    /// data) from apps it hasn't given Full Disk Access.
    public var coverage: Coverage?

    public init(
        id: String,
        title: String,
        detail: String? = nil,
        size: Int64,
        footprint: Int64? = nil,
        safety: Safety,
        action: CleanupAction,
        reason: String? = nil,
        cost: String? = nil,
        costLevel: CostLevel? = nil,
        afterCleaning: String? = nil,
        revealURL: URL? = nil,
        blockers: [Blocker] = [],
        lastUsed: Date? = nil,
        dateKind: DateKind = .used,
        project: ProjectProfile? = nil,
        worktree: WorktreeInfo? = nil,
        checkedWithGit: Bool = false,
        skipped: [SkippedFolder] = [],
        measuredFolders: [URL]? = nil,
        coverage: Coverage? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.size = size
        self.footprint = footprint
        self.safety = safety
        self.action = action
        self.reason = reason
        self.cost = cost
        self.costLevel = costLevel
        self.afterCleaning = afterCleaning
        self.revealURL = revealURL
        self.blockers = blockers
        self.lastUsed = lastUsed
        self.dateKind = dateKind
        self.project = project
        self.worktree = worktree
        self.checkedWithGit = checkedWithGit
        self.skipped = skipped
        self.measuredFolders = measuredFolders
        self.coverage = coverage
    }
}

/// How much of a folder could be read to measure it.
public enum Coverage: String, Sendable, Hashable, Codable {
    /// Some folders inside were closed to Vibe Clean: the size is at least this.
    case partial
    /// macOS didn't let Vibe Clean in at all: the size is unknown.
    case unreadable
}

extension CleanupItem {
    /// Listed only so you see the space it takes: it can't be selected or cleaned.
    public var isKept: Bool { action == .keep }

    /// The space it takes on disk: all of it, also when cleaning frees only part.
    public var diskSize: Int64 { max(footprint ?? size, size) }

    /// Where it is on disk: what it deletes or trashes, else the worktree, else where Reveal in Finder goes.
    public var locations: [URL] {
        if !action.paths.isEmpty { return action.paths }
        if case .removeWorktree(_, let worktree, _) = action { return [worktree] }
        return revealURL.map { [$0] } ?? []
    }

    /// macOS didn't let Vibe Clean measure it.
    public var isUnreadable: Bool { coverage == .unreadable }
}

public struct CleanupCategory: Identifiable, Sendable, Codable {
    public let id: String
    public var title: String
    /// SF Symbol name.
    public var symbol: String
    public var items: [CleanupItem]

    public init(id: String, title: String, symbol: String, items: [CleanupItem]) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.items = items
    }

    /// The items that can be selected and cleaned: all but the kept ones.
    public var cleanableItems: [CleanupItem] { items.filter { !$0.isKept } }

    /// What cleaning everything in it would free. Kept items don't count.
    public var totalSize: Int64 { cleanableItems.reduce(0) { $0 + $1.size } }

    /// What kept items take: shown, never cleaned.
    public var keptSize: Int64 { items.filter(\.isKept).reduce(0) { $0 + $1.size } }
    /// The size its header shows: what it can clean, or what its kept items take when it cleans nothing.
    public var shownSize: Int64 { totalSize > 0 ? totalSize : keptSize }

    public func size(of safety: Safety) -> Int64 {
        cleanableItems.filter { $0.safety == safety }.reduce(0) { $0 + $1.size }
    }

    /// Safe items not used since `date`, e.g. build folders of projects untouched for months.
    public func inactiveItems(notUsedSince date: Date) -> [CleanupItem] {
        cleanableItems.filter { item in
            guard item.safety == .safe, let lastUsed = item.lastUsed else { return false }
            return lastUsed < date
        }
    }
}

/// "<App> tmp …": a simulator or emulator a script or agent made for one task and deletes when it's done.
/// Emulator names use underscores ("Acme_tmp_phone").
public enum ThrowawayName {
    public static func matches(_ name: String) -> Bool {
        name.replacingOccurrences(of: "_", with: " ").firstMatch(of: /^\S.* tmp( |$)/) != nil
    }
}

/// How the list of categories is ordered.
public enum CategoryOrder: String, Sendable, Codable, CaseIterable {
    /// Biggest first: what frees the most comes first, then the categories of kept items, biggest first too.
    case largest
    /// By kind, as the app groups them: build folders, worktrees, tools… and the kept ones last.
    case kind

    public var label: String {
        switch self {
        case .largest: "Largest"
        case .kind: "By kind"
        }
    }

    /// The categories in this order. Kept-only categories free nothing, so they stay after the ones you can clean.
    public func sorted(_ categories: [CleanupCategory]) -> [CleanupCategory] {
        guard self == .largest else { return categories }
        let indexed = Array(categories.enumerated())
        return indexed.sorted { a, b in
            let (aCleans, bCleans) = (a.element.totalSize > 0, b.element.totalSize > 0)
            if aCleans != bCleans { return aCleans }
            let (aSize, bSize) = (a.element.shownSize, b.element.shownSize)
            return aSize != bSize ? aSize > bSize : a.offset < b.offset
        }.map(\.element)
    }
}

/// How a list is ordered, chosen for each category.
public enum ItemOrder: String, Sendable, Codable, CaseIterable {
    /// Longest unused first: what you haven't touched in a while is at the top.
    case leastRecent
    /// Most recently used first.
    case mostRecent
    /// Biggest first.
    case largest

    public var label: String {
        switch self {
        case .leastRecent: "Oldest"
        case .mostRecent: "Newest"
        case .largest: "Largest"
        }
    }

    /// Whether `a` comes before `b`. Items without a date go after dated ones; ties go to the bigger one.
    public func areInOrder(_ a: CleanupItem, _ b: CleanupItem) -> Bool {
        Self.areInOrder(a.lastUsed, a.diskSize, b.lastUsed, b.diskSize, by: self)
    }

    /// The same order for anything with a date and a size, such as a repository's worktrees.
    static func areInOrder(_ firstDate: Date?, _ firstSize: Int64, _ secondDate: Date?, _ secondSize: Int64, by order: ItemOrder) -> Bool {
        if order != .largest {
            switch (firstDate, secondDate) {
            case let (first?, second?) where first != second: return order == .leastRecent ? first < second : first > second
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
        }
        return firstSize > secondSize
    }
}

extension CleanupItem {
    /// Longest unused first, so what you haven't touched in a while is at the top. Items without a date go last;
    /// among equal dates, the biggest first.
    public static func leastRecentlyUsedFirst(_ a: CleanupItem, _ b: CleanupItem) -> Bool {
        ItemOrder.leastRecent.areInOrder(a, b)
    }
}

/// The worktrees of one repository, so they can be looked at and selected together.
public struct WorktreeGroup: Identifiable, Sendable {
    /// The repository's shared git folder.
    public var id: String
    /// The main checkout's folder name, with its parent folder when two repositories share a name.
    public var repositoryName: String
    /// In the order asked for, longest unused first by default.
    public var items: [CleanupItem]

    /// What cleaning all of its worktrees would free.
    public var size: Int64 { items.filter { !$0.isKept }.reduce(0) { $0 + $1.size } }
    /// What its worktrees take on disk, also the parts that aren't offered.
    public var diskSize: Int64 { items.reduce(0) { $0 + $1.diskSize } }
    /// When any of its worktrees was last used.
    public var lastUsed: Date? { items.compactMap(\.lastUsed).max() }
}

extension CleanupCategory {
    /// Its items by repository, longest unused repository first (or as `order` asks). Nil unless every item is a
    /// worktree.
    public func worktreeGroups(order: ItemOrder = .leastRecent) -> [WorktreeGroup]? {
        let worktrees = items.compactMap { item in item.worktree.map { (item: item, info: $0) } }
        guard !items.isEmpty, worktrees.count == items.count else { return nil }
        let byRepository = Dictionary(grouping: worktrees) { $0.info.gitDir.standardizedFileURL.path }
        let nameCounts = Dictionary(byRepository.values.map { ($0[0].info.repositoryName, 1) }, uniquingKeysWith: +)
        let groups = byRepository.map { gitDir, pairs in
            let info = pairs[0].info
            let items = pairs.map(\.item)
            var name = info.repositoryName
            if nameCounts[name, default: 0] > 1 {
                // `…/parent/app/.git` → "app (parent)".
                let checkout = info.gitDir.lastPathComponent == ".git" ? info.gitDir.deletingLastPathComponent() : info.gitDir
                name += " (\(checkout.deletingLastPathComponent().lastPathComponent))"
            }
            return WorktreeGroup(id: gitDir, repositoryName: name, items: items.sorted(by: order.areInOrder))
        }
        return groups.sorted { a, b in
            if a.lastUsed == b.lastUsed, a.diskSize == b.diskSize {
                return a.repositoryName.localizedStandardCompare(b.repositoryName) == .orderedAscending
            }
            return ItemOrder.areInOrder(a.lastUsed, a.diskSize, b.lastUsed, b.diskSize, by: order)
        }
    }

    /// Longest unused repository first, as the list starts.
    public var worktreeGroups: [WorktreeGroup]? { worktreeGroups(order: .leastRecent) }
}
