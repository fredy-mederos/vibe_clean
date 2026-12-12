import CleanerApplication
import CleanerDomain
import Foundation

public struct ScanCacheStore: ValueStore {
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

    /// Nil forgets the last scan.
    public func save(_ scan: SavedScan?) throws {
        guard let scan else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(scan).write(to: fileURL, options: .atomic)
    }
}
