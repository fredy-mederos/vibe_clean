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
}
