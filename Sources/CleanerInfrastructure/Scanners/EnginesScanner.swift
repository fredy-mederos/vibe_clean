import CleanerApplication
import CleanerDomain
import Foundation

/// Game engines: an Unreal Engine install takes tens of gigabytes outside your home folder, so it's listed for its
/// size with the projects that use it. Engines are removed with their own launcher, never here; their caches and
/// downloaded export templates can be cleaned.
public struct EnginesScanner: CleanupScanner {
    public let categoryID = "engines"
    public let title = "Game engines"
    public let symbol = "gamecontroller"

    public init() {}

    static let unrealEditor = Blocker(name: "Unreal Editor", processPattern: "UnrealEditor")
    static let godot = Blocker(name: "Godot", bundleIDs: ["org.godotengine.godot"])

    public func probes(in context: ScanContext) -> [ItemProbe] {
        let projects = EngineProjects.find(in: EngineProjects.searchRoots(context.projectLocations, home: context.home, externalDisks: context.externalDisks))
        var probes: [ItemProbe] = []
        if let shared = context.sharedFolder {
            for install in FileInfo.subdirectories(of: shared.appendingPathComponent("Epic Games"))
            where install.lastPathComponent.hasPrefix("UE_") {
                probes.append(.one { unrealItem(install, projects: projects, home: context.home) })
            }
        }
        for folder in context.applicationFolders {
            for editor in FileInfo.subdirectories(of: folder.appendingPathComponent("Unity/Hub/Editor")) {
                probes.append(.one { unityItem(editor, projects: projects, home: context.home) })
            }
        }
        for templates in FileInfo.subdirectories(of: context.path("Library/Application Support/Godot/export_templates")) {
            probes.append(.one { godotTemplatesItem(templates, projects: projects, home: context.home) })
        }
        probes.append(.one {
            CleanupItem.folders(
                id: "engines.unreal.zen",
                title: "Unreal Engine shared cache",
                detail: "~/Library/Application Support/Epic/UnrealEngine/Common/Zen",
                urls: [context.path("Library/Application Support/Epic/UnrealEngine/Common/Zen")],
                safety: .safe,
                reason: "Shaders and cooked assets Unreal's Zen server keeps for every project, so opening one is faster.",
                cost: "The next time you open a project, the editor prepares its shaders again",
                costLevel: .rebuild,
                afterCleaning: "Unreal fills it again as you open and cook projects.",
                blockers: [Self.unrealEditor, Blocker(name: "Unreal Zen server", processPattern: "zenserver")]
            )
        })
        return probes
    }

    // MARK: Items

    /// `UE_5.9` → "5.9".
    static func unrealVersion(_ install: URL) -> String {
        String(install.lastPathComponent.dropFirst("UE_".count))
    }

    func unrealItem(_ install: URL, projects: EngineProjects, home: URL) -> CleanupItem? {
        let version = Self.unrealVersion(install)
        let users = projects.unreal.filter { $0.version == version }.map(\.name)
        return Self.keptEngine(
            id: "engines.unreal:\(install.path)",
            title: "Unreal Engine \(version)",
            folder: install,
            users: users,
            reason: "Unreal Engine \(version), installed by the Epic Games Launcher for every user of this Mac.",
            removal: "Remove it in the Epic Games Launcher: Unreal Engine → Library → the version's menu → Remove.",
            home: home
        )
    }

    func unityItem(_ editor: URL, projects: EngineProjects, home: URL) -> CleanupItem? {
        let version = editor.lastPathComponent
        let users = projects.unity.filter { $0.version == version }.map(\.name)
        return Self.keptEngine(
            id: "engines.unity:\(editor.path)",
            title: "Unity \(version)",
            folder: editor,
            users: users,
            reason: "Unity \(version), installed by Unity Hub.",
            removal: "Remove it in Unity Hub → Installs → the version's menu → Uninstall.",
            home: home
        )
    }

    /// An engine is listed so you see what it takes, and kept: its launcher removes it cleanly.
    static func keptEngine(
        id: String, title: String, folder: URL, users: [String], reason: String, removal: String, home: URL
    ) -> CleanupItem? {
        let size = DirectorySize.reclaimableSize(of: folder)
        guard size > 0 else { return nil }
        let usage = users.isEmpty ? "No project in your folders uses it" : "Used by \(Self.list(users))"
        return CleanupItem(
            id: id,
            title: title,
            detail: "Kept · \(usage)",
            size: size,
            safety: .review,
            action: .keep,
            reason: "\(reason) \(users.isEmpty ? "None of the projects in your folders use it." : "\(usage).")",
            afterCleaning: removal,
            revealURL: folder,
            lastUsed: FileInfo.modificationDate(folder),
            dateKind: .modified
        )
    }

    /// `4.8.stable` → "4.8", `4.8.1.rc2` → "4.8.1".
    static func godotVersion(_ templates: URL) -> String {
        templates.lastPathComponent.split(separator: ".").prefix { $0.allSatisfy(\.isNumber) }.joined(separator: ".")
    }

    func godotTemplatesItem(_ templates: URL, projects: EngineProjects, home: URL) -> CleanupItem? {
        let version = Self.godotVersion(templates)
        // A project names its minor version ("4.8"), which a template's patch version ("4.8.1") belongs to.
        let users = projects.godot.filter { version == $0.version || version.hasPrefix($0.version + ".") }.map(\.name)
        return CleanupItem.folders(
            id: "engines.godot.templates:\(templates.lastPathComponent)",
            title: "Godot \(version) export templates",
            detail: users.isEmpty ? "No project in your folders uses Godot \(version)" : "Used by \(Self.list(users))",
            urls: [templates],
            safety: .review,
            reason: "The players Godot \(version) packs into exported games, for every platform. "
                + (users.isEmpty ? "None of the projects in your folders use this version." : "You need them to export \(Self.list(users))."),
            cost: "{size} re-download when you export a game",
            costLevel: .redownload,
            afterCleaning: "Download them again in Godot → Editor → Manage Export Templates.",
            blockers: [Self.godot],
            lastUsed: FileInfo.modificationDate(templates)
        )
    }

    static func list(_ names: [String]) -> String {
        let unique = Array(Set(names)).sorted()
        return unique.count > 3 ? unique.prefix(3).joined(separator: ", ") + " and \(unique.count - 3) more" : unique.joined(separator: ", ")
    }
}

/// The game projects in your folders and the engine version each one asks for.
struct EngineProjects: Sendable {
    struct Project: Sendable, Equatable {
        var name: String
        var version: String
    }

    var unreal: [Project] = []
    var unity: [Project] = []
    var godot: [Project] = []

    /// Folders never entered while looking for game projects.
    static let skippedFolders: Set<String> = [
        "node_modules", "Pods", "build", "DerivedData", "Library", "Binaries", "Intermediate", "Saved", "Content",
    ]

    /// Walks `locations` down to `maxDepth` folders for `.uproject` files, `project.godot` and Unity's
    /// `ProjectSettings/ProjectVersion.txt`. Hidden folders, worktrees included, aren't entered.
    static func find(in locations: [URL], maxDepth: Int = 4) -> EngineProjects {
        var found = EngineProjects()
        var queue = locations.map { ($0, 0) }
        var visited = Set<String>()
        var index = 0
        while index < queue.count {
            let (folder, depth) = queue[index]
            index += 1
            guard visited.insert(folder.standardizedFileURL.path).inserted else { continue }
            let entries = FileInfo.entries(of: folder)
            let names = entries.map(\.name)
            for name in names where name.hasSuffix(".uproject") {
                let json = FileInfo.json(at: folder.appendingPathComponent(name))
                if let version = json?["EngineAssociation"] as? String, !version.isEmpty {
                    found.unreal.append(Project(name: String(name.dropLast(".uproject".count)), version: version))
                }
            }
            if names.contains("project.godot"),
               let text = try? String(contentsOf: folder.appendingPathComponent("project.godot"), encoding: .utf8),
               let version = godotVersion(inProjectFile: text) {
                found.godot.append(Project(name: godotName(inProjectFile: text) ?? folder.lastPathComponent, version: version))
            }
            if names.contains("ProjectSettings"),
               let text = try? String(contentsOf: folder.appendingPathComponent("ProjectSettings/ProjectVersion.txt"), encoding: .utf8),
               let line = text.split(separator: "\n").first(where: { $0.hasPrefix("m_EditorVersion:") }) {
                let version = line.dropFirst("m_EditorVersion:".count).trimmingCharacters(in: .whitespaces)
                found.unity.append(Project(name: folder.lastPathComponent, version: version))
            }
            guard depth < maxDepth else { continue }
            for child in FileInfo.subdirectories(of: folder, in: entries) {
                let name = child.lastPathComponent
                if name.hasPrefix(".") || skippedFolders.contains(name) || ProjectDiscovery.packageExtensions.contains(child.pathExtension.lowercased()) { continue }
                queue.append((child, depth + 1))
            }
        }
        return found
    }

    /// The project locations and the folders they're in: a game project often sits beside them (an Unreal project
    /// has none of the files that mark a project). Your home folder itself isn't walked, nor a whole
    /// external disk.
    static func searchRoots(_ locations: [URL], home: URL, externalDisks: [URL] = []) -> [URL] {
        let tops = ([home] + externalDisks).map(\.standardizedFileURL.path)
        var roots: [URL] = []
        var seen = Set<String>()
        for url in locations + locations.map({ $0.deletingLastPathComponent() }) {
            let path = url.standardizedFileURL.path
            guard tops.contains(where: { path.hasPrefix($0 + "/") }), !tops.contains(path), seen.insert(path).inserted else { continue }
            roots.append(url.standardizedFileURL)
        }
        return roots
    }

    /// `config/name="Muda"` → "Muda".
    static func godotName(inProjectFile text: String) -> String? {
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("config/name=") }) else { return nil }
        let name = line.dropFirst("config/name=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        return name.isEmpty ? nil : name
    }

    /// `config/features=PackedStringArray("4.8", "Forward Plus")` → "4.8".
    static func godotVersion(inProjectFile text: String) -> String? {
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("config/features=") }) else { return nil }
        return line.split(separator: "\"").first { part in
            !part.isEmpty && part.allSatisfy { $0.isNumber || $0 == "." } && part.contains(".")
        }.map(String.init)
    }
}
