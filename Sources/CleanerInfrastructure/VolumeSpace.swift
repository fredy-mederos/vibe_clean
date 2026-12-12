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
        var available = values.volumeAvailableCapacityForImportantUsage ?? 0
        if available <= 0 { available = Int64(values.volumeAvailableCapacity ?? 0) }
        return DiskSpace(total: total, available: available)
    }
}
