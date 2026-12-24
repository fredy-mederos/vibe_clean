import Foundation

/// What a folder takes, and whether macOS let the measurer in.
public struct FolderSize: Sendable, Codable, Equatable {
    public var path: String
    public var bytes: Int64
    /// Folders inside it that couldn't be read: the size is at least `bytes`.
    public var unreadableFolders: Int
    /// The folder itself couldn't be opened: nothing in it was measured.
    public var closed: Bool

    public init(path: String, bytes: Int64, unreadableFolders: Int, closed: Bool) {
        self.path = path
        self.bytes = bytes
        self.unreadableFolders = unreadableFolders
        self.closed = closed
    }
}

/// Measures folders macOS may keep private (Photos, Mail, other apps' data). The app's adapter asks a helper that
/// can only read; without it, the folders are measured in-process as far as macOS allows.
public protocol FolderMeasuring: Sendable {
    /// One answer for each folder, in order.
    func measure(_ folders: [URL]) -> [FolderSize]
}
