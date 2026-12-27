import Foundation
import Testing
@testable import CleanerApplication
@testable import CleanerDomain
@testable import CleanerInfrastructure

@Suite struct SimulatorTests {
    @Test func unavailableSimulatorsAreDeletedByID() throws {
        let home = try TestHome()
        try home.file("Library/Developer/CoreSimulator/Devices/BBB/data/x", bytes: 1_000_000)
        try home.file("Library/Developer/CoreSimulator/Devices/AAA/data/x", bytes: 1_000_000)
        let devices = [
            SimulatorDevice(udid: "BBB", name: "iPhone Air", isAvailable: false, runtimeIdentifier: "iOS-26-5"),
            SimulatorDevice(udid: "AAA", name: "iPhone 17e", isAvailable: false, runtimeIdentifier: "iOS-26-5"),
            SimulatorDevice(udid: "CCC", name: "iPhone 17", isAvailable: true, runtimeIdentifier: "iOS-27-0"),
        ]
        let context = ScanContext(home: home.url, projectLocations: [], runsSystemCommands: false)
        let item = try #require(XcodeScanner.unavailableSimulatorsItem(devices, context: context))
        // `simctl delete unavailable` skips simulators whose runtime was removed, so name each one.
        #expect(item.action == .command(executable: "/usr/bin/xcrun", arguments: ["simctl", "delete", "AAA", "BBB"]))
        #expect(item.detail == "2 simulators whose iOS version is no longer installed")
        #expect(item.size >= 2_000_000)
    }

    @Test func bigSimulatorDataIsErasedButNotWhileRunning() throws {
        let home = try TestHome()
        let data = try home.folder("Library/Developer/CoreSimulator/Devices/DDD/data")
        try home.file("Library/Developer/CoreSimulator/Devices/DDD/data/Containers/app.db", bytes: 2_000_000)
        let device = SimulatorDevice(
            udid: "DDD", name: "iPhone 17 Pro", isAvailable: true, runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-26-5",
            state: "Shutdown", dataPath: data, lastUsed: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let item = try #require(XcodeScanner.simulatorDataItem(device, minimumSize: 1_000_000))
        #expect(item.action == .command(executable: "/usr/bin/xcrun", arguments: ["simctl", "erase", "DDD"]))
        #expect(item.safety == .review)
        #expect(item.costLevel == .dataLoss)
        #expect(item.detail == "Apps and their data · iOS 26.5")

        var running = device
        running.state = "Booted"
        let runningItem = try #require(XcodeScanner.simulatorDataItem(running, minimumSize: 1_000_000))
        #expect(runningItem.isKept)
        #expect(runningItem.detail == "Running now · Apps and their data · iOS 26.5")
        var small = device
        small.dataPath = try home.folder("Library/Developer/CoreSimulator/Devices/EEE/data")
        #expect(XcodeScanner.simulatorDataItem(small, minimumSize: 1_000_000) == nil)
    }

    @Test func readsDeviceDataFromSimctl() throws {
        let json = """
            {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-2": [{"udid": "DDD", "name": "iPad Pro 13-inch (M5)",
              "isAvailable": true, "state": "Shutdown", "dataPath": "/Users/me/Library/Developer/CoreSimulator/Devices/DDD/data",
              "dataPathSize": 3430000000, "lastUsedAt": "2026-10-31T07:12:01Z"}]}}
            """
        let device = try #require(SimulatorDevices.parse(json: Data(json.utf8)).first)
        #expect(device.dataPath?.path == "/Users/me/Library/Developer/CoreSimulator/Devices/DDD/data")
        #expect(device.lastUsed == ISO8601DateFormatter().date(from: "2026-10-31T07:12:01Z"))
        #expect(device.state == "Shutdown")
        #expect(SimulatorDevice.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4") == "iOS 27.2")
    }

    func runtime(_ version: String = "27.2") -> SimulatorRuntime {
        SimulatorRuntime(
            identifier: "9C897C6B", runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2",
            platformIdentifier: "com.apple.platform.iphonesimulator", version: version, sizeBytes: 8_340_000_000, deletable: true
        )
    }

    @Test func runtimesAreKeptAndOnlyShown() {
        let devices = [
            SimulatorDevice(udid: "A", name: "iPhone 17", isAvailable: true, runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2"),
            SimulatorDevice(udid: "B", name: "iPad Air", isAvailable: true, runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2"),
        ]
        let kept = XcodeScanner.runtimeItem(runtime(), devices: devices, keeps: true)
        #expect(kept.action == .keep)
        #expect(kept.isKept)
        #expect(kept.size == 8_340_000_000)
        #expect(kept.title == "iOS 27.2 simulator runtime")
        #expect(kept.detail == "Kept · 2 simulators use it")
        #expect(kept.id == "xcode.runtime:9C897C6B")

        // Settings can offer them again, as before.
        let offered = XcodeScanner.runtimeItem(runtime(), devices: [], keeps: false)
        #expect(offered.action == .command(executable: "/usr/bin/xcrun", arguments: ["simctl", "runtime", "delete", "9C897C6B"]))
        #expect(offered.detail == "No simulators use it")
        #expect(offered.safety == .review)
    }

    @Test func keptItemsCountNowhere() {
        let kept = XcodeScanner.runtimeItem(runtime(), devices: [], keeps: true)
        let other = CleanupItem(id: "x", title: "x", size: 1_000_000, safety: .review, action: .removePaths([]))
        let category = CleanupCategory(id: "xcode", title: "Xcode", symbol: "hammer", items: [kept, other])
        #expect(category.totalSize == 1_000_000)
        #expect(category.size(of: .review) == 1_000_000)
        #expect(category.keptSize == 8_340_000_000)
        #expect(category.cleanableItems.map(\.id) == ["x"])
        #expect(Cleaner(home: URL(fileURLWithPath: "/tmp")).clean(kept).error != nil)
    }

    @Test func throwawaySimulatorsAreDeletedWhole() throws {
        let home = try TestHome()
        let data = try home.folder("Library/Developer/CoreSimulator/Devices/T1/data")
        try home.file("Library/Developer/CoreSimulator/Devices/T1/data/Containers/app.db", bytes: 2_000_000)
        try home.file("Library/Developer/CoreSimulator/Devices/T1/device.plist", bytes: 1_000)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let device = SimulatorDevice(
            udid: "T1", name: "Acme tmp iPhone 2", isAvailable: true, runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2",
            state: "Shutdown", dataPath: data, lastUsed: now.addingTimeInterval(-5 * 86_400)
        )
        let item = try #require(XcodeScanner.throwawaySimulatorItem(device, now: now))
        #expect(item.id == "xcode.simulator-throwaway:T1")
        #expect(item.title == "Acme tmp iPhone 2")
        #expect(item.action == .command(executable: "/usr/bin/xcrun", arguments: ["simctl", "delete", "T1"]))
        #expect(item.safety == .safe)
        #expect(item.size >= 2_001_000)
        #expect(item.lastUsed == device.lastUsed)
        #expect(item.detail == "Throwaway simulator · iOS 27.2")

        // Used in the last two days: a task may still need it.
        var recent = device
        recent.lastUsed = now.addingTimeInterval(-3600)
        #expect(XcodeScanner.throwawaySimulatorItem(recent, now: now)?.safety == .review)
        // Running ones can't be deleted, but they're listed as kept so their size has a name.
        var running = device
        running.state = "Booted"
        let runningItem = try #require(XcodeScanner.throwawaySimulatorItem(running, now: now))
        #expect(runningItem.id == "xcode.simulator-throwaway:T1")
        #expect(runningItem.isKept)
        #expect(runningItem.size >= 2_001_000)
        #expect(runningItem.detail == "Running now · Throwaway simulator · iOS 27.2")
        // Your own simulators are never deleted, only their data erased.
        var own = device
        own.name = "iPhone 17 Pro"
        #expect(XcodeScanner.throwawaySimulatorItem(own, now: now) == nil)
        #expect(XcodeScanner.simulatorDataItem(device, minimumSize: 1_000_000) == nil)
        #expect(XcodeScanner.simulatorDataItem(own, minimumSize: 1_000_000) != nil)
        var ownRunning = own
        ownRunning.state = "Booted"
        #expect(XcodeScanner.simulatorDataItem(ownRunning, minimumSize: 1_000_000)?.isKept == true)
        #expect(XcodeScanner.simulatorDataItem(ownRunning, minimumSize: 1_000_000_000) == nil)
    }

    @Test func recognizesThrowawayNames() {
        #expect(SimulatorDevice.isThrowaway(name: "Acme tmp iPhone 225430"))
        #expect(SimulatorDevice.isThrowaway(name: "Toolset tmp"))
        #expect(SimulatorDevice.isThrowaway(name: "My App tmp iPad"))
        #expect(!SimulatorDevice.isThrowaway(name: "iPhone 17"))
        #expect(!SimulatorDevice.isThrowaway(name: "tmp iPhone"))
        #expect(!SimulatorDevice.isThrowaway(name: "Acme tmpfs"))
    }

    @Test func nothingToDoWhenAllAreAvailable() {
        let devices = [SimulatorDevice(udid: "CCC", name: "iPhone 17", isAvailable: true, runtimeIdentifier: "iOS-27-0")]
        let context = ScanContext(home: URL(fileURLWithPath: "/tmp"), projectLocations: [], runsSystemCommands: false)
        #expect(XcodeScanner.unavailableSimulatorsItem(devices, context: context) == nil)
    }
}
