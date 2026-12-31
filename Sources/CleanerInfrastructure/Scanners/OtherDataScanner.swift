import CleanerApplication
import CleanerDomain
import Foundation

/// The rest of the disk, by folder: your home's other folders (Documents, Downloads, hidden tool folders like
/// `.codex`), what apps keep in your Library, and macOS's own logs, caches and temporary files. Listed so
/// "Everything else" holds only what no one can name, and never cleaned here. What other lines already list inside
/// these folders is taken out of them (`ScanEngine.withNestedSizesTakenOut`). Measured by the read-only helper, as
/// most of it is private to apps without Full Disk Access.
public struct OtherDataScanner: CleanupScanner {
    public let categoryID = DiskBreakdown.otherDataCategoryID
    public let title = "Other data"
    public let symbol = "folder.badge.questionmark"

    let measurer: any FolderMeasuring
    /// Folders smaller than this, before what other lines list inside them is taken out, are added up on one line
    /// for each area.
    let lineMinimum: Int64

    public init(measurer: any FolderMeasuring = LocalFolderMeasurer(), lineMinimum: Int64 = 100_000_000) {
        self.measurer = measurer
        self.lineMinimum = lineMinimum
    }

    /// Where a folder is, which says what kind of data it holds.
    enum Area: String, Sendable, CaseIterable {
        case home, hidden, library, system

        var smallerTitle: String {
            switch self {
            case .home: "Smaller folders in your home"
            case .hidden: "Smaller hidden folders"
            case .library: "Smaller folders in your Library"
            case .system: "Smaller system folders"
            }
        }

        var reason: String {
            switch self {
            case .home: "A folder in your home that no other line names: your documents and media, or what an app or tool put there."
            case .hidden: "A hidden folder in your home, where command-line tools and apps keep their settings, caches, "
                + "downloads and history (.codex, .gradle, .npm…). What other lines list inside it is taken out."
            case .library: "What an app keeps in your Library: its settings, support files and caches. "
                + "What other lines list inside it is taken out."
            case .system: "macOS's own data outside your home: logs, databases, caches and temporary files."
            }
        }

        var cost: String {
            switch self {
            case .home: "Your own files: what isn't in iCloud or a backup can't be recovered"
            case .hidden, .library: "A tool's or app's settings and history can't be recovered; its caches are made again"
            case .system: "macOS needs it; it clears its caches and temporary files itself"
            }
        }

        var costLevel: CostLevel {
            switch self {
            case .home, .hidden, .library: .dataLoss
            case .system: .loseOption
            }
        }

        var afterCleaning: String {
            switch self {
            case .home: "Your own files: move what you don't need to the Trash from Finder."
            case .hidden, .library: "Remove it with the app or tool it belongs to (its own settings, or its uninstaller), not by hand."
            case .system: "macOS manages these; restarting clears the temporary ones."
            }
        }

        var safety: Safety {
            switch self {
            case .home: .personal
            case .hidden, .library, .system: .review
            }
        }
    }

    struct Place: Sendable {
        var id: String
        var title: String
        var area: Area
        var folders: [URL]
        /// Replaces the area's reason when the folder is known.
        var reason: String?
    }

    /// Library folders shown by what's inside them, as they hold one folder per app.
    static let libraryFoldersByApp: Set<String> = ["Application Support", "Caches"]
    /// Library folders that have lines of their own in Photos, Mail and apps' data.
    static let libraryFoldersElsewhere: Set<String> = ["Containers", "Group Containers", "Mail", "Messages"]
    /// Home folders listed elsewhere: the Library is split up here, the Trash has its own line.
    static let homeFoldersElsewhere: Set<String> = ["Library", ".Trash"]

    /// macOS's data outside your home, with what each holds.
    static let systemPlaces: [Place] = [
        Place(
            id: "tmp", title: "Temporary folder (/tmp)", area: .system,
            folders: [URL(fileURLWithPath: "/private/tmp")],
            reason: "Files programs put in /tmp while they run, like coding agents' scratch folders. macOS empties it when the Mac restarts."
        ),
        Place(
            id: "var-folders", title: "Apps' caches and temporary files", area: .system,
            folders: [URL(fileURLWithPath: "/private/var/folders")],
            reason: "Each user's and app's own temporary folder and caches ($TMPDIR). Apps make them again; macOS clears old ones."
        ),
        Place(
            id: "var", title: "macOS logs and databases", area: .system,
            folders: [URL(fileURLWithPath: "/private/var")],
            reason: "macOS's logs, diagnostics and system databases in /private/var. Part of it only macOS itself can read."
        ),
        Place(
            id: "library", title: "Library for every user (/Library)", area: .system,
            folders: [URL(fileURLWithPath: "/Library")],
            reason: "What apps installed for every user: drivers, plug-ins, fonts, shared support files and logs."
        ),
        Place(
            id: "opt", title: "Homebrew and other tools (/opt)", area: .system,
            folders: [URL(fileURLWithPath: "/opt")],
            reason: "Command-line tools installed with Homebrew or other installers."
        ),
        Place(
            id: "usr-local", title: "Tools in /usr/local", area: .system,
            folders: [URL(fileURLWithPath: "/usr/local")],
            reason: "Command-line tools installed by hand or by older installers."
        ),
        Place(
            id: "users-shared", title: "Shared folder (/Users/Shared)", area: .system,
            folders: [URL(fileURLWithPath: "/Users/Shared")],
            reason: "Files shared by every user of this Mac, and what some installers put there."
        ),
    ]

    /// Folders only macOS reads, never any app: their size can't be known, so the line says so.
    static let macOSOnly = Place(
        id: "macos-only", title: "Spotlight's index and file versions", area: .system,
        folders: [".Spotlight-V100", ".DocumentRevisions-V100", ".fseventsd"].map {
            URL(fileURLWithPath: "/System/Volumes/Data/\($0)")
        },
        reason: "Spotlight's search index, the older versions apps save of your documents, and the log of file "
            + "changes. Only macOS itself can read them, so no app can say how big they are."
    )

    public func probes(in context: ScanContext) -> [ItemProbe] {
        let measurer = measurer
        let external = context.externalDisks.map { disk in
            ItemProbe { ExternalDiskFolders(disk: disk, context: context).items(measurer: measurer, lineMinimum: lineMinimum) }
        }
        let places = Self.places(in: context)
        guard !places.isEmpty else { return external }
        let lineMinimum = lineMinimum
        let home = context.home
        // One measurement for all of them: the helper is started once.
        return [ItemProbe {
            let sizes = measurer.measure(places.flatMap(\.folders))
            var next = sizes.makeIterator()
            let measured = places.map { place in
                (place: place, sizes: place.folders.compactMap { _ in next.next() })
            }
            return Self.items(for: measured, lineMinimum: lineMinimum, home: home)
        }] + external
    }

    static func places(in context: ScanContext) -> [Place] {
        let home = context.home
        let locations = Set(context.projectLocations.map(\.standardizedFileURL.path))
        // A project location, and the folders right inside one, are Your projects' files.
        func isProjects(_ folder: URL) -> Bool {
            let path = folder.standardizedFileURL.path
            return locations.contains(path) || locations.contains(folder.deletingLastPathComponent().standardizedFileURL.path)
        }
        var places: [Place] = []
        for folder in FileInfo.subdirectories(of: home) {
            let name = folder.lastPathComponent
            guard !homeFoldersElsewhere.contains(name), !isProjects(folder) else { continue }
            let area: Area = name.hasPrefix(".") ? .hidden : .home
            places.append(Place(id: "home:\(name)", title: name, area: area, folders: [folder]))
        }
        let library = home.appendingPathComponent("Library", isDirectory: true)
        for folder in FileInfo.subdirectories(of: library) {
            let name = folder.lastPathComponent
            guard !libraryFoldersElsewhere.contains(name), !isProjects(folder) else { continue }
            if libraryFoldersByApp.contains(name) {
                for app in FileInfo.subdirectories(of: folder) where !isProjects(app) {
                    places.append(Place(
                        id: "library:\(name)/\(app.lastPathComponent)",
                        title: "\(app.lastPathComponent) · \(name)",
                        area: .library,
                        folders: [app]
                    ))
                }
            } else {
                places.append(Place(id: "library:\(name)", title: name, area: .library, folders: [folder]))
            }
        }
        // macOS's own folders are the real Mac's, never a test's fake home.
        if context.runsSystemCommands {
            places += systemPlaces.filter { FileInfo.isDirectory($0.folders[0]) }
            places.append(macOSOnly)
        }
        return places
    }

    static func items(for measured: [(place: Place, sizes: [FolderSize])], lineMinimum: Int64, home: URL) -> [CleanupItem] {
        let readable = measured.filter { !$0.sizes.isEmpty && !$0.sizes.allSatisfy(\.closed) }
        // Nothing could be read: the helper has no permission. One line says so, not one per folder.
        if readable.isEmpty {
            let everything = measured.filter { $0.place.id != macOSOnly.id }
            guard !everything.isEmpty else { return [] }
            return [CleanupItem(
                id: "other.unreadable",
                title: "Your Library, hidden folders and macOS's data",
                detail: "Can't measure · give Vibe Clean Measure Full Disk Access",
                size: 0,
                safety: .review,
                action: .keep,
                reason: "Your home's other folders, what apps keep in your Library, and macOS's logs and temporary "
                    + "files. Without Full Disk Access, Vibe Clean Measure doesn't open them: macOS would stop it to ask.",
                cost: Area.library.cost,
                costLevel: Area.library.costLevel,
                afterCleaning: "Give Vibe Clean Measure Full Disk Access to see them folder by folder.",
                revealURL: home.appendingPathComponent("Library", isDirectory: true),
                measuredFolders: everything.flatMap(\.place.folders),
                coverage: .unreadable
            )]
        }
        var items: [CleanupItem] = []
        var smaller: [Area: (folders: [URL], bytes: Int64, partial: Bool)] = [:]
        for (place, sizes) in measured where !sizes.isEmpty {
            let bytes = sizes.reduce(0) { $0 + $1.bytes }
            let closed = sizes.allSatisfy(\.closed)
            let partial = sizes.contains { $0.closed || $0.unreadableFolders > 0 }
            // Known places always get their line; other folders only from a size worth reading about.
            if place.reason == nil, !closed, bytes < lineMinimum {
                var group = smaller[place.area] ?? ([], 0, false)
                group.folders += place.folders
                group.bytes += bytes
                group.partial = group.partial || partial
                smaller[place.area] = group
                continue
            }
            items.append(item(
                id: "other.\(place.id)", title: place.title, area: place.area, reason: place.reason,
                folders: place.folders, bytes: bytes,
                coverage: closed ? .unreadable : (partial ? .partial : nil), home: home
            ))
        }
        for area in Area.allCases {
            guard let group = smaller[area], group.bytes > 0 else { continue }
            var line = item(
                id: "other.smaller.\(area.rawValue)", title: area.smallerTitle, area: area, reason: nil,
                folders: group.folders, bytes: group.bytes, coverage: group.partial ? .partial : nil, home: home
            )
            line.detail = "\(group.folders.count) folders under \(ByteFormat.short(lineMinimum)) · kept"
            line.revealURL = area == .library ? home.appendingPathComponent("Library", isDirectory: true) : home
            items.append(line)
        }
        return items
    }

    static func item(
        id: String, title: String, area: Area, reason: String?, folders: [URL], bytes: Int64, coverage: Coverage?, home: URL
    ) -> CleanupItem {
        let place = folders.count == 1 ? PathFormat.abbreviated(folders[0], home: home) : nil
        let detail = switch coverage {
        case .unreadable: "Can't measure · only macOS reads it"
        case .partial: "At least this · part of it only macOS reads"
        case nil: place.map { "Kept · \($0)" } ?? "Kept · never cleaned here"
        }
        return CleanupItem(
            id: id,
            title: title,
            detail: detail,
            size: bytes,
            safety: area.safety,
            action: .keep,
            reason: reason ?? area.reason,
            cost: area.cost,
            costLevel: area.costLevel,
            afterCleaning: area.afterCleaning,
            revealURL: folders.first,
            measuredFolders: folders,
            coverage: coverage
        )
    }
}
