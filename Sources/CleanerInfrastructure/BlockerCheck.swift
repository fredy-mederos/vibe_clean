import AppKit
import CleanerApplication
import CleanerDomain
import Foundation

/// Running apps from NSWorkspace, other processes by `pgrep`.
public struct BlockerCheck: BlockerChecking {
    public init() {}

    /// The blockers among `blockers` that are running right now.
    @MainActor
    public func running(_ blockers: [Blocker]) -> [Blocker] {
        let runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return Set(blockers).filter { blocker in
            if blocker.bundleIDs.contains(where: runningBundleIDs.contains) { return true }
            if let pattern = blocker.processPattern {
                return (try? CommandRunner.run("/usr/bin/pgrep", ["-f", pattern], timeout: 5))?.status == 0
            }
            return false
        }
        .sorted { $0.name < $1.name }
    }
}
