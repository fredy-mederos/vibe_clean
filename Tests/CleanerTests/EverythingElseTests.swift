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
            CleanupCategory(id: DiskBreakdown.otherDataCategoryID, title: "", symbol: "", items: [
                item(".codex", size: 70),
                item("Spotlight's index", size: 0, coverage: .unreadable),
            ]),
        ]
        let breakdown = DiskBreakdown(disk: disk, categories: categories)
        #expect(breakdown.projectFiles == 300)
        #expect(breakdown.protectedData == 50)
        #expect(breakdown.otherData == 70)
        #expect(breakdown.everythingElse == 280)
        #expect(breakdown.parts.map(\.bytes).reduce(0, +) == disk.total)
        #expect(breakdown.parts.map(\.part) == DiskBreakdown.Part.allCases)
        #expect(breakdown.everythingElseNote == "Includes Photos library, Mail and Spotlight's index, which macOS doesn't "
            + "let Vibe Clean measure, and space APFS counts differently than the folders do.")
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

    @Test func aBigLibraryHasTimeToBeMeasured() {
        // 650 GB on an external disk took over three minutes while something else read the disk.
        #expect(HelperFolderMeasurer(helper: URL(fileURLWithPath: "/nowhere")).timeout >= 15 * 60)
    }

    @Test func theAnswerIsWaitedForWhileTheHelperRuns() throws {
        let home = try TestHome()
        let output = home.path("sizes.txt"), answer = [FolderSize(path: "/a", bytes: 7, unreadableFolders: 0, closed: false)]
        var asked = 0
        let sizes = HelperFolderMeasurer.answer(in: output, timeout: 20, pause: 0.01) {
            asked += 1
            // It writes its answer and ends between two looks.
            if asked == 3 { try? Data(MeasureReport.text(answer).utf8).write(to: output) }
            return asked < 3
        }
        #expect(sizes?.map(\.bytes) == [7])
    }

    @Test func aHelperThatEndsWithoutAnsweringIsNotWaitedFor() throws {
        let home = try TestHome()
        let start = Date()
        #expect(HelperFolderMeasurer.answer(in: home.path("sizes.txt"), timeout: 20, pause: 0.01) { false } == nil)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func aHelperThatHangsIsGivenUpOn() throws {
        let home = try TestHome()
        #expect(HelperFolderMeasurer.answer(in: home.path("sizes.txt"), timeout: 0.05, pause: 0.01) { true } == nil)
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
        // A debug build changes the program without a new build number.
        try home.file("App.app/Contents/Helpers/Vibe Clean Measure.app/Contents/MacOS/VibeCleanMeasure", contents: "build 51b")
        _ = MeasureHelperInstall.ensure(bundled: bundled, in: support)
        #expect(MeasureHelperInstall.build(of: copy) == "51")
        #expect(try String(contentsOf: copy.appendingPathComponent("Contents/MacOS/VibeCleanMeasure"), encoding: .utf8) == "build 51b")
    }

    @Test func anAppWithoutTheHelperHasNone() throws {
        let home = try TestHome()
        #expect(MeasureHelperInstall.ensure(bundled: home.path("nowhere.app"), in: home.path("Support")) == nil)
    }
}

/// The rest of the disk, by folder, and the order of the categories.
@Suite struct OtherDataTests {
    static let mb: Int64 = 1_000_000

    func scan(_ home: TestHome, locations: [URL] = [], lineMinimum: Int64 = 3_000_000) -> [CleanupItem] {
        OtherDataScanner(measurer: LocalFolderMeasurer(measuresWithoutAccess: true), lineMinimum: lineMinimum)
            .items(in: ScanContext(home: home.url, projectLocations: locations, runsSystemCommands: false))
    }

    @Test func theHomeLibraryAndHiddenFoldersAreNamedFolderByFolder() throws {
        let home = try TestHome()
        try home.file("Documents/report.pdf", bytes: 4_000_000)
        try home.file(".codex/sessions/a.jsonl", bytes: 5_000_000)
        try home.file("Library/Application Support/Google/Chrome/x", bytes: 6_000_000)
        try home.file("Library/Caches/com.app/y", bytes: 3_500_000)
        try home.file("Library/Biome/z", bytes: 3_200_000)
        try home.file(".npm/small", bytes: 1_000_000)
        try home.file("Music/small", bytes: 1_000_000)
        let items = scan(home)
        func size(_ title: String) -> Int64? { items.first { $0.title == title }?.size }
        #expect(size("Documents").map { $0 >= 4_000_000 } == true)
        #expect(size(".codex").map { $0 >= 5_000_000 } == true)
        #expect(size("Google · Application Support").map { $0 >= 6_000_000 } == true)
        #expect(size("com.app · Caches") != nil)
        #expect(size("Biome") != nil)
        // Folders under the line minimum are added up by area.
        #expect(items.first { $0.title == "Smaller hidden folders" }?.measuredFolders?.map(\.standardizedFileURL.path) == [home.path(".npm").standardizedFileURL.path])
        #expect(items.first { $0.title == "Smaller folders in your home" }?.measuredFolders?.map(\.standardizedFileURL.path) == [home.path("Music").standardizedFileURL.path])
        #expect(items.allSatisfy { $0.isKept && $0.cost != nil })
        #expect(items.first { $0.title == "Documents" }?.safety == .personal)
        #expect(items.first { $0.title == ".codex" }?.safety == .review)
    }

    @Test func whatHasItsOwnLineElsewhereIsLeftOut() throws {
        let home = try TestHome()
        try home.file("Proyectos/app/main.swift", bytes: 4_000_000)
        try home.file("work/repos/x/a", bytes: 4_000_000)
        try home.file("Library/Mail/m", bytes: 4_000_000)
        try home.file("Library/Containers/c/d", bytes: 4_000_000)
        try home.file(".Trash/t", bytes: 4_000_000)
        try home.file("Downloads/big.zip", bytes: 4_000_000)
        let items = scan(home, locations: [home.path("Proyectos"), home.path("work/repos")])
        let titles = Set(items.map(\.title))
        #expect(titles.contains("Downloads"))
        // "work" holds a project location but isn't one: it's named, and the projects inside come out later.
        #expect(titles.contains("work"))
        for name in ["Proyectos", "Mail", "Containers", ".Trash", "Library"] { #expect(!titles.contains(name)) }
    }

    @Test func withoutPermissionOneLineSaysSoInsteadOfOnePerFolder() throws {
        let home = try TestHome()
        try home.file("Documents/a", bytes: 4_000_000)
        try home.file(".codex/b", bytes: 4_000_000)
        let items = OtherDataScanner(measurer: LocalFolderMeasurer(), lineMinimum: 1)
            .items(in: ScanContext(home: home.url, projectLocations: [], runsSystemCommands: false))
        // The test runner may have Full Disk Access; without it, everything is one unreadable line.
        if !FullDiskAccess.isGranted {
            #expect(items.map(\.id) == ["other.unreadable"])
            #expect(items.first?.isUnreadable == true)
        }
    }

    @Test func aFolderInsideAnotherIsTakenOutOfItOnce() {
        func item(_ id: String, size: Int64, measures: [String]? = nil, path: String? = nil) -> CleanupItem {
            CleanupItem(
                id: id, title: id, size: size, safety: .personal,
                action: path.map { .removePaths([URL(fileURLWithPath: $0)]) } ?? .keep,
                measuredFolders: measures?.map { URL(fileURLWithPath: $0) }
            )
        }
        let categories = [
            CleanupCategory(id: DiskBreakdown.protectedCategoryID, title: "", symbol: "", items: [
                item("photos", size: 500 * Self.mb, measures: ["/h/Pictures/Photos Library.photoslibrary"]),
            ]),
            CleanupCategory(id: "files", title: "", symbol: "", items: [
                item("video", size: 30 * Self.mb, path: "/h/Pictures/Photos Library.photoslibrary/x.mov"),
                item("export", size: 20 * Self.mb, path: "/h/Pictures/export.mov"),
            ]),
            CleanupCategory(id: DiskBreakdown.otherDataCategoryID, title: "", symbol: "", items: [
                item("Pictures", size: 600 * Self.mb, measures: ["/h/Pictures"]),
                item("var", size: 100 * Self.mb, measures: ["/private/var"]),
                item("var/folders", size: 40 * Self.mb, measures: ["/private/var/folders"]),
            ]),
        ]
        let other = ScanEngine.countedOnce(categories).first { $0.id == DiskBreakdown.otherDataCategoryID }!
        // Pictures minus the Photos library (with the video inside it counted in it) and the export.
        #expect(other.items.first { $0.id == "Pictures" }?.size == 80 * Self.mb)
        #expect(other.items.first { $0.id == "var" }?.size == 60 * Self.mb)
        #expect(other.items.first { $0.id == "var/folders" }?.size == 40 * Self.mb)
    }

    @Test func aKeptItemThatOnlyPointsAtAFolderDoesntHideWhatsListedInIt() {
        func item(_ id: String, size: Int64, measures: String? = nil, reveal: String? = nil, paths: [String] = []) -> CleanupItem {
            CleanupItem(
                id: id, title: id, size: size, safety: .personal,
                action: paths.isEmpty ? .keep : .removePaths(paths.map { URL(fileURLWithPath: $0) }),
                revealURL: reveal.map { URL(fileURLWithPath: $0) },
                measuredFolders: measures.map { [URL(fileURLWithPath: $0)] }
            )
        }
        let categories = [
            CleanupCategory(id: "ai", title: "", symbol: "", items: [
                // Old conversations, many files of one line, and the recent ones, shown in the same folder.
                item("old", size: 300 * Self.mb, paths: ["/h/.claude/projects/a/1.jsonl", "/h/.claude/projects/b/2.jsonl"]),
                item("recent", size: 20 * Self.mb, reveal: "/h/.claude/projects"),
            ]),
            CleanupCategory(id: DiskBreakdown.otherDataCategoryID, title: "", symbol: "", items: [
                item(".claude", size: 330 * Self.mb, measures: "/h/.claude"),
            ]),
        ]
        let other = ScanEngine.countedOnce(categories).first { $0.id == DiskBreakdown.otherDataCategoryID }!
        #expect(other.items.first?.size == 10 * Self.mb)
    }

    @Test func aFolderSharingClonesWithAWorktreeCountsWhatItHolds() throws {
        let home = try TestHome()
        let original = try home.file("repo/video.mov", bytes: 4_000_000)
        try home.folder("repo/.claude/worktrees/a")
        let clone = home.path("repo/.claude/worktrees/a/video.mov")
        #expect(copyfile(original.path, clone.path, nil, copyfile_flags_t(COPYFILE_CLONE)) == 0)
        let outside = home.path("elsewhere.mov")
        #expect(copyfile(original.path, outside.path, nil, copyfile_flags_t(COPYFILE_CLONE)) == 0)
        // Deleting the repo frees nothing a clone outside still uses; the repo still holds that data.
        #expect(DirectorySize.measure([home.path("repo")]).bytes < 4_000_000)
        #expect(DirectorySize.measure([home.path("repo")], sharingOnce: true).bytes >= 4_000_000)
    }

    @Test func categoriesGoBiggestFirstWithTheKeptOnesAfter() {
        func category(_ id: String, cleans: Int64, keeps: Int64) -> CleanupCategory {
            var items: [CleanupItem] = []
            if cleans > 0 { items.append(CleanupItem(id: id + ".c", title: "", size: cleans, safety: .safe, action: .removePaths([]))) }
            if keeps > 0 { items.append(CleanupItem(id: id + ".k", title: "", size: keeps, safety: .review, action: .keep)) }
            return CleanupCategory(id: id, title: id, symbol: "", items: items)
        }
        let categories = [
            category("projects", cleans: 1, keeps: 0),
            category("worktrees", cleans: 40, keeps: 500),
            category("system", cleans: 0, keeps: 60),
            category("ai", cleans: 44, keeps: 0),
            category("protected", cleans: 0, keeps: 54),
        ]
        #expect(CategoryOrder.largest.sorted(categories).map(\.id) == ["ai", "worktrees", "projects", "system", "protected"])
        #expect(CategoryOrder.kind.sorted(categories).map(\.id) == categories.map(\.id))
    }

    @Test func settingsWithoutAnOrderGoBiggestFirstAndKeepAChosenOne() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"projectLocations":[]}"#.utf8))
        #expect(old.categoryOrder == .largest)
        var chosen = AppSettings()
        chosen.categoryOrder = .kind
        let again = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(chosen))
        #expect(again.categoryOrder == .kind)
    }
}
