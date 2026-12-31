import CleanerDomain
import Foundation

// What the outer layers give the app: the composition root picks the adapters (CleanerInfrastructure), tests can
// give their own.

/// Something kept between launches: the settings, the free-space history, the last scan.
public protocol ValueStore<Value>: Sendable {
    associatedtype Value
    /// What was saved, or the value a first launch starts with.
    func load() -> Value
    func save(_ value: Value) throws
}

/// Finds your projects.
public protocol ProjectFinding: Sendable {
    /// The projects inside the chosen folders.
    func projects(inLocations locations: [URL]) -> [URL]
    /// The folders to remember on first launch, found by walking your home folder.
    func suggestedLocations(home: URL) -> [URL]
}

/// Cleans one item as its action says: deletes, moves to the Trash or runs the tool's own command.
public protocol ItemCleaning: Sendable {
    func clean(_ item: CleanupItem) -> CleanupOutcome
}

/// The disks to show and clean, connected right now.
public protocol DiskListing: Sendable {
    /// The startup disk first, then the external ones. Empty when macOS doesn't say.
    func disks() -> [Disk]
    /// Where a folder really is: `~/Projects` may be a link to an external disk, and what's in it takes space there.
    func realLocation(of folder: URL) -> URL
    /// One value each time a disk is connected or disconnected.
    @MainActor func changes() -> AsyncStream<Void>
}

/// Which of the apps that must be quit before cleaning are running now.
public protocol BlockerChecking: Sendable {
    @MainActor func running(_ blockers: [Blocker]) -> [Blocker]
}
