import Foundation

/// What cleaning one item did: nothing went wrong, or why it didn't clean.
public struct CleanupOutcome: Sendable {
    public var item: CleanupItem
    public var error: String?
    public var succeeded: Bool { error == nil }

    public init(item: CleanupItem, error: String? = nil) {
        self.item = item
        self.error = error
    }
}
