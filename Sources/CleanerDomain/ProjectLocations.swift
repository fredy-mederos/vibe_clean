import Foundation

public enum ProjectLocations {
    /// Whether a path is a folder or inside it.
    static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder + "/")
    }

    /// Removes duplicates and paths already covered by an ancestor in the list.
    public static func collapse(_ paths: [String]) -> [String] {
        var kept: [String] = []
        for path in Set(paths).sorted(by: { $0.count < $1.count }) {
            if !kept.contains(where: { isInside(path, $0) }) {
                kept.append(path)
            }
        }
        return kept.sorted()
    }

    /// The saved locations with what a new walk of the home folder found, so projects made since show up by
    /// themselves. A found folder you removed in Settings, one inside it, or one that holds it stays out.
    /// - Parameter wholeDisks: where the external disks are mounted. They're scanned as disks, so they aren't
    ///   locations themselves, and having removed one says nothing about the projects on it.
    public static func merge(saved: [String], found: [String], removed: [String], wholeDisks: [String] = []) -> [String] {
        let saved = saved.filter { !wholeDisks.contains($0) }
        let removed = removed.filter { !wholeDisks.contains($0) }
        let welcome = found.filter { path in
            !removed.contains { isInside(path, $0) || isInside($0, path) }
        }
        return collapse(saved + welcome)
    }
}
