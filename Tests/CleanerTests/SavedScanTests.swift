import Foundation
import Testing
@testable import CleanerApplication
@testable import CleanerDomain
@testable import CleanerInfrastructure

@Suite struct SavedScanTests {
    func item(_ id: String, size: Int64 = 5_000_000) -> CleanupItem {
        CleanupItem(id: id, title: id, size: size, safety: .safe, action: .removePaths([URL(fileURLWithPath: "/u/\(id)")]))
    }

    func category(_ id: String, _ items: [CleanupItem]) -> CleanupCategory {
        CleanupCategory(id: id, title: id, symbol: "folder", items: items)
    }

    @Test func savesAndLoadsEveryKindOfItem() throws {
        let home = try TestHome()
        let store = ScanCacheStore(fileURL: home.path("Support/last-scan.json"))
        #expect(store.load() == nil)

        var worktree = WorktreeInfo(path: URL(fileURLWithPath: "/u/dev/app/.claude/worktrees/x"), gitDir: URL(fileURLWithPath: "/u/dev/app/.git"),
                                    repositoryName: "app", tool: "Claude Code", head: "0c2d7606e742", branch: "x")
        worktree.merge = .rebased
        worktree.lastActivity = Date(timeIntervalSince1970: 1_800_000_000)
        let items = [
            CleanupItem(id: "w", title: "x", size: 3, footprint: 9, safety: .review,
                        action: .removeWorktree(gitDir: worktree.gitDir, worktree: worktree.path, head: worktree.head),
                        cost: "c", costLevel: .loseOption, blockers: [.xcode], lastUsed: worktree.lastActivity, dateKind: .opened,
                        worktree: worktree, skipped: [SkippedFolder(url: URL(fileURLWithPath: "/u/a"), reason: "not ignored")]),
            CleanupItem(id: "k", title: "runtime", size: 8, safety: .review, action: .keep),
            CleanupItem(id: "c", title: "sim", size: 2, safety: .safe, action: .command(executable: "/usr/bin/xcrun", arguments: ["simctl", "delete", "A"])),
            CleanupItem(id: "t", title: "movie", size: 1, safety: .personal, action: .moveToTrash([URL(fileURLWithPath: "/u/m.mp4")]),
                        project: ProjectProfile(name: "app", stack: "Xcode", lastCommit: Date(timeIntervalSince1970: 1_700_000_000))),
        ]
        let saved = SavedScan(date: Date(timeIntervalSince1970: 1_800_000_100), categories: [category("a", items)])
        try store.save(saved)
        let loaded = try #require(store.load())
        #expect(loaded.date == saved.date)
        #expect(loaded.categories.map(\.id) == ["a"])
        #expect(loaded.categories[0].items == items)
    }

    @Test func aBrokenFileIsIgnored() throws {
        let home = try TestHome()
        let file = try home.file("Support/last-scan.json", contents: "{ not json")
        #expect(ScanCacheStore(fileURL: file).load() == nil)
    }

    @Test func earlierItemsStayUntilMeasuredAgain() {
        let previous = [category("projects", [item("p1"), item("p2")]), category("xcode", [item("x1")])]
        let fresh = [category("projects", [item("p2", size: 7_000_000)])]
        let merged = ScanMerge.merge(fresh: fresh, previous: previous, order: ["projects", "worktrees", "xcode"])
        #expect(merged.categories.map(\.id) == ["projects", "xcode"])
        // The fresh measurement wins; the others wait, marked stale.
        #expect(merged.categories[0].items.map(\.id) == ["p2", "p1"])
        #expect(merged.categories[0].items[0].size == 7_000_000)
        #expect(merged.stale == ["p1", "x1"])

        // A category the new scan found first comes in its place.
        let more = ScanMerge.merge(fresh: fresh + [category("worktrees", [item("w1")])], previous: previous, order: ["projects", "worktrees", "xcode"])
        #expect(more.categories.map(\.id) == ["projects", "worktrees", "xcode"])
    }
}
