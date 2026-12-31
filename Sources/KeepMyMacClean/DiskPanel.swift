import CleanerDomain
import Foundation

/// The disks connected now, the ones you turned off, and the one you picked to look at.
struct DiskPanel: Equatable {
    /// The startup disk and every external one connected, also those turned off.
    var connected: [Disk] = []
    /// External disks turned off in Settings, by ID.
    var ignored: [String] = [] {
        didSet { forgetMissingPick() }
    }
    /// Show only this disk. Nil shows them all.
    private(set) var picked: Disk.ID?

    /// The ones with a ring: the startup disk, then the external ones you didn't turn off.
    var all: [Disk] { connected.filter { $0.isStartup || !ignored.contains($0.id) } }
    var isSeveral: Bool { all.count > 1 }
    /// The one you picked, or all of them.
    var shown: [Disk] { all.filter { picked == nil || $0.id == picked } }

    /// Replaces the connected disks. Whether an external one came or went.
    mutating func update(_ disks: [Disk]) -> Bool {
        let changed = Set(disks.external.map(\.id)) != Set(connected.external.map(\.id))
        connected = disks
        forgetMissingPick()
        return changed
    }

    mutating func toggle(_ disk: Disk) { picked = picked == disk.id ? nil : disk.id }
    mutating func showAll() { picked = nil }

    private mutating func forgetMissingPick() {
        if !all.contains(where: { $0.id == picked }) { picked = nil }
    }

    /// Every category with only what's on the disk you picked.
    func onShownDisks(_ categories: [CleanupCategory]) -> [CleanupCategory] { all.categories(categories, on: picked) }

    /// Where a disk's used space goes, adding up to what Finder shows.
    func breakdown(of disk: Disk, categories: [CleanupCategory]) -> DiskBreakdown {
        DiskBreakdown(disk: disk.space, categories: all.categories(categories, on: disk.id), hasSystem: disk.isStartup)
    }

    /// The external disk an item is on, when the list mixes disks and it's worth saying.
    func externalDiskToName(for item: CleanupItem) -> Disk? {
        guard picked == nil, isSeveral, let disk = all.disk(holding: item), !disk.isStartup else { return nil }
        return disk
    }

    /// What these items take on each disk, for the disks that have some.
    func sizes(of items: [CleanupItem]) -> [(disk: Disk, bytes: Int64)] {
        all.compactMap { disk in
            let onIt = items.filter { all.disk(holding: $0)?.id == disk.id }
            return onIt.isEmpty ? nil : (disk, onIt.reduce(0) { $0 + $1.size })
        }
    }

    /// The startup disk is low by the alert's threshold. An external disk can be smaller than that threshold, so it's
    /// low at a tenth of its size at most.
    static func status(of disk: Disk, threshold: Int64) -> AppModel.SpaceStatus {
        let threshold = disk.isStartup ? threshold : min(threshold, disk.space.total / 10)
        if disk.space.available < threshold { return .low }
        return disk.space.available < threshold * 2 ? .tight : .good
    }
}
