import CleanerApplication
import CleanerDomain
import Foundation

/// The free and total space of a volume, the startup disk by default.
public struct VolumeSpace: DiskSpaceReading {
    public var volume: URL

    public init(volume: URL = URL(fileURLWithPath: "/")) {
        self.volume = volume
    }

    public func read() throws -> DiskSpace {
        let values = try volume.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
        ])
        let total = Int64(values.volumeTotalCapacity ?? 0)
        let free = Int64(values.volumeAvailableCapacity ?? 0)
        var available = values.volumeAvailableCapacityForImportantUsage ?? 0
        if available <= 0 { available = free }
        // Finder counts what macOS can free on demand as available; the plain free space doesn't.
        return DiskSpace(total: total, available: available, purgeable: max(available - free, 0))
    }
}
