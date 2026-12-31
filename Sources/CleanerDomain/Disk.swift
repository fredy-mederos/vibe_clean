import Foundation

/// A disk Vibe Clean shows with its own ring: the startup disk, or an external one that's connected.
public struct Disk: Identifiable, Sendable, Equatable {
    /// The startup disk's ID. External disks use their volume's UUID, which survives renaming and reconnecting.
    public static let startupID = "startup"

    public let id: String
    public var name: String
    /// Where it's mounted: "/" or "/Volumes/<name>".
    public var root: URL
    public var space: DiskSpace

    public init(id: String, name: String, root: URL, space: DiskSpace) {
        self.id = id
        self.name = name
        self.root = root
        self.space = space
    }

    public var isStartup: Bool { id == Self.startupID }

    /// Whether `url` is on it, by its path. The startup disk holds whatever no external disk does, so ask
    /// `[Disk].disk(holding:)` for that.
    func holds(_ url: URL) -> Bool {
        ProjectLocations.isInside(url.standardizedFileURL.path, root.standardizedFileURL.path)
    }
}

extension [Disk] {
    public var startup: Disk? { first(where: \.isStartup) }
    public var external: [Disk] { filter { !$0.isStartup } }

    /// The disk an item takes space on. Items with no place of their own (a tool's command) are the Mac's.
    public func disk(holding item: CleanupItem) -> Disk? {
        item.locations.first.map(disk(holding:)) ?? startup
    }

    public func disk(holding url: URL) -> Disk? {
        external.first { $0.holds(url) } ?? startup
    }

    /// The categories with only what's on one disk. Nil keeps every disk's.
    public func categories(_ categories: [CleanupCategory], on id: Disk.ID?) -> [CleanupCategory] {
        guard let id else { return categories }
        return categories.keepingItems { disk(holding: $0)?.id == id }
    }

    /// Without what was on a disk that isn't connected now, or that you turned off: its size would count as the
    /// Mac's, and it can't be cleaned.
    public func withoutMissingDisks(_ categories: [CleanupCategory]) -> [CleanupCategory] {
        categories.keepingItems { item in
            guard let place = item.locations.first else { return true }
            return disk(holding: place)?.isStartup == false || !ProjectLocations.isInside(place.standardizedFileURL.path, "/Volumes")
        }
    }

    /// The locations to scan now: those on the Mac and on these disks, each once.
    public func reachable(_ locations: [URL]) -> [URL] {
        var seen = Set<String>()
        return locations.filter { location in
            let path = location.standardizedFileURL.path
            let isReachable = !ProjectLocations.isInside(path, "/Volumes") || external.contains { $0.holds(location) }
            return isReachable && seen.insert(path).inserted
        }
    }
}

extension [CleanupCategory] {
    /// Only the items that pass, without the categories left empty.
    public func keepingItems(_ isIncluded: (CleanupItem) -> Bool) -> [CleanupCategory] {
        compactMap { category in
            var category = category
            category.items = category.items.filter(isIncluded)
            return category.items.isEmpty ? nil : category
        }
    }
}
