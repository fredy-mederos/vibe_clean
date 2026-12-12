import Foundation

/// A build folder that wasn't offered, and why ("not ignored by git").
public struct SkippedFolder: Sendable, Hashable, Codable {
    public var url: URL
    public var reason: String

    public init(url: URL, reason: String) {
        self.url = url
        self.reason = reason
    }
}
