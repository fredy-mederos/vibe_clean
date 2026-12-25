import CleanerDomain
import Foundation
import Testing

/// What a row says at a glance: whether a worktree is in main, and whether something is old enough to go.
@Suite struct GlanceTests {
    private func worktree(base: String? = "main", merge: WorktreeInfo.Merge? = nil) -> WorktreeInfo {
        WorktreeInfo(path: URL(fileURLWithPath: "/u/dev/app-x"), gitDir: URL(fileURLWithPath: "/u/dev/app/.git"),
                     repositoryName: "app", head: "0c2d7606e742", branch: "x", base: base, merge: merge)
    }

    @Test func worktreeInMainSaysOnlyThat() {
        let info = worktree(base: "origin/main", merge: .squashed)
        #expect(info.landing == .landed)
        #expect(info.landingLabel == "In main")
        #expect(info.landingNote == nil)
    }

    @Test func lockedWorktreeInMainIsStillInMain() {
        var info = worktree(merge: .contained)
        info.isLocked = true
        #expect(info.landing == .landed)
        #expect(info.landingNote == "locked")
    }

    @Test func worktreeWithCommitsOfItsOwnIsNotInMain() {
        var info = worktree(base: "origin/develop")
        info.unmergedCommits = 1
        #expect(info.landing == .pending)
        #expect(info.landingLabel == "Not in develop")
        #expect(info.landingNote == "1 commit")
        info.branch = nil
        info.unmergedCommits = 1234
        info.uncommitted = ["a", "b"]
        #expect(info.landingNote == "2 uncommitted · 1234 commits, on no branch")
    }

    /// Its commits are in main, but removing it would lose the changes: no check.
    @Test func uncommittedChangesAreNotInMain() {
        var info = worktree(merge: .contained)
        info.uncommitted = ["a"]
        #expect(info.landing == .pending)
        #expect(info.landingLabel == "Not in main")
        #expect(info.landingNote == "1 uncommitted")
    }

    @Test func withoutAnythingToCompareItIsUnknown() {
        #expect(worktree(base: nil).landing == .unknown)
        #expect(worktree(base: nil).landingLabel == "No main branch")
        var leftover = worktree(base: nil)
        leftover.isLeftover = true
        #expect(leftover.landing == .unknown)
        #expect(leftover.landingLabel == "Not in git")
        #expect(leftover.landingNote == nil)
    }

    @Test func agesFromInUseToOld() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func band(_ days: Double) -> AgeBand { AgeBand(lastUsed: now.addingTimeInterval(-days * 86_400), now: now) }
        #expect([0, 1, 1.9].map(band) == [.recent, .recent, .recent])
        #expect([2, 14, 29.9].map(band) == [.middling, .middling, .middling])
        #expect([30, 900].map(band) == [.old, .old])
        #expect(band(-1) == .recent)
    }
}
