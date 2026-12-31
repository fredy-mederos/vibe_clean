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
/// shows, macOS and apps, your projects' own files, Photos and the apps' data, and the rest it can't name.
public struct DiskBreakdown: Sendable, Equatable {
    /// The category of macOS and the apps (`SystemScanner`), counted on its own line.
    public static let systemCategoryID = "system"
    /// The category of your projects' own files (`ProjectFilesScanner`), counted on its own line.
    public static let projectFilesCategoryID = "sources"
    /// The category of Photos, Mail, Messages and the apps' data (`ProtectedDataScanner`), on its own line.
    public static let protectedCategoryID = "protected"
    /// The category of the rest by folder (`OtherDataScanner`): Library, hidden folders, macOS's data.
    public static let otherDataCategoryID = "other"

    public var disk: DiskSpace
    /// What the listed items free when cleaned.
    public var cleanable: Int64
    /// What listed items take but cleaning doesn't free: kept items, and the parts of an item that aren't offered.
    public var shownOnly: Int64
    /// macOS, its downloads and the apps.
    public var system: Int64
    /// Your projects' sources and assets: what's in the project folders besides the listed items.
    public var projectFiles: Int64
    /// Photos, Mail, Messages, the apps' data and the Trash, as far as macOS lets Vibe Clean measure them.
    public var protectedData: Int64
    /// Your home's other folders, the apps' data in your Library and macOS's own data, by folder.
    public var otherData: Int64
    /// The titles of protected items macOS didn't let Vibe Clean measure at all: they are in `everythingElse`.
    public var unreadable: [String]

    /// Whether macOS runs from this disk: an external one has no line for it.
    public var hasSystem: Bool

    public init(disk: DiskSpace, categories: [CleanupCategory], hasSystem: Bool = true) {
        self.disk = disk
        self.hasSystem = hasSystem
        var totals: [Part: Int64] = [:]
        var unreadable: [String] = []
        for category in categories {
            for item in category.items {
                switch category.id {
                case Self.systemCategoryID: totals[.system, default: 0] += item.diskSize
                case Self.projectFilesCategoryID: totals[.projectFiles, default: 0] += item.diskSize
                case Self.protectedCategoryID:
                    totals[.protectedData, default: 0] += item.diskSize
                    if item.isUnreadable { unreadable.append(item.title) }
                case Self.otherDataCategoryID:
                    totals[.otherData, default: 0] += item.diskSize
                    if item.isUnreadable { unreadable.append(item.title) }
                default:
                    if item.isKept {
                        totals[.shownOnly, default: 0] += item.diskSize
                    } else {
                        totals[.cleanable, default: 0] += item.size
                        totals[.shownOnly, default: 0] += item.diskSize - item.size
                    }
                }
            }
        }
        cleanable = totals[.cleanable] ?? 0
        shownOnly = totals[.shownOnly] ?? 0
        system = totals[.system] ?? 0
        projectFiles = totals[.projectFiles] ?? 0
        protectedData = totals[.protectedData] ?? 0
        otherData = totals[.otherData] ?? 0
        self.unreadable = unreadable
    }

    /// Used space that no listed item accounts for: what macOS doesn't let Vibe Clean read, the apps' settings
    /// and caches in your Library, and hidden folders no category names.
    public var everythingElse: Int64 {
        max(disk.used - cleanable - shownOnly - system - projectFiles - protectedData - otherData, 0)
    }

    /// The lines in the order they're shown, each with what it takes. Free space comes last. A line with nothing
    /// in it is left out, except the first three (two on an external disk) and free space.
    public var parts: [(part: Part, bytes: Int64)] {
        let all: [(part: Part, bytes: Int64)] = [
            (.cleanable, cleanable), (.shownOnly, shownOnly), (.system, system), (.projectFiles, projectFiles),
            (.protectedData, protectedData), (.otherData, otherData), (.everythingElse, everythingElse), (.free, disk.available),
        ]
        return all.filter { part, bytes in
            bytes > 0 || ![.projectFiles, .protectedData, .otherData].contains(part) && (part != .system || hasSystem)
        }
    }

    /// What "Everything else" holds, said in a line: names what couldn't be measured when there is some.
    public var everythingElseNote: String? {
        guard !unreadable.isEmpty else {
            return "What macOS and APFS don't show any app: data only macOS reads, and space APFS counts differently than the folders do."
        }
        return "Includes \(Self.list(unreadable)), which macOS doesn't let Vibe Clean measure, and space APFS counts differently than the folders do."
    }

    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    public enum Part: String, Sendable, CaseIterable {
        case cleanable, shownOnly, system, projectFiles, protectedData, otherData, everythingElse, free

        public var label: String {
            switch self {
            case .cleanable: "Vibe Clean can clean"
            case .shownOnly: "Listed, not cleaned here"
            case .system: "macOS and apps"
            case .projectFiles: "Your projects' files"
            case .protectedData: "Photos, Mail and apps' data"
            case .otherData: "Other data"
            case .everythingElse: "Everything else"
            case .free: "Free"
            }
        }

        public var explanation: String {
            switch self {
            case .cleanable: "What the items in the list free when you clean them."
            case .shownOnly: "Kept items, like simulator runtimes, game engines and the Claude app's data, and the parts of a worktree that aren't offered."
            case .system: "macOS itself, what it downloaded (Apple Intelligence models, voices) and the apps."
            case .projectFiles: "Your projects' sources and assets: what the project folders hold besides the build folders, worktrees and other items listed above."
            case .protectedData: "Your Photos library, Mail, Messages, the apps' own data and the Trash. Never cleaned here."
            case .otherData: "The rest by folder: your Documents and Downloads, hidden tool folders, what apps keep in your Library, and macOS's logs, caches and temporary files; on an external disk, its folders without projects. Never cleaned here."
            case .everythingElse: "What no line can name: what macOS doesn't let any app read, like Spotlight's index, and space APFS counts differently than the folders do, like data shared between copies. System Settings → General → Storage shows more."
            case .free: "Free space as Finder shows it, with what macOS frees by itself when it needs room."
            }
        }
    }
}
