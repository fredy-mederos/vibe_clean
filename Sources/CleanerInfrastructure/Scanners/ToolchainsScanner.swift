import CleanerApplication
import CleanerDomain
import Foundation

/// Compilers and runtimes that build tools download into your home folder and never remove: Kotlin/Native for
/// each Kotlin version, its LLVM and sysroots, and the runtimes Codex fetches.
public struct ToolchainsScanner: CleanupScanner {
    public let categoryID = "toolchains"
    public let title = "Toolchains"
    public let symbol = "hammer"

    public init() {}

    static let prebuiltPrefix = "kotlin-native-prebuilt-"

    public func probes(in context: ScanContext) -> [ItemProbe] {
        let konan = context.path(".konan")
        let prebuilts = FileInfo.subdirectories(of: konan).filter { $0.lastPathComponent.hasPrefix(Self.prebuiltPrefix) }
        var probes: [ItemProbe] = []
        if !prebuilts.isEmpty {
            probes.append(ItemProbe {
                let used = KotlinVersions.find(in: context.allProjects())
                return prebuilts.compactMap { kotlinNativeItem($0, usedVersions: used) }
            })
        }
        probes.append(.one {
            CleanupItem.folders(
                id: "toolchains.konan.dependencies",
                title: "Kotlin/Native dependencies",
                detail: "~/.konan/dependencies",
                urls: [konan.appendingPathComponent("dependencies")],
                safety: .review,
                reason: "LLVM, sysroots and libraries Kotlin/Native downloads for each target it builds for.",
                cost: "{size} re-download on the next Kotlin/Native build",
                costLevel: .redownload,
                afterCleaning: "Gradle downloads what a build needs again.",
                blockers: [.gradleDaemon]
            )
        })
        probes.append(.one {
            CleanupItem.folders(
                id: "toolchains.konan.cache",
                title: "Kotlin/Native cache",
                detail: "~/.konan/cache",
                urls: [konan.appendingPathComponent("cache")],
                safety: .safe,
                reason: "Compiled platform libraries Kotlin/Native reuses between builds.",
                cost: "The next Kotlin/Native build is slower",
                costLevel: .rebuild,
                afterCleaning: "Rebuilt on the next Kotlin/Native build.",
                blockers: [.gradleDaemon]
            )
        })
        probes.append(.one {
            CleanupItem.folders(
                id: "toolchains.codex.runtimes",
                title: "Codex runtimes",
                detail: "~/.cache/codex-runtimes",
                urls: [context.path(".cache/codex-runtimes")],
                safety: .review,
                reason: "Language runtimes and tools Codex downloads to run commands.",
                cost: "{size} re-download the next time Codex needs them",
                costLevel: .redownload,
                afterCleaning: "Codex downloads what it needs again.",
                blockers: [Blocker(name: "Codex", bundleIDs: ["com.openai.codex"], processPattern: "bin/codex")]
            )
        })
        return probes
    }

    /// `kotlin-native-prebuilt-macos-aarch64-2.5.0` → "2.5.0".
    static func kotlinVersion(_ prebuilt: URL) -> String {
        String(prebuilt.lastPathComponent.split(separator: "-").last ?? "")
    }

    func kotlinNativeItem(_ prebuilt: URL, usedVersions: Set<String>) -> CleanupItem? {
        let version = Self.kotlinVersion(prebuilt)
        let used = usedVersions.contains(version)
        return CleanupItem.folders(
            id: "toolchains.kotlin-native:\(prebuilt.lastPathComponent)",
            title: "Kotlin/Native \(version)",
            detail: used ? "A project in your folders uses Kotlin \(version)" : "No project in your folders uses Kotlin \(version)",
            urls: [prebuilt],
            safety: used ? .review : .safe,
            reason: used
                ? "The Kotlin/Native \(version) compiler, which your Kotlin Multiplatform projects build their Apple targets with."
                : "The Kotlin/Native \(version) compiler. None of the projects in your folders use Kotlin \(version) anymore.",
            cost: "{size} re-download the next time a project builds with Kotlin \(version)",
            costLevel: .redownload,
            afterCleaning: "Gradle downloads it again when a project needs Kotlin \(version).",
            blockers: [.gradleDaemon],
            lastUsed: FileInfo.modificationDate(prebuilt)
        )
    }
}

/// The Kotlin versions your projects ask for, from Gradle's version catalog or the plugins block.
enum KotlinVersions {
    static func find(in projects: [URL]) -> Set<String> {
        var versions = Set<String>()
        for project in projects {
            for file in ["gradle/libs.versions.toml", "build.gradle.kts", "settings.gradle.kts", "build.gradle"] {
                guard let text = try? String(contentsOf: project.appendingPathComponent(file), encoding: .utf8) else { continue }
                versions.formUnion(versionsIn(text))
            }
        }
        return versions
    }

    /// `kotlin = "2.5.0"` in a catalog, `kotlin("multiplatform") version "2.5.0"` or
    /// `id("org.jetbrains.kotlin.android") version "2.5.0"` in a build script.
    static func versionsIn(_ text: String) -> Set<String> {
        var versions = Set<String>()
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let match = trimmed.firstMatch(of: /^kotlin\s*=\s*"([0-9][0-9A-Za-z.\-]*)"/) {
                versions.insert(String(match.1))
            } else if trimmed.contains("kotlin"), let match = trimmed.firstMatch(of: /kotlin[^"]*"?\)?\s*version\s*"([0-9][0-9A-Za-z.\-]*)"/) {
                versions.insert(String(match.1))
            }
        }
        return versions
    }
}
