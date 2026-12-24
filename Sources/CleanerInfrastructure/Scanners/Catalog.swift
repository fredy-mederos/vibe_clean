import CleanerApplication
import CleanerDomain
import Foundation

/// Every scanner, in the order their categories are shown.
public enum Scanners {
    public static let all: [any CleanupScanner] = [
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
        ProtectedDataScanner(),
        SystemScanner(),
    ]

    /// The engine with every scanner, finding projects on the disk.
    public static var engine: ScanEngine {
        ScanEngine(scanners: all, projectFinder: ProjectFinder())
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
