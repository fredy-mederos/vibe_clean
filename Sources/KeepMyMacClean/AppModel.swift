import AppKit
import CleanerApplication
import CleanerDomain
import Observation

@MainActor
@Observable
final class AppModel {
    enum CleanPhase: Equatable {
        case idle
        case confirming
        case cleaning(done: Int, total: Int, current: String)
        /// Making sure what was cleaned is really gone.
        case verifying
        case finished(freed: Int64, trashed: Int64, cleaned: Int, errors: [String])
    }

    enum SpaceStatus {
        case good, tight, low
    }

    /// The startup disk and the external ones, and which is shown.
    var panel = DiskPanel()
    private(set) var categories: [CleanupCategory] = []
    private(set) var isScanning = false
    private(set) var pendingMeasurements = 0
    private(set) var scanStatus: String?
    private(set) var lastScan: Date?
    /// Items shown from the previous scan that this scan hasn't measured again yet. They can't be selected.
    private(set) var staleIDs: Set<String> = []
    private(set) var history: SpaceHistory
    var selection: Set<String> = []
    var expanded: Set<String> = []
    /// Repositories whose worktrees are folded away under Git worktrees. They start unfolded.
    var collapsedGroups: Set<String> = []
    /// Show only one kind of item (safe, review, your files). Nil shows everything.
    var filter: Safety?
    var phase: CleanPhase = .idle
    private(set) var runningBlockers: [Blocker] = []
    let suggestions: SmartSuggestions
    /// The weekly summary, computed from the history.
    private(set) var digestFacts: DigestFacts?
    private(set) var digestText: (headline: String, body: String)?

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            try? dependencies.settings.save(settings)
        }
    }

    private let dependencies: AppDependencies
    private var home: URL { dependencies.home }
    private var lowSpaceAlertSent = false

    /// Scans again in the background this often, so category growth can be tracked.
    private let autoRescanInterval: TimeInterval = 6 * 3600

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        suggestions = SmartSuggestions(cacheFolder: dependencies.supportFolder)
        settings = dependencies.settings.load()
        history = dependencies.history.load()
        panel.ignored = settings.ignoredDisks
        // The last scan shows right away; its items wait, unselectable, until this launch's scan measures them.
        if let saved = dependencies.lastScan.load() {
            categories = saved.categories
            staleIDs = Set(saved.categories.flatMap(\.items).map(\.id))
            lastScan = saved.date
        }
        Task { await start() }
    }

    // MARK: Lifecycle

    private func start() async {
        // No Dock icon, also when started with `swift run` (the bundled app sets LSUIElement).
        NSApp.setActivationPolicy(.accessory)
        Notifier.requestAuthorization()
        AppUpdater.shared.start()
        #if DEBUG
        expanded = MenuBarWindow.expandedCategories(in: dependencies.engine.categoryIDs)
        MenuBarWindow.openIfAsked()
        #endif
        refreshDisk()
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if refreshDisk() { await rescan() }
                if let lastScan, Date().timeIntervalSince(lastScan) > autoRescanInterval, phase == .idle {
                    await rescan()
                }
            }
        }
        Task {
            for await _ in dependencies.disks.changes() where refreshDisk() { await rescan() }
        }
        if !settings.hasDiscoveredProjects {
            await discoverProjects()
        }
        #if DEBUG
        await PopoverSnapshot.writeIfAsked("SnapshotAtLaunch", model: self)
        Task { await rescan() }
        // The scan's first results, then wait for the end.
        try? await Task.sleep(for: .seconds(20))
        await PopoverSnapshot.writeIfAsked("SnapshotDuringScan", model: self)
        while isScanning { try? await Task.sleep(for: .seconds(1)) }
        await PopoverSnapshot.writeIfAsked("SnapshotAfterScan", model: self)
        PopoverSnapshot.quitIfAsked()
        #else
        await rescan()
        #endif
    }

    // MARK: Disk space

    /// The startup disk's space: the menu bar, the trend and the alerts are about it.
    var disk: DiskSpace? { panel.connected.startup?.space }

    var menuBarText: String {
        disk.map { ByteFormat.short($0.available) } ?? "–"
    }

    var isLowOnSpace: Bool { spaceStatus == .low }

    var spaceStatus: SpaceStatus {
        guard let startup = panel.connected.startup else { return .good }
        return DiskPanel.status(of: startup, threshold: settings.lowSpaceThresholdBytes)
    }

    var trend: SpaceTrend? { history.trend(now: Date()) }
    var recentSamples: [SpaceSample] { history.recentSamples(now: Date()) }

    /// Reads the disks connected now and their space. Whether an external one came or went since the last time.
    @discardableResult
    func refreshDisk() -> Bool {
        let connected = dependencies.disks.disks()
        guard let latest = connected.startup?.space else { return false }
        let changed = panel.update(connected)
        if changed { dropMissingDisks() }
        if history.record(SpaceSample(date: Date(), available: latest.available, total: latest.total)) {
            saveHistory()
            refreshDigest()
        }
        checkLowSpace(latest)
        checkFillingFast()
        return changed
    }

    /// Takes out of the list what was on a disk that's gone or turned off.
    private func dropMissingDisks() {
        categories = panel.all.withoutMissingDisks(categories)
        selection.formIntersection(Set(allItems.map(\.id)))
    }

    /// Shows and scans an external disk, or stops doing it.
    func setDisk(_ disk: Disk, isOn: Bool) {
        settings.ignoredDisks.removeAll { $0 == disk.id }
        if !isOn { settings.ignoredDisks.append(disk.id) }
        panel.ignored = settings.ignoredDisks
        dropMissingDisks()
        Task { await rescan() }
    }

    private func checkLowSpace(_ disk: DiskSpace) {
        let threshold = settings.lowSpaceThresholdBytes
        if disk.available < threshold {
            if !lowSpaceAlertSent, settings.notifyOnLowSpace {
                Notifier.post(
                    title: "Your Mac is running out of space",
                    body: "\(ByteFormat.short(disk.available)) left. Open Vibe Clean to see what you can clean."
                )
            }
            lowSpaceAlertSent = true
        } else if disk.available > threshold + 2_000_000_000 {
            // Re-arm only after a clear recovery so the alert doesn't flap around the threshold.
            lowSpaceAlertSent = false
        }
    }

    /// Warns at most every 3 days when the current pace fills the disk within a week.
    private func checkFillingFast() {
        guard settings.notifyOnLowSpace, let days = trend?.daysUntilFull, days < 7 else { return }
        if let last = history.lastFillingAlert, Date().timeIntervalSince(last) < 3 * 86_400 { return }
        Notifier.post(
            title: "Your disk is filling up fast",
            body: "At this pace it's full in about \(max(Int(days), 1)) days. Open Vibe Clean to see what's growing."
        )
        history.lastFillingAlert = Date()
        saveHistory()
    }

    private func saveHistory() {
        try? dependencies.history.save(history)
    }

    // MARK: Projects

    var projectLocations: [URL] {
        settings.projectLocations.map { URL(fileURLWithPath: $0) }
    }

    /// Walks the home folder and the external disks for projects and remembers where they live.
    /// Keeps locations you added yourself.
    func discoverProjects() async {
        scanStatus = "Looking for your projects…"
        let home = self.home
        let finder = dependencies.engine.projectFinder
        let external = panel.all.external.map(\.root)
        let found = await Task.detached(priority: .utility) {
            ([home] + external).flatMap(finder.suggestedLocations)
        }.value
        settings.projectLocations = ProjectLocations.merge(
            // Each where it really is: ~/Projects can be a link to an external disk.
            saved: projectLocations.map { dependencies.disks.realLocation(of: $0).standardizedFileURL.path },
            found: found.map(\.path),
            removed: settings.removedProjectLocations,
            wholeDisks: panel.connected.external.map(\.root.path)
        )
        settings.hasDiscoveredProjects = true
        settings.lastProjectDiscovery = Date()
        scanStatus = nil
    }


    func addProjectLocation(_ url: URL) {
        // A whole external disk is scanned as a disk: adding it means turning it on.
        if let disk = panel.connected.external.first(where: { $0.root.path == url.standardizedFileURL.path }) {
            return setDisk(disk, isOn: true)
        }
        settings.removedProjectLocations.removeAll { $0 == url.standardizedFileURL.path }
        settings.projectLocations = ProjectLocations.collapse(settings.projectLocations + [url.standardizedFileURL.path])
        Task { await rescan() }
    }

    func removeProjectLocation(_ path: String) {
        settings.projectLocations.removeAll { $0 == path }
        settings.removedProjectLocations = ProjectLocations.collapse(settings.removedProjectLocations + [path])
        Task { await rescan() }
    }

    // MARK: Scanning

    private var scanContext: ScanContext {
        ScanContext(
            home: home,
            projectLocations: panel.all.reachable(projectLocations),
            largeFileMinimumSize: settings.largeFileThresholdBytes,
            temporaryDirectory: dependencies.temporaryDirectory,
            keepsSimulatorRuntimes: settings.keepSimulatorRuntimes,
            sharedFolder: ScanContext.usersShared,
            externalDisks: panel.all.external.map(\.root)
        )
    }

    /// Set when a rescan is asked for while one is running, so it runs again with fresh data.
    private var rescanRequested = false

    func rescan() async {
        guard !isScanning else {
            rescanRequested = true
            return
        }
        isScanning = true
        // Every scan walks the home folder again (under a second), so a project made since, like a repository
        // straight in a folder you didn't pick, shows up with its worktrees and build folders.
        await discoverProjects()
        scanStatus = "Scanning…"
        defer {
            isScanning = false
            pendingMeasurements = 0
            scanStatus = nil
        }
        // What was shown stays, marked stale, until this scan measures it again.
        let previous = categories
        var fresh: [CleanupCategory] = []
        for await snapshot in dependencies.engine.run(context: scanContext) {
            fresh = snapshot.categories
            let merged = ScanMerge.merge(fresh: fresh, previous: previous, order: dependencies.engine.categoryIDs)
            categories = panel.all.withoutMissingDisks(merged.categories)
            staleIDs = merged.stale
            pendingMeasurements = snapshot.pending
        }
        categories = panel.all.withoutMissingDisks(fresh)
        staleIDs = []

        selection.formIntersection(Set(allItems.map(\.id)))
        lastScan = Date()
        saveScan()
        history.record(scan: ScanRecord(date: Date(), categories: startupCategories))
        saveHistory()
        // A disk that came or went during the scan isn't in it.
        if refreshDisk() { rescanRequested = true }
        refreshDigest()
        if rescanRequested {
            rescanRequested = false
            isScanning = false
            await rescan()
        }
    }

    private func saveScan() {
        guard let lastScan else { return }
        try? dependencies.lastScan.save(SavedScan(date: lastScan, categories: categories))
    }

    // MARK: Weekly summary

    /// Recomputes the summary from the history. The text is written by the app, not a model: in testing the
    /// on-device model's version was accurate but left out the most useful details (what grew, the pace).
    func refreshDigest() {
        guard !categories.isEmpty, let facts = Digest.facts(history: history, categories: startupCategories, now: Date()) else {
            digestFacts = nil
            digestText = nil
            return
        }
        digestFacts = facts
        digestText = Digest.plainSummary(facts)
        sendWeeklySummaryIfDue(facts)
    }

    private func sendWeeklySummaryIfDue(_ facts: DigestFacts) {
        guard settings.weeklySummary, facts.isFullWeek, let text = digestText else { return }
        if let last = history.lastWeeklySummary, Date().timeIntervalSince(last) < 6.5 * 86_400 { return }
        Notifier.post(title: text.headline, body: text.body.isEmpty ? "Open Vibe Clean to see what changed." : text.body)
        history.lastWeeklySummary = Date()
        saveHistory()
    }

    /// Shows an item from the summary: clears the filter, expands its category and selects it.
    func focus(onItem id: String) {
        guard let category = categories.first(where: { $0.items.contains { $0.id == id } }) else { return }
        filter = nil
        panel.showAll()
        expanded.insert(category.id)
        selection.insert(id)
    }

    /// Growth of a category over about a week, when it's big enough to mention.
    func growth(ofCategory id: String) -> CategoryGrowth? {
        guard let category = startupCategories.first(where: { $0.id == id }),
              let growth = history.growth(of: id, currentSize: category.totalSize, now: Date()),
              growth.bytes >= 500_000_000
        else { return nil }
        return growth
    }

    // MARK: Selection

    /// What's on the Mac's own disk. The history and the weekly summary follow it alone: connecting a disk isn't growth.
    private var startupCategories: [CleanupCategory] { panel.all.categories(categories, on: Disk.startupID) }

    var allItems: [CleanupItem] { categories.flatMap(\.items) }
    /// Selected items that can be cleaned now: never kept ones, nor ones from an earlier scan still being measured.
    var selectedItems: [CleanupItem] { allItems.filter { selection.contains($0.id) && canSelect($0) } }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    /// Categories as shown, after applying the filters. Kept items show only without a filter.
    var visibleCategories: [CleanupCategory] {
        guard let filter else { return settings.categoryOrder.sorted(panel.onShownDisks(categories)) }
        return settings.categoryOrder.sorted(panel.onShownDisks(categories).keepingItems { !$0.isKept && $0.safety == filter })
    }

    /// Kept items are only shown, and items from the last scan wait until they're measured again.
    func canSelect(_ item: CleanupItem) -> Bool {
        !item.isKept && !staleIDs.contains(item.id)
    }

    /// "~/Projects/app", "$TMPDIR/x": a path as the app shows it.
    func displayPath(_ url: URL) -> String {
        PathFormat.abbreviated(url, home: home, temporaryPaths: dependencies.temporaryPaths)
    }

    // MARK: Order

    /// How a category's list is ordered: as chosen, otherwise longest unused first for projects and worktrees and
    /// biggest first for the rest.
    func order(of category: CleanupCategory) -> ItemOrder {
        if let chosen = settings.itemOrders[category.id] { return chosen }
        return dependencies.engine.sortsByLastUsed(category.id) ? .leastRecent : .largest
    }

    func setCategoryOrder(_ order: CategoryOrder) {
        settings.categoryOrder = order
    }

    func setOrder(_ order: ItemOrder, of category: CleanupCategory) {
        settings.itemOrders[category.id] = order
    }

    func orderedItems(of category: CleanupCategory) -> [CleanupItem] {
        category.items.sorted(by: order(of: category).areInOrder)
    }

    func total(_ safety: Safety) -> Int64 {
        panel.onShownDisks(categories).reduce(0) { $0 + $1.size(of: safety) }
    }

    func toggleFilter(_ safety: Safety) {
        filter = filter == safety ? nil : safety
    }

    func toggle(_ item: CleanupItem) {
        guard canSelect(item) else { return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    func selectionState(of category: CleanupCategory) -> CheckState {
        selectionState(of: category.items)
    }

    func toggle(_ category: CleanupCategory) {
        toggle(category.items)
    }

    /// Whether none, some or all of `items` are selected, as for a category or a repository's worktrees.
    func selectionState(of items: [CleanupItem]) -> CheckState {
        let items = items.filter(canSelect)
        let selected = items.filter { selection.contains($0.id) }.count
        if selected == 0 { return .off }
        return selected == items.count ? .on : .mixed
    }

    /// Selects all of `items` that can be, or clears them when they're all selected already.
    func toggle(_ items: [CleanupItem]) {
        let ids = items.filter(canSelect).map(\.id)
        if selectionState(of: items) == .on {
            selection.subtract(ids)
        } else {
            selection.formUnion(ids)
        }
    }

    var inactiveCutoff: Date {
        Calendar.current.date(byAdding: .month, value: -settings.inactiveAfterMonths, to: Date()) ?? Date()
    }

    func inactiveItems(in category: CleanupCategory) -> [CleanupItem] {
        category.inactiveItems(notUsedSince: inactiveCutoff)
    }

    func selectInactive(in category: CleanupCategory) {
        selection.formUnion(inactiveItems(in: category).filter(canSelect).map(\.id))
    }

    func selectAllSafe() {
        selection.formUnion(panel.onShownDisks(categories).flatMap(\.items).filter { $0.safety == .safe && canSelect($0) }.map(\.id))
    }

    func toggleExpanded(_ category: CleanupCategory) {
        if expanded.contains(category.id) { expanded.remove(category.id) } else { expanded.insert(category.id) }
    }

    func toggleCollapsed(_ group: WorktreeGroup) {
        if collapsedGroups.contains(group.id) { collapsedGroups.remove(group.id) } else { collapsedGroups.insert(group.id) }
    }

    // MARK: Cleaning

    func requestClean() {
        guard !selection.isEmpty else { return }
        runningBlockers = dependencies.blockers.running(selectedItems.flatMap(\.blockers))
        phase = .confirming
    }

    func cancelClean() {
        phase = .idle
    }

    func clean() async {
        let items = selectedItems
        guard !items.isEmpty else { return }
        let cleaner = dependencies.cleaner
        var errors: [String] = []
        var cleanedIDs = Set<String>()
        var freed: Int64 = 0
        var trashed: Int64 = 0

        for (index, item) in items.enumerated() {
            phase = .cleaning(done: index, total: items.count, current: item.title)
            let outcome = await Task.detached(priority: .userInitiated) { cleaner.clean(item) }.value
            if let error = outcome.error {
                errors.append("\(item.title): \(error)")
            } else {
                cleanedIDs.insert(item.id)
            }
        }

        // A command can exit successfully without removing anything, so check before claiming space back.
        phase = .verifying
        let stillThere = await itemsStillPresent(items.filter { cleanedIDs.contains($0.id) })
        for item in stillThere {
            cleanedIDs.remove(item.id)
            errors.append("\(item.title): still there after cleaning")
        }
        for item in items where cleanedIDs.contains(item.id) {
            if item.action.movesToTrash { trashed += item.size } else { freed += item.size }
        }

        for index in categories.indices {
            categories[index].items.removeAll { cleanedIDs.contains($0.id) }
        }
        categories.removeAll { $0.items.isEmpty }
        selection.subtract(cleanedIDs)
        saveScan()
        refreshDisk()
        phase = .finished(freed: freed, trashed: trashed, cleaned: cleanedIDs.count, errors: errors)

        // Then bring the whole list in line with the disk.
        Task { await rescan() }
    }

    /// Cleaned items that are in fact still there: files or folders left on disk, or, for commands,
    /// items their scanner still finds at about the same size.
    private func itemsStillPresent(_ items: [CleanupItem]) async -> [CleanupItem] {
        var stillThere: [CleanupItem] = []
        var commandItems: [CleanupItem] = []
        for item in items {
            switch item.action {
            case .removePaths(let urls), .moveToTrash(let urls):
                if urls.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) { stillThere.append(item) }
            case .removeWorktree(_, let worktree, _):
                if FileManager.default.fileExists(atPath: worktree.path) { stillThere.append(item) }
            case .command:
                commandItems.append(item)
            case .keep:
                stillThere.append(item)
            }
        }
        guard !commandItems.isEmpty else { return stillThere }

        let categoryIDs = Set(commandItems.compactMap { item in categories.first { $0.items.contains { $0.id == item.id } }?.id })
        var fresh: [CleanupItem] = []
        for await snapshot in dependencies.engine.run(context: scanContext, only: categoryIDs) {
            fresh = snapshot.categories.flatMap(\.items)
        }
        for item in commandItems {
            if let again = fresh.first(where: { $0.id == item.id }), again.size >= item.size / 2 {
                stillThere.append(item)
            }
        }
        return stillThere
    }

    // MARK: Suggestions

    /// The suggestion shown for one of your files: the on-device model's when enabled and ready,
    /// otherwise the fixed one.
    func suggestion(for item: CleanupItem) -> (text: String, isGenerated: Bool)? {
        if settings.smartSuggestions, let generated = suggestions.text(for: item) {
            return (generated, true)
        }
        return item.reason.map { ($0, false) }
    }

    /// What a project is: the on-device model's one-liner when enabled and ready, otherwise the plain line.
    func projectBlurb(for item: CleanupItem) -> (text: String, isGenerated: Bool)? {
        guard let project = item.project else { return nil }
        if settings.smartSuggestions, project.wantsModelSummary, let generated = suggestions.text(for: item) {
            return (generated, true)
        }
        return project.plainBlurb.map { ($0, false) }
    }

    func requestSuggestion(for item: CleanupItem) {
        guard settings.smartSuggestions else { return }
        suggestions.request(item)
    }

    // MARK: Misc

    /// The read-only helper you give Full Disk Access, when the app has one.
    var measureHelper: URL? { dependencies.measureHelper }

    /// Shows Vibe Clean Measure in Finder and opens Full Disk Access, where it's added with + or by dragging it.
    /// Without the helper, opens Storage, which also measures what's private.
    func openPrivateFolderAccess() {
        let pane = measureHelper == nil
            ? "x-apple.systempreferences:com.apple.settings.Storage"
            : "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        if let helper = measureHelper {
            NSWorkspace.shared.activateFileViewerSelecting([helper])
        }
        if let url = URL(string: pane) {
            NSWorkspace.shared.open(url)
        }
    }

    func reveal(_ item: CleanupItem) {
        guard let url = item.revealURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

enum CheckState {
    case on, off, mixed
}
