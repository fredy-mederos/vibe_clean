import CleanerApplication
import CleanerDomain
import Foundation

/// What the app is given to work with: the ports' adapters, picked by the composition root
/// (`Composition/LiveDependencies.swift`).
struct AppDependencies {
    var engine: ScanEngine
    var settings: any ValueStore<AppSettings>
    var history: any ValueStore<SpaceHistory>
    var lastScan: any ValueStore<SavedScan?>
    var disk: any DiskSpaceReading
    var cleaner: any ItemCleaning
    var blockers: any BlockerChecking
    var home: URL
    /// Your own temp folder (`/var/folders/…/T`), searched for leftovers; nil when macOS doesn't give one.
    var temporaryDirectory: URL?
    /// The temp folder's path as given and with links resolved, shown as `$TMPDIR`.
    var temporaryPaths: [String]
    /// Where the app keeps its files (`~/Library/Application Support/KeepMyMacClean`).
    var supportFolder: URL
    /// "Vibe Clean Measure", the read-only helper you give Full Disk Access: the app's copy of it in `supportFolder`.
    /// Nil when the app runs without one, as with `swift run`.
    var measureHelper: URL? = nil
}
