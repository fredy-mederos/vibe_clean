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
        let supportFolder = SettingsStore.defaultURL.deletingLastPathComponent()
        let measureHelper = MeasureHelperInstall.ensure(
            bundled: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(MeasureHelperInstall.name)"),
            in: supportFolder
        )
        return AppDependencies(
            engine: Scanners.engine(measureHelper: measureHelper),
            settings: SettingsStore(),
            history: HistoryStore(),
            lastScan: ScanCacheStore(),
            disks: MountedDisks(),
            cleaner: Cleaner(
                home: home, temporaryDirectory: temporaryDirectory,
                externalDisks: { MountedDisks().disks().external.map(\.root) }
            ),
            blockers: BlockerCheck(),
            home: home,
            temporaryDirectory: temporaryDirectory,
            temporaryPaths: TemporaryFolder.userPaths,
            supportFolder: supportFolder,
            measureHelper: measureHelper
        )
    }
}
