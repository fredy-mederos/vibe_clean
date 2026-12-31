import Foundation

public struct AppSettings: Codable, Sendable, Equatable {
    /// Folders that contain projects. Found automatically on first launch, editable in Settings.
    public var projectLocations: [String] = []
    public var hasDiscoveredProjects = false
    /// When the home folder was last walked for new projects.
    public var lastProjectDiscovery: Date?
    /// Locations you removed in Settings: a new walk doesn't add them back.
    public var removedProjectLocations: [String] = []
    public var notifyOnLowSpace = true
    public var lowSpaceThresholdGB = 20
    /// Projects (and their DerivedData) unused for this long can be selected in one click.
    public var inactiveAfterMonths = 3
    /// Your own files at least this big show up under Large files and downloads.
    public var largeFileThresholdMB = 500
    /// Let Apple's on-device model write the suggestions for your own files (macOS 26+).
    public var smartSuggestions = false
    /// A notification once a week saying how free space changed and what grew.
    public var weeklySummary = true
    /// Simulator runtimes are shown for their size but never offered for cleaning.
    public var keepSimulatorRuntimes = true
    /// How each category's list is ordered, by category ID. Categories without one use their own default.
    public var itemOrders: [String: ItemOrder] = [:]
    /// External disks you turned off, by `Disk.id`: not shown, scanned or cleaned.
    public var ignoredDisks: [String] = []
    /// How the list of categories is ordered: biggest first unless you choose by kind.
    public var categoryOrder: CategoryOrder = .largest

    public init() {}

    public init(from decoder: Decoder) throws {
        // Every field is optional so older settings files keep loading as new fields are added.
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        projectLocations = try container.decodeIfPresent([String].self, forKey: .projectLocations) ?? defaults.projectLocations
        hasDiscoveredProjects = try container.decodeIfPresent(Bool.self, forKey: .hasDiscoveredProjects) ?? defaults.hasDiscoveredProjects
        lastProjectDiscovery = try container.decodeIfPresent(Date.self, forKey: .lastProjectDiscovery)
        removedProjectLocations = try container.decodeIfPresent([String].self, forKey: .removedProjectLocations) ?? defaults.removedProjectLocations
        notifyOnLowSpace = try container.decodeIfPresent(Bool.self, forKey: .notifyOnLowSpace) ?? defaults.notifyOnLowSpace
        lowSpaceThresholdGB = try container.decodeIfPresent(Int.self, forKey: .lowSpaceThresholdGB) ?? defaults.lowSpaceThresholdGB
        inactiveAfterMonths = try container.decodeIfPresent(Int.self, forKey: .inactiveAfterMonths) ?? defaults.inactiveAfterMonths
        largeFileThresholdMB = try container.decodeIfPresent(Int.self, forKey: .largeFileThresholdMB) ?? defaults.largeFileThresholdMB
        smartSuggestions = try container.decodeIfPresent(Bool.self, forKey: .smartSuggestions) ?? defaults.smartSuggestions
        weeklySummary = try container.decodeIfPresent(Bool.self, forKey: .weeklySummary) ?? defaults.weeklySummary
        keepSimulatorRuntimes = try container.decodeIfPresent(Bool.self, forKey: .keepSimulatorRuntimes) ?? defaults.keepSimulatorRuntimes
        ignoredDisks = try container.decodeIfPresent([String].self, forKey: .ignoredDisks) ?? defaults.ignoredDisks
        // An order this version doesn't know is dropped rather than failing the whole file.
        let orders = try? container.decodeIfPresent([String: String].self, forKey: .itemOrders)
        itemOrders = (orders ?? [:]).compactMapValues(ItemOrder.init(rawValue:))
        let categoryOrder = try? container.decodeIfPresent(String.self, forKey: .categoryOrder)
        self.categoryOrder = categoryOrder.flatMap(CategoryOrder.init(rawValue:)) ?? defaults.categoryOrder
    }

    public var lowSpaceThresholdBytes: Int64 { Int64(lowSpaceThresholdGB) * 1_000_000_000 }
    public var largeFileThresholdBytes: Int64 { Int64(largeFileThresholdMB) * 1_000_000 }
}
