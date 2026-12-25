import Foundation

/// How long ago something was last used, as a hint of whether it can go: the older, the safer to clean.
public enum AgeBand: Sendable, Hashable {
    /// Used in the last two days, so it may still be in use.
    case recent
    /// Neither: used in the last month.
    case middling
    /// Not used for a month or more.
    case old

    public init(lastUsed: Date, now: Date) {
        let days = now.timeIntervalSince(lastUsed) / 86_400
        self = days < 2 ? .recent : days < 30 ? .middling : .old
    }
}
