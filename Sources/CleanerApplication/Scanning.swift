import CleanerDomain
import Foundation

public struct ScanContext: Sendable {
    public var home: URL
    public var projectLocations: [URL]
    /// Folders where installed apps live (used to tell which IDE version is current).
    public var applicationFolders: [URL]
    /// Whether scanners may ask tools like `xcrun simctl` (off in tests that use a fake home).
    public var runsSystemCommands: Bool
    /// Your own files at least this big are listed under Large files.
    public var largeFileMinimumSize: Int64
    /// Projects inside `projectLocations`. Found once per scan by the engine and shared by scanners.
    public var projects: [URL]?
    /// Your own temp folder (`TemporaryFolder.user`), searched for leftovers. Nil skips it, as in tests.
    public var temporaryDirectory: URL?
    /// Simulator runtimes are listed for their size but never offered (Settings can allow deleting them).
    public var keepsSimulatorRuntimes: Bool
    /// The folder every user shares, `/Users/Shared`, where game engines install. Nil skips it, as in tests.
    public var sharedFolder: URL?
    /// Where the external disks to scan are mounted. Their projects come in `projectLocations`, like your home's.
    public var externalDisks: [URL]

    public init(
        home: URL,
        projectLocations: [URL],
        applicationFolders: [URL]? = nil,
        runsSystemCommands: Bool = true,
        largeFileMinimumSize: Int64 = 500_000_000,
        temporaryDirectory: URL? = nil,
        keepsSimulatorRuntimes: Bool = true,
        sharedFolder: URL? = nil,
        externalDisks: [URL] = []
    ) {
        self.home = home
        self.projectLocations = projectLocations
        self.applicationFolders = applicationFolders ?? [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        self.runsSystemCommands = runsSystemCommands
        self.largeFileMinimumSize = largeFileMinimumSize
        self.temporaryDirectory = temporaryDirectory
        self.keepsSimulatorRuntimes = keepsSimulatorRuntimes
        self.sharedFolder = sharedFolder
        self.externalDisks = externalDisks
    }

    /// Where `sharedFolder` is on a Mac.
    public static let usersShared = URL(fileURLWithPath: "/Users/Shared", isDirectory: true)

    /// A path inside the home folder.
    public func path(_ relative: String) -> URL {
        home.appendingPathComponent(relative)
    }
}

/// A deferred measurement. Scanners list what exists quickly and return probes;
/// the engine runs the probes in parallel because sizing can take a while
/// (a legacy CocoaPods specs repo alone holds ~1.7 million files).
public struct ItemProbe: Sendable {
    let run: @Sendable () -> [CleanupItem]

    public init(_ run: @escaping @Sendable () -> [CleanupItem]) {
        self.run = run
    }

    public static func one(_ make: @escaping @Sendable () -> CleanupItem?) -> ItemProbe {
        ItemProbe { make().map { [$0] } ?? [] }
    }
}

public protocol CleanupScanner: Sendable {
    var categoryID: String { get }
    var title: String { get }
    var symbol: String { get }
    /// Lists what to measure. Keep this quick; heavy work belongs inside the probes.
    func probes(in context: ScanContext) -> [ItemProbe]
    /// Lists items by when you last used them, longest ago first, instead of biggest first. For things you decide
    /// on by how long you haven't touched them, like projects and worktrees.
    var sortsByLastUsed: Bool { get }
}

extension CleanupScanner {
    public var sortsByLastUsed: Bool { false }
}

extension CleanupScanner {
    /// All items, measured one after another. Handy for tests.
    public func items(in context: ScanContext) -> [CleanupItem] {
        probes(in: context).flatMap { $0.run() }
    }
}

public struct ScanSnapshot: Sendable {
    /// Categories with at least one item, in scanner order, items sorted by size (or by last use, for projects and
    /// worktrees).
    public var categories: [CleanupCategory]
    /// Measurements still running.
    public var pending: Int
}

/// Runs the scanners it's given: each lists what it finds, then the engine measures everything with bounded
/// parallelism and streams the categories as they fill.
public struct ScanEngine: Sendable {
    /// In the order their categories are shown.
    public let scanners: [any CleanupScanner]
    /// Finds the projects in the chosen locations, once per scan, for the scanners to share.
    public let projectFinder: any ProjectFinding

    public init(scanners: [any CleanupScanner], projectFinder: any ProjectFinding) {
        self.scanners = scanners
        self.projectFinder = projectFinder
    }

    /// The category IDs in the order they're shown.
    public var categoryIDs: [String] { scanners.map(\.categoryID) }

    /// Whether a category lists its items by last use (projects, worktrees) rather than by size.
    public func sortsByLastUsed(_ categoryID: String) -> Bool {
        scanners.first { $0.categoryID == categoryID }?.sortsByLastUsed ?? false
    }

    /// Items smaller than this are noise in the list.
    static let minimumItemSize: Int64 = 1_000_000

    /// Scans with one scanner, sequentially.
    public static func scan(_ scanner: any CleanupScanner, context: ScanContext) -> CleanupCategory {
        category(for: scanner, items: scanner.items(in: context))
    }

    /// Scans with every scanner, or only those of `categoryIDs`, and streams progress as each measurement finishes.
    public func run(
        context: ScanContext,
        only categoryIDs: Set<String>? = nil,
        maxConcurrentProbes: Int = 6
    ) -> AsyncStream<ScanSnapshot> {
        let scanners = categoryIDs.map { ids in self.scanners.filter { ids.contains($0.categoryID) } } ?? self.scanners
        let projectFinder = projectFinder
        return AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                var context = context
                if context.projects == nil {
                    context.projects = projectFinder.projects(inLocations: context.projectLocations)
                }
                let sharedContext = context

                // 1. Every scanner lists its probes (fast, in parallel).
                let listed = await withTaskGroup(of: (Int, [ItemProbe]).self) { group in
                    for (index, scanner) in scanners.enumerated() {
                        group.addTask { (index, scanner.probes(in: sharedContext)) }
                    }
                    var result: [(Int, [ItemProbe])] = []
                    for await entry in group { result.append(entry) }
                    return result
                }
                let work = ScanEngine.interleaved(listed)

                // 2. Measure with bounded parallelism, publishing after each result.
                var itemsByScanner = Array(repeating: [CleanupItem](), count: scanners.count)
                var pending = work.count
                func snapshot() -> ScanSnapshot {
                    let categories = scanners.indices.map { index in
                        ScanEngine.category(for: scanners[index], items: itemsByScanner[index])
                    }
                    return ScanSnapshot(categories: ScanEngine.countedOnce(categories).filter { !$0.items.isEmpty }, pending: pending)
                }
                continuation.yield(snapshot())

                await withTaskGroup(of: (Int, [CleanupItem]).self) { group in
                    var next = 0
                    func startNext() {
                        guard next < work.count, !Task.isCancelled else { return }
                        let (index, probe) = work[next]
                        next += 1
                        group.addTask { (index, probe.run()) }
                    }
                    for _ in 0..<maxConcurrentProbes { startNext() }
                    for await (index, items) in group {
                        itemsByScanner[index] += items
                        pending -= 1
                        continuation.yield(snapshot())
                        startNext()
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Each scanner's first probe, then each one's second, and so on, in scanner order. So every category shows
    /// its first items early instead of waiting behind a scanner with a hundred probes (one per git worktree).
    static func interleaved<Probe>(_ listed: [(Int, [Probe])]) -> [(Int, Probe)] {
        let lists = listed.sorted { $0.0 < $1.0 }
        let longest = lists.map(\.1.count).max() ?? 0
        return (0..<longest).flatMap { depth in
            lists.compactMap { index, probes in depth < probes.count ? (index, probes[depth]) : nil }
        }
    }

    /// Drops an item whose files all lie inside what an item of another category deletes or trashes, so nothing is
    /// listed or counted twice: a big video inside a render folder git ignores, for example. The first category
    /// keeps a path both list as it is.
    public static func withoutNestedItems(_ categories: [CleanupCategory]) -> [CleanupCategory] {
        var owners: [String: String] = [:]
        for category in categories {
            for item in category.items {
                for url in item.action.paths where owners[url.standardizedFileURL.path] == nil {
                    owners[url.standardizedFileURL.path] = category.id
                }
            }
        }
        func isInsideAnother(_ url: URL, category: String) -> Bool {
            let path = url.standardizedFileURL.path
            if let owner = owners[path], owner != category { return true }
            var parent = (path as NSString).deletingLastPathComponent
            while parent.count > 1 {
                if let owner = owners[parent], owner != category { return true }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return false
        }
        return categories.map { category in
            var category = category
            category.items.removeAll { item in
                let paths = item.action.paths
                return !paths.isEmpty && paths.allSatisfy { isInsideAnother($0, category: category.id) }
            }
            return category
        }
    }

    /// Every byte in one item only: drops items nested in another category's (`withoutNestedItems`), then takes
    /// what the list shows inside a folder-adding item (`withNestedSizesTakenOut`) out of its size.
    public static func countedOnce(_ categories: [CleanupCategory]) -> [CleanupCategory] {
        withNestedSizesTakenOut(withoutNestedItems(categories))
    }

    /// Items with `measuredFolders` add up whole folders, such as a project folder or the apps' data. What other
    /// items take inside those folders (a build folder, a worktree, a big video) is already on its own line, so
    /// it's taken out of theirs. An item inside another listed item counts once. What drops under the size worth
    /// listing goes, unless it couldn't be measured at all, which is worth knowing.
    /// A folder-adding item of one folder inside another's (the Photos library inside Pictures) is taken out of
    /// that one too, with all it measured.
    public static func withNestedSizesTakenOut(_ categories: [CleanupCategory]) -> [CleanupCategory] {
        let spots = Spots(categories.flatMap(\.items))
        return categories.map { category in
            var category = category
            category.items = category.items.compactMap { item in
                guard let folders = item.measuredFolders?.map(\.standardizedFileURL.path) else { return item }
                var item = item
                item.size = max(item.size - spots.listedInside(folders, besides: item.id), 0)
                item.footprint = nil
                return item.size >= minimumItemSize || item.isUnreadable ? item : nil
            }
            return category
        }
    }

    /// Every listed thing's place on disk, sorted by path, for `withNestedSizesTakenOut`.
    struct Spots {
        private(set) var all: [Spot] = []

        init(_ items: [CleanupItem]) {
            // What an item deletes, or a folder-adding item's one folder, holds all of it ("whole").
            for item in items {
                if let folders = item.measuredFolders {
                    if folders.count == 1 { all.append(Spot(path: folders[0].standardizedFileURL.path, size: item.size, owner: item.id, adds: true, whole: true)) }
                    continue
                }
                let whole = !item.action.paths.isEmpty || { if case .removeWorktree = item.action { true } else { false } }()
                for path in item.locations.map(\.standardizedFileURL.path) {
                    all.append(Spot(path: path, size: item.diskSize, owner: item.id, adds: false, whole: whole))
                }
            }
            all.sort { $0.path < $1.path }
            // A kept item's revealed folder holds all of it, unless what's listed inside adds up to more than the
            // item: then the folder is only where it is (recent conversations in the folder of all conversations).
            for index in all.indices where !all[index].whole && !all[index].adds {
                let spot = all[index]
                let inside = Self.onePerOwner(all[indices(startingWith: spot.path + "/")].filter { $0.owner != spot.owner })
                all[index].whole = inside.reduce(0) { $0 + $1.size } <= spot.size
            }
        }

        /// Paths that start with `prefix` sit together in sorted order.
        func indices(startingWith prefix: String) -> Range<Int> {
            var low = 0, high = all.count
            while low < high {
                let middle = (low + high) / 2
                if all[middle].path < prefix { low = middle + 1 } else { high = middle }
            }
            var end = low
            while end < all.count, all[end].path.hasPrefix(prefix) { end += 1 }
            return low..<end
        }

        /// What other items take inside `folders`: a folder-adding one only when strictly inside, a whole spot
        /// with what's inside it, a revealed folder only its own item, and an item with many paths once.
        func listedInside(_ folders: [String], besides owner: String) -> Int64 {
            let candidates = folders.flatMap { folder in
                all[indices(startingWith: folder)].filter { spot in
                    spot.owner != owner && (spot.path.hasPrefix(folder + "/") || (spot.path == folder && !spot.adds))
                }
            }.sorted { $0.path < $1.path }
            var wholes: [Spot] = []
            for spot in candidates where spot.whole {
                if let last = wholes.last, last.contains(spot.path) { continue }
                wholes.append(spot)
            }
            // Wholes are sorted and don't nest: the one before a path in order is the only one that can hold it.
            let others = candidates.filter { spot in
                !spot.whole && !(wholes.last { $0.path <= spot.path }.map { $0.contains(spot.path) } ?? false)
            }
            return Self.onePerOwner(wholes + others).reduce(0) { $0 + $1.size }
        }

        static func onePerOwner(_ spots: [Spot]) -> [Spot] {
            var owners = Set<String>()
            return spots.filter { owners.insert($0.owner).inserted }
        }
    }

    /// Where a listed thing is on disk, for `withNestedSizesTakenOut`.
    struct Spot {
        var path: String
        var size: Int64
        var owner: String
        /// A folder-adding item's folder.
        var adds: Bool
        /// Everything inside `path` is in this item.
        var whole: Bool

        func contains(_ other: String) -> Bool { other == path || other.hasPrefix(path + "/") }
    }

    static func category(for scanner: any CleanupScanner, items: [CleanupItem]) -> CleanupCategory {
        // Two probes can find the same thing; keep the first so IDs stay unique.
        var seen = Set<String>()
        let unique = items.filter { seen.insert($0.id).inserted }.filter { $0.size >= minimumItemSize || $0.isUnreadable }
        return CleanupCategory(
            id: scanner.categoryID,
            title: scanner.title,
            symbol: scanner.symbol,
            items: scanner.sortsByLastUsed
                ? unique.sorted(by: CleanupItem.leastRecentlyUsedFirst)
                : unique.sorted { $0.size > $1.size }
        )
    }
}
