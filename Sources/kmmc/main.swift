import CleanerApplication
import CleanerDomain
import CleanerInfrastructure
import Foundation

// Read-only companion CLI: shows what Vibe Clean would find. It never deletes anything.

let home = FileManager.default.homeDirectoryForCurrentUser
let arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.first ?? "scan"

/// The startup disk and the external ones, without those turned off in Settings.
let disks = MountedDisks().disks().filter { !SettingsStore().load().ignoredDisks.contains($0.id) }

func printDisk() {
    guard !disks.isEmpty else { return print("Couldn't read disk space") }
    for disk in disks {
        let space = disk.space
        print("\(disk.name): \(ByteFormat.short(space.available)) free of \(ByteFormat.short(space.total)) (\(Int(space.usedFraction * 100))% used)")
    }
}

/// The saved locations with what a new walk finds, as the app scans them (the settings file isn't changed).
func locations() -> [URL] {
    let settings = SettingsStore().load()
    let roots = disks.external.map(\.root)
    let found = ([home] + roots).flatMap(ProjectDiscovery.discoverLocations).map(\.path)
    let saved = settings.projectLocations.map { MountedDisks().realLocation(of: URL(fileURLWithPath: $0)).standardizedFileURL.path }
    let merged = ProjectLocations.merge(saved: saved, found: found, removed: settings.removedProjectLocations, wholeDisks: roots.map(\.path))
    return disks.reachable(merged.map { URL(fileURLWithPath: $0) })
}

/// KMMC_MEASURE_HELPER=<path to Vibe Clean Measure.app> measures Photos, Mail and the apps' data with the helper, as
/// the app does (the installed app's is in Contents/Helpers).
let engine = Scanners.engine(measureHelper: ProcessInfo.processInfo.environment["KMMC_MEASURE_HELPER"].map { URL(fileURLWithPath: $0) })

switch command {
case "disk":
    printDisk()

case "discover":
    let start = Date()
    let found = ([home] + disks.external.map(\.root)).flatMap(ProjectDiscovery.discoverLocations)
    print("Project locations (\(String(format: "%.1f", Date().timeIntervalSince(start)))s):")
    for location in found {
        let projects = ProjectDiscovery.projects(inLocations: [location])
        print("  \(PathFormat.abbreviated(location))  (\(projects.count) projects)")
    }

case "scan":
    printDisk()
    let context = ScanContext(
        home: home,
        projectLocations: locations(),
        largeFileMinimumSize: SettingsStore().load().largeFileThresholdBytes,
        temporaryDirectory: TemporaryFolder.user,
        keepsSimulatorRuntimes: SettingsStore().load().keepSimulatorRuntimes,
        sharedFolder: ScanContext.usersShared,
        externalDisks: disks.external.map(\.root)
    )
    print("Project locations: \(context.projectLocations.map { PathFormat.abbreviated($0) }.joined(separator: ", "))\n")
    let start = Date()
    var firstSeen: [String: TimeInterval] = [:]
    var lastSnapshot: ScanSnapshot?
    var reportedTenSeconds = false
    for await snapshot in engine.run(context: context) {
        let elapsed = Date().timeIntervalSince(start)
        for category in snapshot.categories where firstSeen[category.id] == nil {
            firstSeen[category.id] = elapsed
        }
        if elapsed > 10, !reportedTenSeconds {
            reportedTenSeconds = true
            print("After 10s: \(snapshot.categories.flatMap(\.items).count) items shown, \(snapshot.pending) still measuring")
        }
        lastSnapshot = snapshot
    }
    print(String(format: "Scan finished in %.1fs\n", Date().timeIntervalSince(start)))
    var totals: [Safety: Int64] = [:]
    for category in lastSnapshot?.categories ?? [] {
        let shown = String(format: "first shown after %.1fs", firstSeen[category.id] ?? 0)
        print("== \(category.title): \(ByteFormat.standard(category.totalSize)) (\(category.items.count) items, \(shown))")
        for item in category.items {
            if !item.isKept { totals[item.safety, default: 0] += item.size }
            let size = ByteFormat.standard(item.size).padding(toLength: 10, withPad: " ", startingAt: 0)
            let badge = if item.isKept {
                "[kept] "
            } else {
                switch item.safety {
                case .safe: ""
                case .review: "[review] "
                case .personal: "[to trash] "
                }
            }
            let used = item.lastUsed.map { " · \(item.dateKind.label) \($0.formatted(.relative(presentation: .named)))" } ?? ""
            let whole = item.footprint.map { " (of \(ByteFormat.standard($0)))" } ?? ""
            print("   \(size) \(badge)\(item.title)\(item.detail.map { " — \($0)" } ?? "")\(whole)\(used)")
            for kept in item.skipped {
                print("              kept \(kept.url.lastPathComponent)/ (\(kept.reason))")
            }
            if item.safety == .review, let cost = item.cost {
                print("              ↳ \(item.costLevel?.label ?? "No cost"): \(cost)")
                if let reason = item.reason { print("                \(reason)") }
            }
        }
        print()
    }
    print("Safe: \(ByteFormat.standard(totals[.safe] ?? 0)) · Review: \(ByteFormat.standard(totals[.review] ?? 0))")
    for mounted in disks {
        let disk = mounted.space
        let breakdown = DiskBreakdown(disk: disk, categories: disks.categories(lastSnapshot?.categories ?? [], on: mounted.id), hasSystem: mounted.isStartup)
        print("\n\(mounted.name) (\(ByteFormat.standard(disk.total))):")
        for (part, bytes) in breakdown.parts {
            print("   \(ByteFormat.standard(bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(part.label)")
        }
        if disk.purgeable > 0 {
            print("   (Free includes \(ByteFormat.standard(disk.purgeable)) macOS frees by itself when it needs room)")
        }
    }

case "history":
    let history = HistoryStore().load()
    print("\(history.samples.count) free-space samples, \(history.scans.count) scan records")
    if let first = history.samples.first, let last = history.samples.last {
        print("From \(first.date.formatted()) (\(ByteFormat.short(first.available)) free) to \(last.date.formatted()) (\(ByteFormat.short(last.available)) free)")
    }
    if let trend = history.trend(now: Date()) {
        let days = trend.daysUntilFull.map { String(format: ", full in ~%.0f days", $0) } ?? ""
        print("Trend: \(ByteFormat.short(Int64(trend.bytesPerDay))) per day\(days)")
    } else {
        print("Trend: not enough history yet (needs 12 hours)")
    }

case "projects":
    // What the app knows about each project before any model is involved.
    for project in ProjectDiscovery.projects(inLocations: locations()) {
        let profile = ProjectProfiler.profile(of: project)
        print("\(profile.name)  [\(profile.stack ?? "unknown stack")]  \(profile.activity(now: Date()) ?? "no git history")")
        print("   \(profile.wantsModelSummary ? "[model] " : "")\(profile.plainBlurb ?? "—")")
        if arguments.contains("--prompts") { print("<<<\n\(profile.prompt)\n>>>") }
    }

case "worktrees":
    // Every linked worktree, whether everything in it is merged, and what the app offers for it.
    // `kmmc worktrees <text>` only checks worktrees whose path contains the text.
    let scanner = WorktreesScanner()
    let openFiles = OpenFiles.current()
    let filter = arguments.dropFirst().first
    let gitDirs = GitWorktrees.repositories(
        of: ProjectDiscovery.projects(inLocations: locations()) + ProjectDiscovery.repositories(inLocations: locations()), home: home
    )
    let entries = gitDirs.flatMap(GitWorktrees.linkedWorktrees(of:))
        .filter { entry in filter.map { entry.path.path.contains($0) } ?? true }
    // Repositories whose worktrees were all used longest ago first, and in each, the longest unused worktree first.
    struct Checked { var entry: GitWorktrees.Entry; var info: WorktreeInfo?; var seconds: TimeInterval }
    let checked = Dictionary(grouping: entries, by: \.gitDir).map { gitDir, group in
        (gitDir, group.map { entry in
            let start = Date()
            let info = (try? PathGuard.validate(entry.path, home: home, externalDisks: disks.external.map(\.root))) == nil ? nil : GitWorktrees.inspect(entry)
            return Checked(entry: entry, info: info, seconds: Date().timeIntervalSince(start))
        }.sorted { ($0.info?.lastActivity ?? .distantFuture) < ($1.info?.lastActivity ?? .distantFuture) })
    }.sorted { a, b in
        let first = a.1.compactMap(\.info?.lastActivity).max() ?? .distantFuture
        let second = b.1.compactMap(\.info?.lastActivity).max() ?? .distantFuture
        return first != second ? first < second : a.0.path < b.0.path
    }
    for (gitDir, group) in checked {
        let lastUsed = group.compactMap(\.info?.lastActivity).max().map { ", last used \($0.formatted(.relative(presentation: .named)))" } ?? ""
        print("== \(PathFormat.abbreviated(gitDir)) (\(group.count == 1 ? "1 worktree" : "\(group.count) worktrees")\(lastUsed))")
        for item in group {
            let entry = item.entry
            guard (try? PathGuard.validate(entry.path, home: home, externalDisks: disks.external.map(\.root))) != nil else {
                print("   \(PathFormat.abbreviated(entry.path)): outside your home folder and disks, not offered")
                continue
            }
            guard let info = item.info else {
                print("   \(PathFormat.abbreviated(entry.path)): git couldn't read it")
                continue
            }
            let openBy = openFiles?.processes(using: entry.path) ?? []
            let offered = scanner.item(for: info, openBy: openBy)
            let state = if info.isMerged {
                "merged into \(info.base ?? "?") (\(info.merge.map { "\($0)" } ?? ""))"
            } else if offered.action.removesWorktree {
                "not merged, its commits stay on \(info.commitsKeptOn ?? "?")"
            } else {
                "kept: \(info.keptSummary)"
            }
            let offer = offered.isKept
                ? "nothing to clean, takes \(ByteFormat.standard(offered.size))"
                : "\(offered.action.removesWorktree ? "remove worktree" : "build folders") \(ByteFormat.standard(offered.size))"
                    + (offered.footprint.map { " of \(ByteFormat.standard($0))" } ?? "") + (offered.safety == .review ? " [review]" : "")
            let used = info.lastActivity.map { "used \($0.formatted(.relative(presentation: .named)))  " } ?? ""
            print("   \(info.name)  \(used)\(state)  → \(offer)")
            print("      \(PathFormat.abbreviated(entry.path))  (checked in \(String(format: "%.1f", item.seconds))s)")
            if !openBy.isEmpty { print("      open in \(openBy.joined(separator: ", "))") }
            if let own = info.ownIgnoredFiles, !own.isEmpty {
                print("      \(own.count) ignored files only it has: \(own.prefix(3).joined(separator: ", "))\(own.count > 3 ? ", …" : "")")
            } else if info.isMerged, info.ownIgnoredFiles == nil {
                print("      ignored files couldn't be compared with the main checkout")
            }
        }
        print()
    }
    let leftovers = GitWorktrees.leftovers(of: gitDirs).filter { leftover in filter.map { leftover.path.path.contains($0) } ?? true }
    if !leftovers.isEmpty {
        print("== Folders among worktrees that git doesn't list")
        for leftover in leftovers {
            let item = scanner.item(for: leftover)
            print("   \(item.title)  \(ByteFormat.standard(item.size))  → to the Trash [review]")
            print("      \(PathFormat.abbreviated(leftover.path))")
        }
    }

case "digest":
    // The weekly summary as the app computes it. --sample uses a made-up week, for when history is short.
    let history: SpaceHistory
    var categories: [CleanupCategory] = []
    if arguments.contains("--sample") {
        (history, categories) = sampleWeek()
    } else {
        history = HistoryStore().load()
        let context = ScanContext(
            home: home, projectLocations: locations(), largeFileMinimumSize: SettingsStore().load().largeFileThresholdBytes,
            temporaryDirectory: TemporaryFolder.user, sharedFolder: ScanContext.usersShared
        )
        for await snapshot in engine.run(context: context) { categories = disks.categories(snapshot.categories, on: Disk.startupID) }
    }
    let now = arguments.contains("--sample") ? history.samples.last?.date ?? Date() : Date()
    guard let facts = Digest.facts(history: history, categories: categories, now: now) else {
        let hours = history.samples.first.map { Int(Date().timeIntervalSince($0.date) / 3600) } ?? 0
        print("Not enough history yet: \(hours) hours of samples, the summary needs 2 days.")
        break
    }
    let summary = Digest.plainSummary(facts)
    print("\(summary.headline)\n\(summary.body)")
    if let grower = facts.biggestGrower {
        print("Shortcut: Select \(grower.title) (+\(ByteFormat.short(grower.bytes)))")
    }

default:
    print("usage: kmmc [scan|disk|discover|history|projects|worktrees [text]|digest [--sample]]")
}

/// A made-up week: losing ~1.3 GB a day, one 20 GB cleanup, Xcode build data and downloads growing.
func sampleWeek() -> (SpaceHistory, [CleanupCategory]) {
    let gb: Int64 = 1_000_000_000
    let start = Date().addingTimeInterval(-7 * 86_400)
    var history = SpaceHistory()
    var available = 41.0
    for hour in stride(from: 0.0, through: 168.0, by: 6.0) {
        if hour == 72 { available += 20 }
        history.record(SpaceSample(date: start.addingTimeInterval(hour * 3600), available: Int64(available * 1e9), total: 494 * gb))
        available -= 1.3 / 4
    }
    history.record(scan: ScanRecord(
        date: start,
        categorySizes: ["xcode": 40_300_000_000, "files": 1 * gb],
        itemSizes: ["dd": 10 * gb, "rest": 30_300_000_000]
    ))
    func item(_ id: String, _ title: String, _ size: Int64) -> CleanupItem {
        CleanupItem(id: id, title: title, size: size, safety: .safe, action: .removePaths([]))
    }
    return (history, [
        CleanupCategory(id: "xcode", title: "Xcode and simulators", symbol: "", items: [
            item("dd", "Acme build data", 15_800_000_000), item("rest", "Other", 30_300_000_000),
        ]),
        CleanupCategory(id: "files", title: "Large files and downloads", symbol: "", items: [item("apk", "app.apk", 2_200_000_000)]),
    ])
}
