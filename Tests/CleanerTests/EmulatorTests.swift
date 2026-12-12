import Foundation
import Testing
@testable import CleanerApplication
@testable import CleanerDomain
@testable import CleanerInfrastructure

@Suite struct EmulatorTests {
    let now = Date()

    /// An emulator folder with a 2 MB disk image and its .ini next to it, last written `daysAgo` days ago.
    @discardableResult
    func avd(_ name: String, displayName: String, in home: TestHome, daysAgo: Double, running: Bool = false) throws -> URL {
        let folder = try home.folder(".android/avd/\(name).avd")
        try home.file(".android/avd/\(name).avd/config.ini", contents: "avd.ini.displayname=\(displayName)\nimage.sysdir.1=system-images/android-37/google_apis/arm64-v8a/\n")
        try home.file(".android/avd/\(name).avd/userdata-qemu.img", bytes: 2_000_000)
        try home.file(".android/avd/\(name).ini", contents: "path=\(folder.path)\n")
        if running { try home.file(".android/avd/\(name).avd/hardware-qemu.ini.lock", contents: "") }
        let date = now.addingTimeInterval(-daysAgo * 86_400)
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) + [folder] {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        return folder
    }

    func item(_ name: String, in home: TestHome) throws -> CleanupItem {
        let root = home.path(".android/avd")
        return try #require(AndroidScanner.emulatorItem(root.appendingPathComponent("\(name).avd"), avdRoot: root, now: now))
    }

    @Test func throwawayEmulatorIsSafeOnceItsTaskIsOver() throws {
        let home = try TestHome()
        try avd("Acme_tmp_phone", displayName: "Acme tmp phone", in: home, daysAgo: 5)
        let item = try item("Acme_tmp_phone", in: home)
        #expect(item.id == "android.avd:Acme_tmp_phone")
        #expect(item.title == "Acme tmp phone")
        #expect(item.safety == .safe)
        #expect(item.costLevel == nil)
        #expect(item.detail == "Throwaway emulator · system-images/android-37/google_apis/arm64-v8a/")
        #expect(item.size >= 2_000_000)
        #expect(abs(try #require(item.lastUsed).timeIntervalSince(now) + 5 * 86_400) < 5)
        guard case .removePaths(let urls) = item.action else { Issue.record("expected paths"); return }
        #expect(urls.map(\.lastPathComponent) == ["Acme_tmp_phone.avd", "Acme_tmp_phone.ini"])
    }

    @Test func throwawayEmulatorInUseIsOnlyForReview() throws {
        let home = try TestHome()
        try avd("Acme_tmp_recent", displayName: "Acme tmp recent", in: home, daysAgo: 0.1)
        try avd("Acme_tmp_running", displayName: "Acme tmp running", in: home, daysAgo: 5, running: true)
        let recent = try item("Acme_tmp_recent", in: home)
        #expect(recent.safety == .review)
        #expect(recent.costLevel == .loseOption)
        let running = try item("Acme_tmp_running", in: home)
        #expect(running.safety == .review)
        #expect(running.detail?.hasPrefix("Running · ") == true)
        #expect(running.blockers == [.androidEmulator])
    }

    @Test func yourOwnEmulatorIsReviewWithItsData() throws {
        let home = try TestHome()
        try avd("Pixel_9", displayName: "Pixel 9", in: home, daysAgo: 40)
        let item = try item("Pixel_9", in: home)
        #expect(item.title == "Emulator: Pixel 9")
        #expect(item.safety == .review)
        #expect(item.costLevel == .dataLoss)
        #expect(abs(try #require(item.lastUsed).timeIntervalSince(now) + 40 * 86_400) < 5)
    }

    @Test func throwawayNamesWorkWithUnderscores() {
        #expect(ThrowawayName.matches("Acme_tmp_phone"))
        #expect(ThrowawayName.matches("Toolset_tmp"))
        #expect(!ThrowawayName.matches("Pixel_9_Pro"))
        #expect(!ThrowawayName.matches("tmp_phone"))
    }
}
