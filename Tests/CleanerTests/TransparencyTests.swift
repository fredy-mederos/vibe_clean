import Foundation
import Testing
@testable import CleanerApplication
@testable import CleanerDomain
@testable import CleanerInfrastructure

/// Everything that makes the list add up to the whole disk: engines, ignored folders, toolchains, the Claude app's
/// data, recent conversations, macOS and apps, and the breakdown.
@Suite struct TransparencyTests {
    func context(_ home: TestHome, locations: [String] = ["dev"], runsCommands: Bool = false, shared: URL? = nil) -> ScanContext {
        ScanContext(
            home: home.url, projectLocations: locations.map(home.path), applicationFolders: [home.path("Applications")],
            runsSystemCommands: runsCommands, sharedFolder: shared
        )
    }

    func item(_ id: String, size: Int64, action: CleanupAction = .removePaths([]), footprint: Int64? = nil) -> CleanupItem {
        CleanupItem(id: id, title: id, size: size, footprint: footprint, safety: .safe, action: action)
    }

    // MARK: Breakdown

    @Test func theBreakdownAddsUpToTheUsedSpace() {
        let disk = DiskSpace(total: 1_000, available: 300, purgeable: 50)
        let categories = [
            CleanupCategory(id: "worktrees", title: "", symbol: "", items: [
                item("a", size: 100),
                item("b", size: 40, action: .keep),
                item("c", size: 20, footprint: 70),
            ]),
            CleanupCategory(id: DiskBreakdown.systemCategoryID, title: "", symbol: "", items: [item("macos", size: 200, action: .keep)]),
        ]
        let breakdown = DiskBreakdown(disk: disk, categories: categories)
        #expect(breakdown.cleanable == 120)
        #expect(breakdown.shownOnly == 90) // 40 kept + the 50 of the worktree that isn't offered
        #expect(breakdown.system == 200)
        #expect(breakdown.everythingElse == 290)
        #expect(breakdown.parts.map(\.bytes).reduce(0, +) == disk.total)
        // Lines with nothing in them for your projects and Photos are left out.
        #expect(breakdown.parts.map(\.part) == [.cleanable, .shownOnly, .system, .everythingElse, .free])
    }

    @Test func everythingElseNeverGoesBelowZero() {
        let breakdown = DiskBreakdown(
            disk: DiskSpace(total: 100, available: 90),
            categories: [CleanupCategory(id: "x", title: "", symbol: "", items: [item("a", size: 50)])]
        )
        #expect(breakdown.everythingElse == 0)
    }

    // MARK: Nothing listed twice

    @Test func anItemInsideAnotherCategorysFolderIsDropped() {
        let folder = URL(fileURLWithPath: "/p/app/out")
        let categories = [
            CleanupCategory(id: "ignored", title: "", symbol: "", items: [item("out", size: 10, action: .moveToTrash([folder]))]),
            CleanupCategory(id: "files", title: "", symbol: "", items: [
                item("video", size: 5, action: .moveToTrash([folder.appendingPathComponent("a.mov")])),
                item("elsewhere", size: 5, action: .moveToTrash([URL(fileURLWithPath: "/p/app/a.mov")])),
            ]),
        ]
        let result = ScanEngine.withoutNestedItems(categories)
        #expect(result[0].items.map(\.id) == ["out"])
        #expect(result[1].items.map(\.id) == ["elsewhere"])
    }

    @Test func itemsOfOneCategoryMayNest() {
        let cache = URL(fileURLWithPath: "/h/.gradle/caches")
        let category = CleanupCategory(id: "android", title: "", symbol: "", items: [
            item("all", size: 10, action: .removePaths([cache])),
            item("part", size: 5, action: .removePaths([cache.appendingPathComponent("modules-2")])),
        ])
        #expect(ScanEngine.withoutNestedItems([category])[0].items.count == 2)
    }

    // MARK: Game engines

    @Test func unrealIsKeptAndNamesTheProjectsUsingIt() throws {
        let home = try TestHome()
        try home.file("Shared/Epic Games/UE_5.9/Engine/Binaries/x", bytes: 50_000)
        try home.file("Shared/Epic Games/UE_5.8/Engine/Binaries/x", bytes: 50_000)
        try home.file("work/Dungeon/Dungeon.uproject", contents: #"{"EngineAssociation": "5.9"}"#)
        try home.folder("work/dev")
        let items = EnginesScanner().items(in: context(home, locations: ["work/dev"], shared: home.path("Shared")))
        let used = try #require(items.first { $0.title == "Unreal Engine 5.9" })
        #expect(used.isKept)
        #expect(used.detail == "Kept · Used by Dungeon")
        #expect(used.size >= 50_000)
        let unused = try #require(items.first { $0.title == "Unreal Engine 5.8" })
        #expect(unused.detail == "Kept · No project in your folders uses it")
    }

    @Test func godotTemplatesAreOfferedWithTheProjectsThatExportWithThem() throws {
        let home = try TestHome()
        try home.file("Library/Application Support/Godot/export_templates/4.8.stable/macos.zip", bytes: 50_000)
        try home.file("Library/Application Support/Godot/export_templates/4.2.1.stable/macos.zip", bytes: 50_000)
        try home.file("dev/game/project.godot", contents: """
            config_version=5
            [application]
            config/name="Muda"
            config/features=PackedStringArray("4.8", "Forward Plus")
            """)
        let items = EnginesScanner().items(in: context(home))
        let used = try #require(items.first { $0.id == "engines.godot.templates:4.8.stable" })
        #expect(used.detail == "Used by Muda")
        #expect(used.costLevel == .redownload)
        let unused = try #require(items.first { $0.id == "engines.godot.templates:4.2.1.stable" })
        #expect(unused.detail == "No project in your folders uses Godot 4.2.1")
    }

    @Test func engineVersionsAreReadFromTheirFiles() {
        #expect(EngineProjects.godotVersion(inProjectFile: #"config/features=PackedStringArray("4.3", "Mobile")"#) == "4.3")
        #expect(EngineProjects.godotName(inProjectFile: "config/name=\"Patformer\"") == "Patformer")
        #expect(EnginesScanner.godotVersion(URL(fileURLWithPath: "/t/4.8.1.rc2")) == "4.8.1")
        #expect(EnginesScanner.unrealVersion(URL(fileURLWithPath: "/s/UE_5.9")) == "5.9")
    }

    @Test func gameProjectsBesideTheProjectLocationsAreFound() {
        let home = URL(fileURLWithPath: "/Users/me")
        let roots = EngineProjects.searchRoots([home.appendingPathComponent("Code/apps"), home.appendingPathComponent("Games")], home: home)
        #expect(roots.map(\.path) == ["/Users/me/Code/apps", "/Users/me/Games", "/Users/me/Code"])
    }

    // MARK: Ignored folders

    func git(_ dir: URL, _ arguments: [String]) throws {
        let output = try CommandRunner.run("/usr/bin/git", ["-C", dir.path, "-c", "user.email=t@t", "-c", "user.name=t", "-c", "commit.gpgsign=false"] + arguments)
        #expect(output.status == 0, "git \(arguments.joined(separator: " ")): \(output.stderr)")
    }

    @Test func bigIgnoredFoldersAreListedButNotBuildOutputsOrHiddenOnes() throws {
        let home = try TestHome()
        let repo = try home.folder("dev/promo")
        try home.file("dev/promo/package.json", contents: #"{"dependencies": {"remotion": "4.0.0"}}"#)
        try home.file("dev/promo/.gitignore", contents: "out/\ndrafts/\nnode_modules/\n.cache/\nsmall/\n")
        try home.file("dev/promo/out/intro.mp4", bytes: 2_000_000)
        try home.file("dev/promo/out/poster.png", bytes: 100_000)
        try home.file("dev/promo/drafts/a.blend", bytes: 1_500_000)
        try home.file("dev/promo/node_modules/x.js", bytes: 2_000_000)
        try home.file("dev/promo/.cache/x.bin", bytes: 2_000_000)
        try home.file("dev/promo/small/x.png", bytes: 10_000)
        try git(repo, ["init", "-q", "-b", "main"])
        try git(repo, ["add", "."])
        try git(repo, ["commit", "-q", "-m", "init"])

        let items = IgnoredFilesScanner(minimumSize: 1_000_000).items(in: context(home, runsCommands: true))
        #expect(Set(items.map(\.title)) == ["out", "drafts"])
        let out = try #require(items.first { $0.title == "out" })
        #expect(out.safety == .personal)
        #expect(out.action == .moveToTrash([repo.appendingPathComponent("out", isDirectory: true)]))
        #expect(out.detail?.hasPrefix("Videos · ") == true)
        #expect(out.reason?.contains("npx remotion render") == true)
        let drafts = try #require(items.first { $0.title == "drafts" })
        #expect(drafts.detail?.hasPrefix("3D files · ") == true)
        #expect(drafts.reason?.contains("may be the only copy") == true)
    }

    @Test func ignoredFoldersNeedGit() throws {
        let home = try TestHome()
        try home.file("dev/promo/package.json", contents: "{}")
        #expect(IgnoredFilesScanner().probes(in: context(home)).isEmpty)
    }

    // MARK: Toolchains

    @Test func kotlinNativeIsSafeOnlyWhenNoProjectUsesItsVersion() throws {
        let home = try TestHome()
        try home.file(".konan/kotlin-native-prebuilt-macos-aarch64-2.5.0/bin/x", bytes: 50_000)
        try home.file(".konan/kotlin-native-prebuilt-macos-aarch64-1.9.0/bin/x", bytes: 50_000)
        try home.file(".konan/dependencies/llvm/x", bytes: 50_000)
        try home.file(".cache/codex-runtimes/node/x", bytes: 50_000)
        try home.file("dev/app/settings.gradle.kts", contents: "rootProject.name = \"app\"\n")
        try home.file("dev/app/gradle/libs.versions.toml", contents: "[versions]\nkotlin = \"2.5.0\"\n")
        let items = ToolchainsScanner().items(in: context(home))
        #expect(items.first { $0.title == "Kotlin/Native 2.5.0" }?.safety == .review)
        #expect(items.first { $0.title == "Kotlin/Native 1.9.0" }?.safety == .safe)
        #expect(items.contains { $0.id == "toolchains.konan.dependencies" })
        #expect(items.contains { $0.id == "toolchains.codex.runtimes" })
    }

    @Test func kotlinVersionsAreReadFromCatalogsAndPluginBlocks() {
        #expect(KotlinVersions.versionsIn("kotlin = \"2.1.0\"\nagp = \"8.5.0\"") == ["2.1.0"])
        #expect(KotlinVersions.versionsIn(#"    kotlin("multiplatform") version "2.0.21" apply false"#) == ["2.0.21"])
        #expect(KotlinVersions.versionsIn(#"id("org.jetbrains.kotlin.android") version "1.9.24""#) == ["1.9.24"])
        #expect(KotlinVersions.versionsIn(#"id("com.android.application") version "8.5.0""#).isEmpty)
    }

    // MARK: AI tools

    @Test func recentConversationsAreShownAndTheBigOnesOffered() throws {
        let home = try TestHome()
        try home.file(".claude/projects/app/big.jsonl", bytes: 300_000)
        try home.file(".claude/projects/app/big/tool-results/x.txt", bytes: 300_000)
        try home.file(".claude/projects/app/small.jsonl", bytes: 20_000)
        try home.file(".claude/projects/app/memory/MEMORY.md", contents: "x")
        let items = AIToolsScanner(largeConversation: 500_000).recentClaudeCodeConversations(context(home))
        let large = try #require(items.first { $0.id == "ai.claude.conversations.large" })
        #expect(large.action.paths.map(\.standardizedFileURL.path) == [".claude/projects/app/big.jsonl", ".claude/projects/app/big"].map { home.path($0).standardizedFileURL.path })
        #expect(large.safety == .review)
        let recent = try #require(items.first { $0.id == "ai.claude.conversations.recent" })
        #expect(recent.isKept)
        #expect(recent.detail?.contains("1 conversation") == true)
    }

    @Test func theClaudeAppsDataIsListedAndKept() throws {
        let home = try TestHome()
        try home.file("Library/Application Support/Claude/vm_bundles/claudevm.bundle/disk.img", bytes: 50_000)
        try home.file("Library/Application Support/Claude/claude-code/2.1/claude", bytes: 50_000)
        try home.file("Library/Application Support/Claude/claude-code-vm/2.1/claude", bytes: 50_000)
        let items = ClaudeAppData.parts.compactMap { $0.item(context(home)) }
        #expect(items.map(\.id) == ["ai.claude-app.vm", "ai.claude-app.code"])
        #expect(items.allSatisfy { $0.isKept })
        #expect(items.allSatisfy { $0.reason?.contains("Settings → Desktop app → Storage") == true })
    }

    // MARK: macOS and apps

    @Test func macOSAddsUpTheSystemVolumesOfTheStartupContainer() throws {
        let list: [String: Any] = ["Containers": [
            ["ContainerReference": "disk9", "Volumes": [["Roles": ["System"], "CapacityInUse": 999]]],
            ["ContainerReference": "disk3", "Volumes": [
                ["Roles": ["System"], "CapacityInUse": 100],
                ["Roles": ["Preboot"], "CapacityInUse": 20],
                ["Roles": ["VM"], "CapacityInUse": 5],
                ["Roles": ["Data"], "CapacityInUse": 4_000],
                ["Roles": [String](), "CapacityInUse": 7],
            ]],
        ]]
        let item = try #require(SystemScanner.macOSItem(apfsList: list, container: "disk3"))
        #expect(item.size == 125)
        #expect(item.isKept)
        #expect(item.detail == "Kept · System, Preboot, VM volumes")
    }

    @Test func bigAppsGetALineAndTheRestAreAddedUp() throws {
        let home = try TestHome()
        try home.file("Applications/Big.app/Contents/MacOS/Big", bytes: 200_000)
        try home.file("Applications/Tiny.app/Contents/MacOS/Tiny", bytes: 10_000)
        try home.file("Applications/Utilities/Tool.app/Contents/MacOS/Tool", bytes: 10_000)
        let items = SystemScanner(appLineMinimum: 100_000).appItems(in: [home.path("Applications")])
        #expect(items.map(\.title) == ["Big", "Other apps"])
        #expect(items.last?.detail == "Kept · 2 apps under \(ByteFormat.short(100_000))")
        #expect(items.allSatisfy { $0.isKept })
    }

    @Test func theSystemIsLeftAloneInTests() throws {
        let home = try TestHome()
        #expect(SystemScanner().probes(in: context(home)).isEmpty)
    }
}
