import CleanerApplication
import CleanerDomain
import CleanerInfrastructure
import Foundation

// The composition root: the one place in the app that names the adapters.

extension AppDependencies {
    /// The real disk, git, the system's tools and the files in Application Support.
    static var live: AppDependencies {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let temporaryDirectory = TemporaryFolder.user
        return AppDependencies(
            engine: Scanners.engine,
            settings: SettingsStore(),
            history: HistoryStore(),
            lastScan: ScanCacheStore(),
            disk: VolumeSpace(),
            cleaner: Cleaner(home: home, temporaryDirectory: temporaryDirectory),
            blockers: BlockerCheck(),
            home: home,
            temporaryDirectory: temporaryDirectory,
            temporaryPaths: TemporaryFolder.userPaths,
            supportFolder: SettingsStore.defaultURL.deletingLastPathComponent()
        )
    }
}
