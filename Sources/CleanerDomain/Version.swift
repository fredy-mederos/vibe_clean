import Foundation

/// Numeric comparison of dotted version strings ("2026.1.10" > "2026.1.9", "8.13" > "8.9").
public enum Version {
    public static func components(_ version: String) -> [Int] {
        version.split(separator: ".").map { part in
            Int(part.prefix(while: \.isNumber)) ?? 0
        }
    }

    public static func isOrderedBefore(_ a: String, _ b: String) -> Bool {
        let lhs = components(a)
        let rhs = components(b)
        for index in 0..<max(lhs.count, rhs.count) {
            let l = index < lhs.count ? lhs[index] : 0
            let r = index < rhs.count ? rhs[index] : 0
            if l != r { return l < r }
        }
        return a < b
    }
}
