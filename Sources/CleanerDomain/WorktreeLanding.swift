import Foundation

/// Whether everything in a worktree is in the main branch, to tell at a glance which ones can go.
public enum WorktreeLanding: Sendable, Hashable {
    /// Every commit is in the main branch and nothing is uncommitted.
    case landed
    /// Some commit or uncommitted change isn't there.
    case pending
    /// There's nothing to compare: git doesn't list the folder, or the repository has no main branch.
    case unknown
}

extension WorktreeInfo {
    public var landing: WorktreeLanding {
        if isLeftover || base == nil { return .unknown }
        return isMerged ? .landed : .pending
    }

    /// "In main", "Not in main". The remote's name is left out: "origin/main" reads "main".
    public var landingLabel: String {
        guard !isLeftover else { return "Not in git" }
        guard let base else { return "No main branch" }
        let branch = base.hasPrefix("origin/") ? String(base.dropFirst("origin/".count)) : base
        return isMerged ? "In \(branch)" : "Not in \(branch)"
    }

    /// The little there is to add to the label: "2 uncommitted · 3 commits, on no branch". Nil when it says it all.
    public var landingNote: String? {
        var parts: [String] = []
        if !uncommitted.isEmpty { parts.append("\(uncommitted.count) uncommitted") }
        if !isLeftover, merge == nil, unmergedCommits > 0 {
            parts.append((unmergedCommits == 1 ? "1 commit" : "\(unmergedCommits) commits") + (commitsKeptOn == nil ? ", on no branch" : ""))
        }
        if isLocked { parts.append("locked") }
        if hasSubmodules { parts.append("has submodules") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
