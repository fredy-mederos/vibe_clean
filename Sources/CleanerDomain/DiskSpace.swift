import Foundation

public struct DiskSpace: Sendable, Equatable {
    public var total: Int64
    /// Free space as Finder reports it (includes purgeable space macOS can reclaim on demand).
    public var available: Int64
    /// The part of `available` that holds data macOS frees only when space is needed (iCloud copies, caches it
    /// manages). Zero when the volume doesn't say.
    public var purgeable: Int64

    public init(total: Int64, available: Int64, purgeable: Int64 = 0) {
        self.total = total
        self.available = available
        self.purgeable = purgeable
    }

    public var used: Int64 { max(total - available, 0) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

/// Where the used space goes, so the parts add up to what Finder shows: what Vibe Clean can clean, what it only
/// shows, macOS and apps, and everything else it doesn't measure.
public struct DiskBreakdown: Sendable, Equatable {
    /// The category of macOS and the apps (`SystemScanner`), counted on its own line.
    public static let systemCategoryID = "system"

    public var disk: DiskSpace
    /// What the listed items free when cleaned.
    public var cleanable: Int64
    /// What listed items take but cleaning doesn't free: kept items, and the parts of an item that aren't offered.
    public var shownOnly: Int64
    /// macOS, its downloads and the apps.
    public var system: Int64

    public init(disk: DiskSpace, categories: [CleanupCategory]) {
        self.disk = disk
        var cleanable: Int64 = 0
        var shownOnly: Int64 = 0
        var system: Int64 = 0
        for category in categories {
            for item in category.items {
                if category.id == Self.systemCategoryID {
                    system += item.diskSize
                } else if item.isKept {
                    shownOnly += item.diskSize
                } else {
                    cleanable += item.size
                    shownOnly += item.diskSize - item.size
                }
            }
        }
        self.cleanable = cleanable
        self.shownOnly = shownOnly
        self.system = system
    }

    /// Used space that no listed item accounts for: your own files, the projects' sources, Photos, Mail, apps'
    /// data, and folders macOS doesn't let other apps read.
    public var everythingElse: Int64 { max(disk.used - cleanable - shownOnly - system, 0) }

    /// The lines in the order they're shown, each with what it takes. Free space comes last.
    public var parts: [(part: Part, bytes: Int64)] {
        [(.cleanable, cleanable), (.shownOnly, shownOnly), (.system, system), (.everythingElse, everythingElse), (.free, disk.available)]
    }

    public enum Part: String, Sendable, CaseIterable {
        case cleanable, shownOnly, system, everythingElse, free

        public var label: String {
            switch self {
            case .cleanable: "Vibe Clean can clean"
            case .shownOnly: "Listed, not cleaned here"
            case .system: "macOS and apps"
            case .everythingElse: "Everything else"
            case .free: "Free"
            }
        }

        public var explanation: String {
            switch self {
            case .cleanable: "What the items in the list free when you clean them."
            case .shownOnly: "Kept items, like simulator runtimes, game engines and the Claude app's data, and the parts of a worktree that aren't offered."
            case .system: "macOS itself, what it downloaded (Apple Intelligence models, voices) and the apps."
            case .everythingElse: "Your own files and the projects' sources, Photos, Mail, Messages, apps' data, the Trash, and folders macOS doesn't let other apps read. System Settings → General → Storage shows them."
            case .free: "Free space as Finder shows it, with what macOS frees by itself when it needs room."
            }
        }
    }
}
