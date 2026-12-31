import CleanerApplication
import CleanerDomain
import Foundation

/// Finds code projects and the folders that hold them.
///
/// First launch walks the home folder to find projects, then saves their parent folders
/// ("locations", e.g. `~/Documents/projects`) so later scans only walk those.
public enum ProjectDiscovery {
    static let markerFiles: Set<String> = [
        "settings.gradle", "settings.gradle.kts", "build.gradle", "build.gradle.kts",
        "Package.swift", "Podfile", "package.json", "pubspec.yaml",
        "Cargo.toml", "pom.xml", "go.mod", "mix.exs", "Gemfile", "pyproject.toml",
        // Godot.
        "project.godot",
    ]
    /// Unreal projects are found by their `.uproject` file.
    static let markerExtensions: Set<String> = ["xcodeproj", "xcworkspace", "sln", "csproj", "uproject"]

    /// Never descend into these while looking for projects.
    static let skippedFolders: Set<String> = [
        "Library", "Applications", "Movies", "Music", "Pictures", "Public",
        "node_modules", "Pods", "build", "DerivedData", "Carthage", "vendor", "venv",
    ]

    /// Folders Finder shows as one file: a Photos library alone holds thousands of folders and no project.
    static let packageExtensions: Set<String> = [
        "app", "photoslibrary", "musiclibrary", "tvlibrary", "xcarchive", "bundle", "framework", "xcframework", "dsym",
        "logicx", "fcpbundle", "imovielibrary",
    ]

    /// Whether looking for projects goes into a folder with this name.
    static func isSearched(_ folder: URL) -> Bool {
        let name = folder.lastPathComponent
        return !name.hasPrefix(".") && !skippedFolders.contains(name) && !markerExtensions.contains(folder.pathExtension)
            && !packageExtensions.contains(folder.pathExtension.lowercased())
    }

    public static func isProjectRoot(_ url: URL) -> Bool {
        isProjectRoot(names: FileInfo.childNames(of: url))
    }

    static func isProjectRoot(names: [String]) -> Bool {
        if names.contains(where: { markerFiles.contains($0) || markerExtensions.contains(($0 as NSString).pathExtension) }) {
            return true
        }
        // Unity projects.
        return names.contains("Assets") && names.contains("ProjectSettings")
    }

    /// Toolchains that look like projects but aren't yours to clean (e.g. the Flutter SDK).
    static func isToolchain(_ url: URL) -> Bool {
        FileInfo.exists(url.appendingPathComponent("bin/flutter"))
    }

    /// Breadth-first walk that stops at the first project root on each branch.
    /// - Parameter rootsCanBeProjects: false when walking the home folder itself.
    public static func findProjects(in roots: [URL], maxDepth: Int, rootsCanBeProjects: Bool = true) -> [URL] {
        var projects: [URL] = []
        var visited = Set<String>()

        for root in roots {
            var queue: [(url: URL, depth: Int)] = [(root.standardizedFileURL, 0)]
            var index = 0
            while index < queue.count {
                let (dir, depth) = queue[index]
                index += 1
                guard visited.insert(dir.path).inserted else { continue }
                if isToolchain(dir) { continue }
                let entries = FileInfo.entries(of: dir)
                // A stray package.json at the top of a disk doesn't make the whole disk a project.
                let isDisk = dir.deletingLastPathComponent().path == "/Volumes"
                if depth > 0 || (rootsCanBeProjects && !isDisk), isProjectRoot(names: entries.map(\.name)) {
                    projects.append(dir)
                    continue
                }
                guard depth < maxDepth else { continue }
                for child in FileInfo.subdirectories(of: dir, in: entries) where isSearched(child) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return projects
    }

    /// Turns project paths into the folders worth remembering.
    ///
    /// A project's location is its ancestor two levels below home (`~/Documents/projects/work/app` →
    /// `~/Documents/projects`), or its parent if it is shallower. Projects sitting directly in home are
    /// their own location. Nested locations collapse into their ancestor.
    public static func locations(for projects: [URL], home: URL) -> [URL] {
        let homeComponents = home.standardizedFileURL.pathComponents
        let candidates: [String] = projects.map { project in
            let components = project.standardizedFileURL.pathComponents
            guard components.count > homeComponents.count,
                  Array(components.prefix(homeComponents.count)) == homeComponents
            else {
                return project.standardizedFileURL.deletingLastPathComponent().path
            }
            let depth = components.count - homeComponents.count
            let locationDepth = min(2, depth - 1)
            if locationDepth == 0 { return project.standardizedFileURL.path }
            return NSString.path(withComponents: Array(components.prefix(homeComponents.count + locationDepth)))
        }
        return ProjectLocations.collapse(candidates).map { URL(fileURLWithPath: $0) }
    }


    /// First-launch discovery: walk home and return the project locations to remember.
    public static func discoverLocations(home: URL) -> [URL] {
        let projects = findProjects(in: [home], maxDepth: 6, rootsCanBeProjects: false)
        return locations(for: projects, home: home)
    }

    /// Git repositories inside the locations, also those with no project file at the top (notes, docs, labs).
    /// Stops at each repository: nested ones are its submodules or worktrees.
    public static func repositories(inLocations locations: [URL], maxDepth: Int = 6) -> [URL] {
        var repositories: [URL] = []
        var queue = locations.filter(FileInfo.isDirectory).map { (url: $0.standardizedFileURL, depth: 0) }
        var index = 0
        while index < queue.count {
            let (dir, depth) = queue[index]
            index += 1
            if FileInfo.isDirectory(dir.appendingPathComponent(".git")) {
                repositories.append(dir)
                continue
            }
            guard depth < maxDepth else { continue }
            for child in FileInfo.subdirectories(of: dir) where isSearched(child) {
                queue.append((child, depth + 1))
            }
        }
        return repositories
    }

    /// Regular scans: projects inside the remembered locations.
    public static func projects(inLocations locations: [URL]) -> [URL] {
        findProjects(in: locations.filter(FileInfo.isDirectory), maxDepth: 6)
    }
}
