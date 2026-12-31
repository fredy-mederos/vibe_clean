import CleanerDomain
import Foundation
import Testing
@testable import KeepMyMacClean

@Suite struct DiskPanelTests {
    static let gb: Int64 = 1_000_000_000

    static func disk(_ id: String, _ root: String, free: Int64 = 50, of total: Int64 = 100) -> Disk {
        Disk(id: id, name: id, root: URL(fileURLWithPath: root), space: DiskSpace(total: total * gb, available: free * gb))
    }

    let mac = disk(Disk.startupID, "/"), usb = disk("usb", "/Volumes/Work")

    func item(_ path: String, size: Int64) -> CleanupItem {
        CleanupItem(id: path, title: path, size: size, safety: .safe, action: .removePaths([URL(fileURLWithPath: path)]))
    }

    @Test func pickingADiskShowsOnlyItAndPickingItAgainShowsAll() {
        var panel = DiskPanel(connected: [mac, usb])
        #expect(panel.isSeveral && panel.shown.map(\.id) == [mac.id, "usb"])
        panel.toggle(usb)
        #expect(panel.shown.map(\.id) == ["usb"])
        panel.toggle(usb)
        #expect(panel.shown.count == 2)
    }

    @Test func disconnectingOrTurningOffThePickedDiskShowsTheRest() {
        var panel = DiskPanel(connected: [mac, usb])
        panel.toggle(usb)
        let left = panel.update([mac])
        #expect(left)
        #expect(panel.picked == nil && !panel.isSeveral)
        let cameBack = panel.update([mac, usb])
        let sameAgain = panel.update([mac, usb])
        #expect(cameBack && !sameAgain)
        panel.toggle(usb)
        panel.ignored = ["usb"]
        #expect(panel.picked == nil && panel.all.map(\.id) == [mac.id] && panel.connected.count == 2)
    }

    @Test func theSelectionIsAddedUpForEachDisk() {
        let panel = DiskPanel(connected: [mac, usb])
        let items = [item("/Users/me/a", size: 1), item("/Volumes/Work/b/c", size: 2), item("/Volumes/Work/b/d", size: 4)]
        #expect(panel.sizes(of: items).map(\.bytes) == [1, 6])
        #expect(panel.sizes(of: [items[1]]).map(\.disk.id) == ["usb"])
        #expect(panel.externalDiskToName(for: items[0]) == nil)
        #expect(panel.externalDiskToName(for: items[1])?.id == "usb")
    }

    @Test func aSmallExternalDiskIsNotAlwaysLow() {
        let threshold = 20 * Self.gb
        #expect(DiskPanel.status(of: Self.disk(Disk.startupID, "/", free: 15), threshold: threshold) == .low)
        #expect(DiskPanel.status(of: Self.disk("stick", "/Volumes/Stick", free: 15, of: 32), threshold: threshold) == .good)
        #expect(DiskPanel.status(of: Self.disk("stick", "/Volumes/Stick", free: 2, of: 32), threshold: threshold) == .low)
    }
}
