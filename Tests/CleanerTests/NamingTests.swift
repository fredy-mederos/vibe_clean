import Foundation
import Testing
@testable import CleanerApplication
@testable import CleanerDomain
@testable import CleanerInfrastructure

/// Rows say which project, repository or worktree they belong to, so two rows never read the same.
@Suite struct NamingTests {
    let dd = "Library/Developer/Xcode/DerivedData"

    func git(_ dir: URL, _ arguments: [String]) throws {
        let output = try CommandRunner.run("/usr/bin/git", ["-C", dir.path, "-c", "user.email=t@t", "-c", "user.name=t", "-c", "commit.gpgsign=false"] + arguments)
        #expect(output.status == 0, "git \(arguments.joined(separator: " ")): \(output.stderr)")
    }

    func writePlist(_ workspace: String, to folder: String, in home: TestHome) throws {
        let plist = try PropertyListSerialization.data(fromPropertyList: ["WorkspacePath": workspace], format: .xml, options: 0)
        try plist.write(to: home.path("\(dd)/\(folder)/info.plist"))
    }

    @Test func derivedDataWithOnlyLogsIsOneRowPerProject() throws {
        let home = try TestHome()
        try home.file("\(dd)/Acme-aaaaaaaaaaaaaaaaaaaaaaaaaaaa/Logs/Test/run.xcresult/data", bytes: 700_000)
        try home.file("\(dd)/Acme-bbbbbbbbbbbbbbbbbbbbbbbbbbbb/Logs/Test/run.xcresult/data", bytes: 700_000)
        try home.file("\(dd)/Acme-cccccccccccccccccccccccccccc/TestResults/x", bytes: 100_000)

        let context = ScanContext(home: home.url, projectLocations: [], runsSystemCommands: false)
        let items = ScanEngine.scan(XcodeScanner(), context: context).items
        #expect(items.map(\.title) == ["Acme logs and test results"])
        let item = try #require(items.first)
        #expect(item.id == "xcode.derived-logs:Acme")
        #expect(item.detail == "3 folders without build data")
        #expect(item.size >= 1_500_000)
        #expect(item.safety == .safe)
        #expect(item.costLevel == nil)
        guard case .removePaths(let urls) = item.action else { Issue.record("expected paths"); return }
        #expect(urls.count == 3)
    }

    @Test func derivedDataOfAWorktreeNamesTheWorktree() throws {
        let home = try TestHome()
        let repo = try home.folder("dev/app")
        try home.file("dev/app/README.md", contents: "app\n")
        try git(repo, ["init", "-q", "-b", "main"])
        try git(repo, ["add", "."])
        try git(repo, ["commit", "-q", "-m", "init"])
        let feat = home.path("dev/app/.claude/worktrees/feat")
        try git(repo, ["worktree", "add", "-q", "-b", "feat", feat.path])
        try home.file("dev/app/.claude/worktrees/feat/App.xcodeproj/project.pbxproj")
        try home.file("\(dd)/App-dddddddddddddddddddddddddddd/Build/x.o", bytes: 2_000_000)
        try writePlist(feat.appendingPathComponent("App.xcodeproj").path, to: "App-dddddddddddddddddddddddddddd", in: home)

        let context = ScanContext(home: home.url, projectLocations: [], runsSystemCommands: false)
        let item = try #require(ScanEngine.scan(XcodeScanner(), context: context).items.first { $0.title == "App build data" })
        #expect(item.detail == "Worktree feat of app")
    }

    @Test func projectsInsideARepositoryAreNamedWithIt() throws {
        let home = try TestHome()
        let repo = try home.folder("dev/game")
        try home.file("dev/game/.gitignore", contents: "node_modules/\n")
        try home.file("dev/game/web/package.json", contents: "{}")
        try home.file("dev/game/web/node_modules/x.js", bytes: 2_000_000)
        try home.file("dev/solo/package.json", contents: "{}")
        try home.file("dev/solo/node_modules/x.js", bytes: 2_000_000)
        try git(repo, ["init", "-q", "-b", "main"])
        try git(repo, ["add", "."])
        try git(repo, ["commit", "-q", "-m", "init"])

        let context = ScanContext(home: home.url, projectLocations: [home.path("dev")], runsSystemCommands: true)
        let titles = Set(ProjectsScanner().items(in: context).map(\.title))
        #expect(titles == ["game/web", "solo"])
    }
}
