import Foundation

public enum ProjectLocations {
    /// Removes duplicates and paths already covered by an ancestor in the list.
    public static func collapse(_ paths: [String]) -> [String] {
        var kept: [String] = []
        for path in Set(paths).sorted(by: { $0.count < $1.count }) {
            if !kept.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                kept.append(path)
            }
        }
        return kept.sorted()
    }

    /// The saved locations with what a new walk of the home folder found, so projects made since show up by
    /// themselves. A found folder you removed in Settings, one inside it, or one that holds it stays out.
    public static func merge(saved: [String], found: [String], removed: [String]) -> [String] {
        let isInside = { (path: String, folder: String) in path == folder || path.hasPrefix(folder + "/") }
        let welcome = found.filter { path in
            !removed.contains { isInside(path, $0) || isInside($0, path) }
        }
        return collapse(saved + welcome)
    }
}
