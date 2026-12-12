import Foundation

/// The last finished scan, saved so the list shows as soon as the app opens instead of after the next scan.
/// Its items are marked stale until the new scan measures them again, and can't be selected until then.
public struct SavedScan: Codable, Sendable {
    public var date: Date
    public var categories: [CleanupCategory]

    public init(date: Date, categories: [CleanupCategory]) {
        self.date = date
        self.categories = categories
    }
}

public struct ScanCacheStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = ScanCacheStore.defaultURL) {
        self.fileURL = fileURL
    }

    public static var defaultURL: URL {
        SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("last-scan.json")
    }

    /// Nil when there's none, or it was written by a version whose items this one can't read.
    public func load() -> SavedScan? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SavedScan.self, from: data)
    }

    public func save(_ scan: SavedScan) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(scan).write(to: fileURL, options: .atomic)
    }
}

public enum ScanMerge {
    /// What to show while a scan runs: its results so far, and the items of the previous list it hasn't measured
    /// again yet (`stale`). Categories follow `order`, the scanners' category IDs.
    public static func merge(
        fresh: [CleanupCategory],
        previous: [CleanupCategory],
        order: [String] = ScanEngine.scanners.map(\.categoryID)
    ) -> (categories: [CleanupCategory], stale: Set<String>) {
        let freshByID = Dictionary(fresh.map { ($0.id, $0) }) { first, _ in first }
        let previousByID = Dictionary(previous.map { ($0.id, $0) }) { first, _ in first }
        let ids = order + (fresh + previous).map(\.id).filter { !order.contains($0) }
        var stale = Set<String>()
        var seenIDs = Set<String>()
        let categories = ids.compactMap { id -> CleanupCategory? in
            guard seenIDs.insert(id).inserted else { return nil }
            let new = freshByID[id]
            let measured = Set(new?.items.map(\.id) ?? [])
            let waiting = (previousByID[id]?.items ?? []).filter { !measured.contains($0.id) }
            stale.formUnion(waiting.map(\.id))
            guard var category = new ?? previousByID[id] else { return nil }
            category.items = (new?.items ?? []) + waiting
            return category.items.isEmpty ? nil : category
        }
        return (categories, stale)
    }
}
