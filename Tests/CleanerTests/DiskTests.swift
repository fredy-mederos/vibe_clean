import Foundation
import Testing
@testable import CleanerApplication
@testable import CleanerDomain
@testable import CleanerInfrastructure

/// The startup disk and the external ones: what's on each, and the same rules on both.
@Suite struct DiskTests {
    static func disk(_ id: String, _ root: String) -> Disk {
        Disk(id: id, name: id, root: URL(fileURLWithPath: root), space: DiskSpace(total: 1_000, available: 400))
    }

    let disks = [disk(Disk.startupID, "/"), disk("usb", "/Volumes/Work"), disk("usb2", "/Volumes/Work 2")]

    func item(_ id: String, at path: String?, size: Int64 = 100, kept: Bool = false) -> CleanupItem {
        let url = path.map { URL(fileURLWithPath: $0) }
        let action: CleanupAction = kept ? .keep : url.map { .removePaths([$0]) } ?? .command(executable: "/bin/true", arguments: [])
        return CleanupItem(id: id, title: id, size: size, safety: .safe, action: action, revealURL: url)
    }

    func category(_ items: [CleanupItem]) -> [CleanupCategory] {
        [CleanupCategory(id: "projects", title: "", symbol: "", items: items)]
    }

    // MARK: Which disk holds what

    @Test func anItemIsOnTheDiskItsPathIsOn() {
        #expect(disks.disk(holding: item("a", at: "/Users/me/dev/app/build"))?.id == Disk.startupID)
        #expect(disks.disk(holding: item("b", at: "/Volumes/Work/app/build"))?.id == "usb")
        // A name that starts like another disk's isn't on it.
        #expect(disks.disk(holding: item("c", at: "/Volumes/Work 2/app/build"))?.id == "usb2")
        #expect(disks.disk(holding: item("d", at: "/Volumes/Work", kept: true))?.id == "usb")
        // A tool's own command cleans the Mac.
        #expect(disks.disk(holding: item("e", at: nil))?.id == Disk.startupID)
    }

    @Test func eachDiskAddsUpItsOwnItemsOnly() {
        let all = category([item("a", at: "/Users/me/app/build", size: 100), item("b", at: "/Volumes/Work/app/build", size: 250)])
        let mac = DiskBreakdown(disk: disks[0].space, categories: disks.categories(all, on: Disk.startupID))
        let external = DiskBreakdown(disk: disks[1].space, categories: disks.categories(all, on: "usb"), hasSystem: false)
        #expect(mac.cleanable == 100)
        #expect(external.cleanable == 250)
        #expect(external.parts.map(\.bytes).reduce(0, +) == 1_000)
        #expect(!external.parts.contains { $0.part == .system })
        #expect(disks.categories(all, on: "usb2").isEmpty)
        #expect(disks.categories(all, on: nil).first?.items.count == 2)
    }

    @Test func whatWasOnADisconnectedDiskGoes() {
        let all = category([
            item("mac", at: "/Users/me/app/build"), item("here", at: "/Volumes/Work/app/build"),
            item("gone", at: "/Volumes/Old/app/build"), item("command", at: nil),
        ])
        #expect(disks.withoutMissingDisks(all).flatMap(\.items).map(\.id) == ["mac", "here", "command"])
        #expect([disks[0]].withoutMissingDisks(all).flatMap(\.items).map(\.id) == ["mac", "command"])
    }

    @Test func onlyLocationsOnConnectedDisksAreScannedEachOnce() {
        let locations = ["/Users/me/dev", "/Volumes/Work/dev", "/Volumes/Work/dev", "/Volumes/Old/dev"].map { URL(fileURLWithPath: $0) }
        #expect(disks.reachable(locations).map(\.path) == ["/Users/me/dev", "/Volumes/Work/dev"])
    }

    @Test func aWholeDiskIsNoLocationAndRemovingItKeepsItsProjects() {
        func merge(saved: [String], removed: [String]) -> [String] {
            ProjectLocations.merge(saved: saved, found: ["/Volumes/Work/dev"], removed: removed, wholeDisks: ["/Volumes/Work"])
        }
        #expect(merge(saved: ["/Users/me/dev", "/Volumes/Work"], removed: []) == ["/Users/me/dev", "/Volumes/Work/dev"])
        #expect(merge(saved: [], removed: ["/Volumes/Work"]) == ["/Volumes/Work/dev"])
        #expect(merge(saved: [], removed: ["/Volumes/Work/dev"]).isEmpty)
    }

    @Test func settingsFromBeforeExternalDisksStillLoad() throws {
        let old = Data(#"{"projectLocations":["/Users/me/dev"],"lowSpaceThresholdGB":30}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: old)
        #expect(settings.ignoredDisks.isEmpty)
        #expect(settings.lowSpaceThresholdGB == 30)
    }

    @Test func theStartupDiskComesFirst() {
        let disks = MountedDisks().disks()
        #expect(disks.first?.isStartup == true)
        #expect(disks.filter(\.isStartup).count == 1)
        #expect(disks.allSatisfy { $0.space.total > 0 })
        #expect(!disks.contains { $0.root.path.hasPrefix("/System") || $0.name == "Recovery" })
    }

    // MARK: Cleaning

    func violation(_ url: URL, disk: URL?, toTrash: Bool = false) -> PathGuard.Violation? {
        do {
            try PathGuard.validate(url, home: URL(fileURLWithPath: "/Users/nobody"), externalDisks: disk.map { [$0] } ?? [], toTrash: toTrash)
            return nil
        } catch {
            return error as? PathGuard.Violation
        }
    }

    @Test func theGuardAllowsOnlyWhatIsInsideAnExternalDisksFolders() throws {
        let disk = try TestHome()
        for folder in ["dev/app/build", "Library/Caches/x", ".Trashes/501/x", "Users/me/dev/app", "elsewhere"] { try disk.folder(folder) }
        try disk.file("movie.mov")
        let root = disk.url
        #expect(violation(disk.path("dev/app/build"), disk: root) == nil)
        #expect(violation(disk.path("Users/me/dev/app"), disk: root) == nil)
        #expect(violation(disk.path("dev"), disk: root) == .tooShallow(disk.path("dev").standardizedFileURL.path))
        #expect(violation(disk.path("Users/me/dev"), disk: root) == .tooShallow(disk.path("Users/me/dev").standardizedFileURL.path))
        #expect(violation(disk.path("Library/Caches/x"), disk: root) == .protected(disk.path("Library/Caches/x").standardizedFileURL.path))
        #expect(violation(disk.path(".Trashes/501"), disk: root) == .protected(disk.path(".Trashes/501").standardizedFileURL.path))
        #expect(violation(root, disk: root) != nil)
        #expect(violation(disk.path("dev/../../escape"), disk: root) != nil)
        // A loose file at the top may go to the Trash, never be deleted; a folder there neither.
        #expect(violation(disk.path("movie.mov"), disk: root, toTrash: true) == nil)
        #expect(violation(disk.path("movie.mov"), disk: root) != nil)
        #expect(violation(disk.path("elsewhere"), disk: root, toTrash: true) != nil)
        // The disk isn't connected: nothing on it can be cleaned.
        #expect(violation(disk.path("dev/app/build"), disk: nil) == .outsideHome(disk.path("dev/app/build").standardizedFileURL.path))
    }

    @Test func aLinkOutOfTheDiskDoesNotLetCleaningOut() throws {
        let disk = try TestHome(), other = try TestHome()
        try other.folder("important/data")
        try disk.folder("dev")
        try FileManager.default.createSymbolicLink(at: disk.path("dev/link"), withDestinationURL: other.path("important"))
        #expect(violation(disk.path("dev/link/data"), disk: disk.url) != nil)
    }

    @Test func theSameItemsAreCleanedOnAnExternalDiskWhileItIsConnected() throws {
        let home = try TestHome(), disk = try TestHome()
        let build = try disk.folder("dev/app/build")
        try disk.file("dev/app/build/a.o")
        let video = try disk.file("dev/video.mov")
        let trashed = try home.folder("trash")
        let root = disk.url
        let move: @Sendable (URL) throws -> Void = {
            try FileManager.default.moveItem(at: $0, to: trashed.appendingPathComponent($0.lastPathComponent))
        }
        let remove = CleanupItem(id: "b", title: "b", size: 1, safety: .safe, action: .removePaths([build]))
        let trash = CleanupItem(id: "v", title: "v", size: 1, safety: .personal, action: .moveToTrash([video]))

        let disconnected = Cleaner(home: home.url, trash: move)
        #expect(disconnected.clean(remove).error != nil)
        #expect(disconnected.clean(trash).error != nil)
        #expect(disk.exists("dev/app/build/a.o") && disk.exists("dev/video.mov"))

        let connected = Cleaner(home: home.url, trash: move, externalDisks: { [root] })
        #expect(connected.clean(remove).error == nil)
        #expect(connected.clean(trash).error == nil)
        #expect(!disk.exists("dev/app/build") && !disk.exists("dev/video.mov") && disk.exists("dev/app"))
        #expect(home.exists("trash/video.mov"))
    }

    // MARK: Scanning

    @Test func bigFilesAreFoundAnywhereOnAnExternalDisk() throws {
        let home = try TestHome(), disk = try TestHome()
        try disk.file("top.zip", bytes: 3_000_000)
        try disk.file("media/film.mov", bytes: 3_000_000)
        try disk.file("Library/system.dmg", bytes: 3_000_000)
        try disk.file(".Trashes/501/old.dmg", bytes: 3_000_000)
        try disk.file("Photos.photoslibrary/originals/a.mov", bytes: 3_000_000)
        let context = ScanContext(
            home: home.url, projectLocations: [], runsSystemCommands: false, largeFileMinimumSize: 2_000_000, externalDisks: [disk.url]
        )
        let items = LargeFilesScanner().items(in: context)
        #expect(Set(items.map(\.title)) == ["top.zip", "film.mov"])
        #expect(items.allSatisfy { $0.action.movesToTrash })
        // Moving it to an external drive is no advice for a file on one.
        #expect(items.first { $0.title == "film.mov" }?.reason?.contains("external drive") == false)
    }

    @Test func anExternalDisksFoldersWithoutProjectsAreNamed() throws {
        let home = try TestHome(), disk = try TestHome()
        try disk.file("backup/a", bytes: 4_000_000)
        try disk.file("small/b", bytes: 1_000_000)
        try disk.file("dev/app/main.swift", bytes: 4_000_000)
        try disk.file(".Spotlight-V100/x", bytes: 4_000_000)
        try disk.file(".Trashes/\(getuid())/old.mov", bytes: 5_000_000)
        let context = ScanContext(home: home.url, projectLocations: [disk.path("dev")], runsSystemCommands: false, externalDisks: [disk.url])
        // Closed to the measurer, as without the helper's permission: ordinary folders are still measured.
        for measurer in [LocalFolderMeasurer(measuresWithoutAccess: true) as any FolderMeasuring, ClosedMeasurer()] {
            let items = ExternalDiskFolders(disk: disk.url, context: context).items(measurer: measurer, lineMinimum: 3_000_000)
            #expect(items.map(\.title) == ["backup", "Trash", "Smaller folders on \(disk.url.lastPathComponent)"])
            #expect(items.allSatisfy { $0.isKept && $0.size >= 1_000_000 && $0.coverage == nil })
        }
    }

    struct ClosedMeasurer: FolderMeasuring {
        func measure(_ folders: [URL]) -> [FolderSize] {
            folders.map { FolderSize(path: $0.path, bytes: 0, unreadableFolders: 0, closed: true) }
        }
    }

    @Test func aPhotosLibraryIsNotSearchedForProjects() throws {
        let disk = try TestHome()
        try disk.file("Photos.photoslibrary/resources/x/package.json")
        try disk.folder("Photos.photoslibrary/resources/y/.git")
        try disk.file("dev/app/package.json")
        #expect(ProjectDiscovery.discoverLocations(home: disk.url).map(\.path) == [disk.path("dev").path])
        #expect(ProjectDiscovery.repositories(inLocations: [disk.url]).isEmpty)
    }

    @Test func repositoriesOutsideHomeAreRecognized() throws {
        let home = try TestHome(), disk = try TestHome()
        try disk.folder("dev/app/.git")
        try disk.folder("dev/app/ios")
        #expect(GitWorktrees.dotGit(containing: disk.path("dev/app/ios"), home: home.url) == disk.path("dev/app/.git"))
        #expect(EngineProjects.searchRoots([disk.path("games")], home: home.url, externalDisks: [disk.url]).map(\.path) == [disk.path("games").path])
        #expect(EngineProjects.searchRoots([disk.path("games")], home: home.url).isEmpty)
    }
}
