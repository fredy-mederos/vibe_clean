import AppKit
import CleanerApplication
import CleanerDomain
import Foundation
import os
import Testing
@testable import KeepMyMacClean

/// The app model with made-up disks: what it does when one comes or goes.
@MainActor
@Suite struct DiskChangesTests {
    final class Memory<Value: Sendable>: ValueStore {
        let value: Value
        init(_ value: Value) { self.value = value }
        func load() -> Value { value }
        func save(_ value: Value) {}
    }

    /// Disks a test connects and disconnects. Without news of it, only reading them again tells.
    final class FakeDisks: DiskListing {
        private let connected: OSAllocatedUnfairLock<[Disk]>
        let news = AsyncStream<Void>.makeStream()
        init(_ disks: [Disk]) { connected = OSAllocatedUnfairLock(initialState: disks) }
        func disks() -> [Disk] { connected.withLock { $0 } }
        func realLocation(of folder: URL) -> URL { folder }
        func changes() -> AsyncStream<Void> { news.stream }
        func set(_ disks: [Disk], tells: Bool) {
            connected.withLock { $0 = disks }
            if tells { news.continuation.yield() }
        }
    }

    struct Nothing: ProjectFinding, ItemCleaning, BlockerChecking {
        func projects(inLocations locations: [URL]) -> [URL] { [] }
        func suggestedLocations(home: URL) -> [URL] { [] }
        func clean(_ item: CleanupItem) -> CleanupOutcome { CleanupOutcome(item: item, error: nil) }
        func running(_ blockers: [Blocker]) -> [Blocker] { [] }
    }

    /// One item on each disk the scan is given. The first scan waits until the test lets it end.
    final class SlowScanner: CleanupScanner {
        let categoryID = "files", title = "Files", symbol = "doc"
        let started = OSAllocatedUnfairLock(initialState: 0), mayEnd = DispatchSemaphore(value: 0)
        func probes(in context: ScanContext) -> [ItemProbe] {
            let roots = [context.home] + context.externalDisks
            return [ItemProbe { [self] in
                if started.withLock({ $0 += 1; return $0 }) == 1 { mayEnd.wait() }
                return roots.map { root in
                    let file = root.appendingPathComponent("dev/build")
                    return CleanupItem(id: file.path, title: "build", size: 50_000_000, safety: .safe, action: .removePaths([file]))
                }
            }]
        }
    }

    let mac = DiskPanelTests.disk(Disk.startupID, "/"), usb = DiskPanelTests.disk("usb", "/Volumes/Work")

    func model(_ disks: FakeDisks, _ scanner: SlowScanner) -> AppModel {
        _ = NSApplication.shared
        return AppModel(dependencies: AppDependencies(
            engine: ScanEngine(scanners: [scanner], projectFinder: Nothing()),
            settings: Memory(AppSettings()), history: Memory(SpaceHistory()), lastScan: Memory<SavedScan?>(nil),
            disks: disks, cleaner: Nothing(), blockers: Nothing(), home: URL(fileURLWithPath: "/Users/me"),
            temporaryPaths: [], supportFolder: FileManager.default.temporaryDirectory
        ))
    }

    func eventually(_ holds: () -> Bool) async -> Bool {
        for _ in 0..<300 {
            if holds() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return holds()
    }

    /// `tells`: macOS says it at once, or the scan finds out when it ends.
    @Test(arguments: [true, false])
    func aDiskConnectedDuringAScanIsScannedAfterIt(tells: Bool) async {
        let disks = FakeDisks([mac]), scanner = SlowScanner()
        let model = model(disks, scanner)
        #expect(await eventually { scanner.started.withLock { $0 } == 1 })
        disks.set([mac, usb], tells: tells)
        if tells { #expect(await eventually { model.panel.isSeveral }) }
        scanner.mayEnd.signal()
        #expect(await eventually { model.allItems.count == 2 && !model.isScanning })
        #expect(scanner.started.withLock { $0 } == 2)
    }

    @Test func aDisconnectedDisksItemsLeaveTheList() async {
        let disks = FakeDisks([mac, usb]), scanner = SlowScanner()
        scanner.mayEnd.signal()
        let model = model(disks, scanner)
        #expect(await eventually { model.allItems.count == 2 && !model.isScanning })
        model.selectAllSafe()
        disks.set([mac], tells: true)
        #expect(await eventually { model.allItems.count == 1 && model.selection.count == 1 })
        #expect(!model.panel.isSeveral)
    }
}
