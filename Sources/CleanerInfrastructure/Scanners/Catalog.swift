import CleanerApplication
import CleanerDomain
import Foundation

/// Every scanner, in the order their categories are shown.
public enum Scanners {
    public static var all: [any CleanupScanner] { all(measuringPrivateFoldersWith: LocalFolderMeasurer()) }

    /// Every scanner; Photos, Mail and the apps' data are measured by `measurer` (the app's read-only helper).
    public static func all(measuringPrivateFoldersWith measurer: any FolderMeasuring) -> [any CleanupScanner] { [
        ProjectsScanner(),
        WorktreesScanner(),
        IgnoredFilesScanner(),
        XcodeScanner(),
        AndroidScanner(),
        ToolchainsScanner(),
        EnginesScanner(),
        PackageCachesScanner(),
        IDEScanner(),
        BrowserCachesScanner(),
        AIToolsScanner(),
        DockerScanner(),
        TempFilesScanner(),
        LargeFilesScanner(),
        ProjectFilesScanner(),
        ProtectedDataScanner(measurer: measurer),
        OtherDataScanner(measurer: measurer),
        SystemScanner(),
    ] }

    /// The engine with every scanner, finding projects on the disk.
    public static var engine: ScanEngine {
        ScanEngine(scanners: all, projectFinder: ProjectFinder())
    }

    /// The engine the app runs: what macOS keeps private is measured by the helper at `measureHelper`, if there.
    public static func engine(measureHelper: URL?) -> ScanEngine {
        let measurer: any FolderMeasuring = measureHelper.map { HelperFolderMeasurer(helper: $0) } ?? LocalFolderMeasurer()
        return ScanEngine(scanners: all(measuringPrivateFoldersWith: measurer), projectFinder: ProjectFinder())
    }
}

/// Projects found by their marker files (`ProjectDiscovery`).
public struct ProjectFinder: ProjectFinding {
    public init() {}

    public func projects(inLocations locations: [URL]) -> [URL] {
        ProjectDiscovery.projects(inLocations: locations)
    }

    public func suggestedLocations(home: URL) -> [URL] {
        ProjectDiscovery.discoverLocations(home: home)
    }
}

extension ScanContext {
    /// The projects the engine found for this scan, or found now when a scanner runs on its own (tests, kmmc).
    func allProjects() -> [URL] {
        projects ?? ProjectDiscovery.projects(inLocations: projectLocations)
    }
}

extension PathFormat {
    /// With your own temp folder, `$TMPDIR`.
    public static func abbreviated(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        abbreviated(url, home: home, temporaryPaths: TemporaryFolder.userPaths)
    }
}
