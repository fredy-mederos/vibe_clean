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

    public init(
        home: URL,
        projectLocations: [URL],
        applicationFolders: [URL]? = nil,
        runsSystemCommands: Bool = true,
        largeFileMinimumSize: Int64 = 500_000_000,
        temporaryDirectory: URL? = nil,
        keepsSimulatorRuntimes: Bool = true
    ) {
        self.home = home
        self.projectLocations = projectLocations
        self.applicationFolders = applicationFolders ?? [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        self.runsSystemCommands = runsSystemCommands
        self.largeFileMinimumSize = largeFileMinimumSize
        self.temporaryDirectory = temporaryDirectory
        self.keepsSimulatorRuntimes = keepsSimulatorRuntimes
    }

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
                    let categories = scanners.indices.compactMap { index -> CleanupCategory? in
                        let category = ScanEngine.category(for: scanners[index], items: itemsByScanner[index])
                        return category.items.isEmpty ? nil : category
                    }
                    return ScanSnapshot(categories: categories, pending: pending)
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

    static func category(for scanner: any CleanupScanner, items: [CleanupItem]) -> CleanupCategory {
        // Two probes can find the same thing; keep the first so IDs stay unique.
        var seen = Set<String>()
        let unique = items.filter { seen.insert($0.id).inserted }.filter { $0.size >= minimumItemSize }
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
