import CleanerApplication
import CleanerDomain
import Foundation

extension CleanupItem {
    /// Placeholder in reason, cost and afterCleaning texts, replaced with the measured size ("~1.1 GB").
    static let sizePlaceholder = "{size}"

    /// Convenience for the common "delete these folders" item. Returns nil when nothing exists.
    static func folders(
        id: String,
        title: String,
        detail: String? = nil,
        urls: [URL],
        safety: Safety,
        reason: String?,
        cost: String?,
        costLevel: CostLevel?,
        afterCleaning: String? = nil,
        revealURL: URL? = nil,
        blockers: [Blocker] = [],
        lastUsed: Date? = nil
    ) -> CleanupItem? {
        let existing = urls.filter(FileInfo.exists)
        guard !existing.isEmpty else { return nil }
        let size = DirectorySize.reclaimableSize(of: existing)
        let fill = { (text: String?) in
            text?.replacingOccurrences(of: sizePlaceholder, with: "~\(ByteFormat.short(size))")
        }
        return CleanupItem(
            id: id,
            title: title,
            detail: detail,
            size: size,
            safety: safety,
            action: .removePaths(existing),
            reason: fill(reason),
            cost: fill(cost),
            costLevel: costLevel,
            afterCleaning: fill(afterCleaning),
            revealURL: revealURL ?? existing.first,
            blockers: blockers,
            lastUsed: lastUsed
        )
    }
}
