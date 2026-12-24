import CleanerApplication
import CleanerDomain
import Foundation

/// Your Photos library, Mail, Messages, the apps' own data and the Trash: listed so you know what they take, and
/// never cleaned here. macOS keeps most of them from apps without Full Disk Access, so the app measures them with
/// its read-only helper; when that can't read them either, the item says it couldn't be measured instead of guessing.
public struct ProtectedDataScanner: CleanupScanner {
    public let categoryID = DiskBreakdown.protectedCategoryID
    public let title = "Photos, Mail and apps' data"
    public let symbol = "lock.shield"

    let measurer: any FolderMeasuring

    public init(measurer: any FolderMeasuring = LocalFolderMeasurer()) {
        self.measurer = measurer
    }

    struct Place: Sendable {
        var id: String
        var title: String
        var folders: [String]
        var reason: String
        var afterCleaning: String
    }

    static let places: [Place] = [
        Place(
            id: "mail",
            title: "Mail",
            folders: ["Library/Mail"],
            reason: "Your mail and its attachments, as the Mail app keeps them on this Mac.",
            afterCleaning: "Mail can keep less on the Mac: in Mail's settings, choose not to download attachments, or remove accounts you don't use."
        ),
        Place(
            id: "messages",
            title: "Messages",
            folders: ["Library/Messages"],
            reason: "Your conversations in Messages, with their photos and videos.",
            afterCleaning: "System Settings → General → Storage → Messages lists the biggest attachments to delete."
        ),
        Place(
            id: "apps",
            title: "Apps' own data",
            folders: ["Library/Containers", "Library/Group Containers"],
            reason: "What apps from the App Store keep for themselves, like WhatsApp's and Telegram's chats and media, Notes, and the apps' caches.",
            afterCleaning: "Each app clears its own data from its settings; removing an app leaves this until you delete it."
        ),
        Place(
            id: "trash",
            title: "Trash",
            folders: [".Trash"],
            reason: "What you moved to the Trash: it still takes space until you empty it.",
            afterCleaning: "Empty the Trash in Finder to free it."
        ),
    ]

    public func probes(in context: ScanContext) -> [ItemProbe] {
        let libraries = FileInfo.subdirectories(of: context.path("Pictures"))
            .filter { $0.pathExtension == "photoslibrary" }
            .map { library in
                Place(
                    id: "photos:\(library.lastPathComponent)",
                    title: library.deletingPathExtension().lastPathComponent == "Photos Library"
                        ? "Photos library" : library.deletingPathExtension().lastPathComponent,
                    folders: ["Pictures/\(library.lastPathComponent)"],
                    reason: "Your photos and videos, as the Photos app keeps them on this Mac.",
                    afterCleaning: "With iCloud Photos on, choose Optimize Mac Storage in Photos' settings to keep smaller copies here."
                )
            }
        let places = (libraries + Self.places).map { place in
            (place: place, folders: place.folders.map(context.path).filter(FileInfo.isDirectory))
        }.filter { !$0.folders.isEmpty }
        guard !places.isEmpty else { return [] }
        let measurer = measurer
        // One measurement for all of them: the helper is started once.
        return [ItemProbe {
            let sizes = measurer.measure(places.flatMap(\.folders))
            var next = sizes.makeIterator()
            return places.compactMap { place, folders in
                let measured = folders.compactMap { _ in next.next() }
                return Self.item(for: place, folders: folders, sizes: measured)
            }
        }]
    }

    static func item(for place: Place, folders: [URL], sizes: [FolderSize]) -> CleanupItem? {
        guard !sizes.isEmpty else { return nil }
        let coverage: Coverage? = sizes.allSatisfy(\.closed) ? .unreadable
            : (sizes.contains { $0.closed || $0.unreadableFolders > 0 } ? .partial : nil)
        let detail = switch coverage {
        case .unreadable: "Can't measure · macOS keeps it private"
        case .partial: "At least this · macOS keeps part of it private"
        case nil: "Kept · never cleaned here"
        }
        return CleanupItem(
            id: "protected.\(place.id)",
            title: place.title,
            detail: detail,
            size: sizes.reduce(0) { $0 + $1.bytes },
            safety: .personal,
            action: .keep,
            reason: place.reason,
            cost: "What isn't in iCloud or a backup can't be recovered",
            costLevel: .dataLoss,
            afterCleaning: place.afterCleaning,
            revealURL: folders.first,
            measuredFolders: folders,
            coverage: coverage
        )
    }
}
