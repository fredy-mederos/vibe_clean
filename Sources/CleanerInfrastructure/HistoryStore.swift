import CleanerApplication
import CleanerDomain
import Foundation

public struct HistoryStore: ValueStore {
    public let fileURL: URL

    public init(fileURL: URL = HistoryStore.defaultURL) {
        self.fileURL = fileURL
    }

    public static var defaultURL: URL {
        SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("history.json")
    }

    public func load() -> SpaceHistory {
        guard let data = try? Data(contentsOf: fileURL) else { return SpaceHistory() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(SpaceHistory.self, from: data)) ?? SpaceHistory()
    }

    public func save(_ history: SpaceHistory) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(history).write(to: fileURL, options: .atomic)
    }
}
