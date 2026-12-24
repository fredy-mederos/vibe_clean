import Foundation
import Testing
@testable import CleanerApplication
@testable import CleanerDomain
@testable import CleanerInfrastructure

/// What used to hide in "Everything else": your projects' own files, Photos, Mail and the apps' data, and projects
/// made after the first launch.
@Suite struct EverythingElseTests {
    static let mb: Int64 = 1_000_000

    func item(_ id: String, size: Int64, action: CleanupAction = .keep, reveal: String? = nil, measures: [String]? = nil, coverage: Coverage? = nil) -> CleanupItem {
        CleanupItem(
            id: id, title: id, size: size, safety: .personal, action: action,
            revealURL: reveal.map { URL(fileURLWithPath: $0) },
            measuredFolders: measures?.map { URL(fileURLWithPath: $0) }, coverage: coverage
        )
    }

    // MARK: Counted once

    @Test func whatOtherCategoriesListInsideAFolderIsTakenOutOfIt() {
        let categories = [
            CleanupCategory(id: "projects", title: "", symbol: "", items: [
                item("node_modules", size: 30 * Self.mb, action: .removePaths([URL(fileURLWithPath: "/p/app/node_modules")])),
                item("elsewhere", size: 7 * Self.mb, action: .removePaths([URL(fileURLWithPath: "/q/node_modules")])),
            ]),
            CleanupCategory(id: "worktrees", title: "", symbol: "", items: [
                item("kept worktree", size: 20 * Self.mb, reveal: "/p/app/.claude/worktrees/a"),
            ]),
            CleanupCategory(id: "files", title: "", symbol: "", items: [
                // Inside the kept worktree: already counted in it.
                item("video", size: 5 * Self.mb, action: .moveToTrash([URL(fileURLWithPath: "/p/app/.claude/worktrees/a/v.mov")])),
            ]),
            CleanupCategory(id: DiskBreakdown.projectFilesCategoryID, title: "", symbol: "", items: [
                item("app", size: 100 * Self.mb, reveal: "/p/app", measures: ["/p/app"]),
                item("tiny", size: 2 * Self.mb, reveal: "/p/tiny", measures: ["/p/tiny"]),
            ]),
        ]
        let result = ScanEngine.countedOnce(categories)
        let sources = result.first { $0.id == DiskBreakdown.projectFilesCategoryID }!
        #expect(sources.items.first { $0.id == "app" }?.size == 50 * Self.mb)
        #expect(sources.items.first { $0.id == "tiny" }?.size == 2 * Self.mb)
    }

    @Test func aFolderThatEndsUpTinyGoesButOneNobodyCouldReadStays() {
        let categories = [
            CleanupCategory(id: "projects", title: "", symbol: "", items: [
                item("build", size: 10 * Self.mb, action: .removePaths([URL(fileURLWithPath: "/p/app/build")])),
            ]),
            CleanupCategory(id: DiskBreakdown.protectedCategoryID, title: "", symbol: "", items: [
                item("Mail", size: 0, reveal: "/h/Library/Mail", measures: ["/h/Library/Mail"], coverage: .unreadable),
            ]),
            CleanupCategory(id: DiskBreakdown.projectFilesCategoryID, title: "", symbol: "", items: [
                item("app", size: 10 * Self.mb + 1_000, reveal: "/p/app", measures: ["/p/app"]),
            ]),
        ]
        let result = ScanEngine.countedOnce(categories)
        #expect(result[1].items.map(\.id) == ["Mail"])
        #expect(result[2].items.isEmpty)
    }

    // MARK: Breakdown

    @Test func projectsAndPhotosHaveTheirOwnLinesAndTheUnmeasuredAreNamed() {
        let disk = DiskSpace(total: 1_000, available: 200)
        let categories = [
            CleanupCategory(id: "projects", title: "", symbol: "", items: [item("build", size: 100, action: .removePaths([]))]),
            CleanupCategory(id: DiskBreakdown.projectFilesCategoryID, title: "", symbol: "", items: [item("app", size: 300)]),
            CleanupCategory(id: DiskBreakdown.protectedCategoryID, title: "", symbol: "", items: [
                item("Photos library", size: 0, coverage: .unreadable),
                item("Mail", size: 0, coverage: .unreadable),
                item("Trash", size: 50),
            ]),
        ]
        let breakdown = DiskBreakdown(disk: disk, categories: categories)
        #expect(breakdown.projectFiles == 300)
        #expect(breakdown.protectedData == 50)
        #expect(breakdown.everythingElse == 350)
        #expect(breakdown.parts.map(\.bytes).reduce(0, +) == disk.total)
        #expect(breakdown.parts.map(\.part) == DiskBreakdown.Part.allCases)
        #expect(breakdown.everythingElseNote == "Includes Photos library and Mail, which macOS doesn't let Vibe Clean measure.")
    }

    // MARK: Photos, Mail and apps' data

    @Test func photosAndMailAreKeptAndMeasuredWhenReadable() throws {
        let home = try TestHome()
        try home.file("Pictures/Photos Library.photoslibrary/originals/a.heic", bytes: 2_000_000)
        try home.file("Library/Mail/V10/x.emlx", bytes: 1_500_000)
        let items = ProtectedDataScanner(measurer: LocalFolderMeasurer(measuresWithoutAccess: true)).items(in: ScanContext(home: home.url, projectLocations: []))
        let photos = try #require(items.first { $0.title == "Photos library" })
        #expect(photos.isKept)
        #expect(photos.coverage == nil)
        #expect(photos.size >= 2_000_000)
        #expect(photos.measuredFolders == [home.path("Pictures/Photos Library.photoslibrary")])
        #expect(items.contains { $0.title == "Mail" && $0.isKept })
        #expect(!items.contains { $0.title == "Messages" }) // not on this Mac
    }

    @Test func aFolderMacOSKeepsClosedSaysSoInsteadOfGuessing() throws {
        let home = try TestHome()
        let mail = try home.folder("Library/Mail")
        try home.file("Library/Containers/open/Data/a", bytes: 1_200_000)
        let closed = try home.folder("Library/Containers/closed")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: mail.path)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mail.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path)
        }
        let items = ProtectedDataScanner(measurer: LocalFolderMeasurer(measuresWithoutAccess: true)).items(in: ScanContext(home: home.url, projectLocations: []))
        let mailItem = try #require(items.first { $0.title == "Mail" })
        #expect(mailItem.coverage == .unreadable)
        #expect(mailItem.size == 0)
        #expect(mailItem.detail?.contains("Can't measure") == true)
        let apps = try #require(items.first { $0.title == "Apps' own data" })
        #expect(apps.coverage == .partial)
        #expect(apps.size >= 1_200_000)
    }

    // MARK: Your projects' files

    @Test func eachFolderInALocationGetsAKeptLine() throws {
        let home = try TestHome()
        try home.file("dev/app/src/main.swift", bytes: 1_100_000)
        try home.file("dev/notes/a.md", bytes: 1_100_000)
        let items = ProjectFilesScanner().items(in: ScanContext(home: home.url, projectLocations: [home.path("dev")]))
        #expect(items.map(\.title).sorted() == ["app", "notes"])
        #expect(items.allSatisfy { $0.isKept && $0.measuredFolders?.count == 1 })
    }

    // MARK: Projects made since

    @Test func aNewWalkAddsNewFoldersButNotTheOnesYouRemoved() {
        let merged = ProjectLocations.merge(
            saved: ["/h/dev/apps"],
            found: ["/h/dev", "/h/Downloads/tool", "/h/old/thing", "/h/old"],
            removed: ["/h/old"]
        )
        #expect(merged == ["/h/Downloads/tool", "/h/dev"])
    }

    @Test func unrealAndGodotProjectsAreProjects() throws {
        let home = try TestHome()
        try home.file("games/Arena/Arena.uproject")
        try home.file("games/Muda/project.godot")
        #expect(ProjectDiscovery.isProjectRoot(home.path("games/Arena")))
        #expect(ProjectDiscovery.isProjectRoot(home.path("games/Muda")))
    }

    @Test func oldSettingsLoadWithNoRemovedLocations() throws {
        let data = Data(#"{"projectLocations":["/h/dev"],"hasDiscoveredProjects":true}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(settings.removedProjectLocations.isEmpty)
        #expect(settings.lastProjectDiscovery == nil)
    }
}

/// How the helper's answer travels: one JSON line, then `end`.
@Suite struct MeasureReportTests {
    @Test func aFinishedReportIsReadBackAndAHalfWrittenOneIsNot() {
        let sizes = [FolderSize(path: "/h/Library/Mail", bytes: 42, unreadableFolders: 0, closed: false)]
        let text = MeasureReport.text(sizes)
        #expect(MeasureReport.sizes(from: text) == sizes)
        #expect(MeasureReport.sizes(from: String(text.dropLast(4))) == nil)
        #expect(MeasureReport.sizes(from: "") == nil)
    }

    @Test func withoutFullDiskAccessNothingPrivateIsOpened() throws {
        try #require(!FullDiskAccess.isGranted, "this test needs a process without Full Disk Access")
        let home = try TestHome()
        try home.file("Library/Mail/a", bytes: 1_000)
        let sizes = LocalFolderMeasurer().measure([home.path("Library/Mail")])
        #expect(sizes.map(\.closed) == [true])
    }

    @Test func aHelperThatIsntThereFallsBack() {
        let measurer = HelperFolderMeasurer(helper: URL(fileURLWithPath: "/nowhere/Vibe Clean Measure.app"), fallback: LocalFolderMeasurer(measuresWithoutAccess: true))
        let sizes = measurer.measure([URL(fileURLWithPath: "/nowhere/else")])
        #expect(sizes.count == 1)
    }
}

/// The helper runs from a copy of its own, outside the app, so macOS judges its permission and not the app's.
@Suite struct MeasureHelperInstallTests {
    func helper(in home: TestHome, at path: String, build: String) throws -> URL {
        let app = home.path(path)
        let info: [String: Any] = ["CFBundleVersion": build, "CFBundleIdentifier": "x"]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try home.file("\(path)/Contents/Info.plist", contents: String(decoding: data, as: UTF8.self))
        try home.file("\(path)/Contents/MacOS/VibeCleanMeasure", contents: "build \(build)")
        return app
    }

    @Test func theHelperIsCopiedOutAndReplacedWhenItsBuildChanges() throws {
        let home = try TestHome()
        let support = home.path("Support")
        let bundled = try helper(in: home, at: "App.app/Contents/Helpers/Vibe Clean Measure.app", build: "50")
        let copy = try #require(MeasureHelperInstall.ensure(bundled: bundled, in: support))
        #expect(copy.standardizedFileURL.path == support.appendingPathComponent("Vibe Clean Measure.app").standardizedFileURL.path)
        #expect(MeasureHelperInstall.build(of: copy) == "50")
        _ = try helper(in: home, at: "App.app/Contents/Helpers/Vibe Clean Measure.app", build: "51")
        _ = MeasureHelperInstall.ensure(bundled: bundled, in: support)
        #expect(MeasureHelperInstall.build(of: copy) == "51")
        #expect(try String(contentsOf: copy.appendingPathComponent("Contents/MacOS/VibeCleanMeasure"), encoding: .utf8) == "build 51")
    }

    @Test func anAppWithoutTheHelperHasNone() throws {
        let home = try TestHome()
        #expect(MeasureHelperInstall.ensure(bundled: home.path("nowhere.app"), in: home.path("Support")) == nil)
    }
}
