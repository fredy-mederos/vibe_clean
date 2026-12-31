import CleanerApplication
import CleanerDomain
import Foundation

/// Measures in this process: what macOS lets this app read. Without Full Disk Access it doesn't open the folders at
/// all: opening a Photos library makes macOS ask for permission and wait for an answer, which would stall the scan.
public struct LocalFolderMeasurer: FolderMeasuring {
    /// Whether to measure without Full Disk Access too: for folders macOS doesn't guard, as in tests.
    let measuresWithoutAccess: Bool

    public init(measuresWithoutAccess: Bool = false) {
        self.measuresWithoutAccess = measuresWithoutAccess
    }

    public func measure(_ folders: [URL]) -> [FolderSize] {
        guard measuresWithoutAccess || FullDiskAccess.isGranted else {
            return folders.map { FolderSize(path: $0.path, bytes: 0, unreadableFolders: 0, closed: true) }
        }
        // Several folders at once: walking a folder mostly waits for the disk.
        let results = Results(count: folders.count)
        DispatchQueue.concurrentPerform(iterations: folders.count) { index in
            let folder = folders[index]
            let measured = DirectorySize.measure([folder], sharingOnce: true)
            let closed = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) == nil
            results.set(index, FolderSize(path: folder.path, bytes: closed ? 0 : measured.bytes, unreadableFolders: measured.unreadableFolders, closed: closed))
        }
        return results.all
    }

    /// The sizes, filled in from several threads.
    final class Results: @unchecked Sendable {
        private var sizes: [FolderSize?]
        private let lock = NSLock()

        init(count: Int) { sizes = Array(repeating: nil, count: count) }

        func set(_ index: Int, _ size: FolderSize) {
            lock.withLock { sizes[index] = size }
        }

        var all: [FolderSize] { lock.withLock { sizes.compactMap { $0 } } }
    }
}

/// Whether macOS gave this process Full Disk Access: it can read Safari's folder or the privacy database, which every
/// Mac has and which macOS refuses without it, never asking. So checking never shows a prompt. (The helper's sandbox
/// keeps it out of the privacy database even with the permission; Safari's folder it can read.)
public enum FullDiskAccess {
    public static var isGranted: Bool {
        // The real home: in the helper's sandbox the home folder is its container.
        guard let pointer = getpwuid(getuid())?.pointee.pw_dir else { return false }
        let home = String(cString: pointer)
        if (try? FileManager.default.contentsOfDirectory(atPath: home + "/Library/Safari")) != nil { return true }
        let file = open(home + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        guard file >= 0 else { return false }
        close(file)
        return true
    }
}

/// What the measuring helper prints: one JSON line with the sizes, then `end` so a half-written answer is never read.
public enum MeasureReport {
    public static let end = "end"

    public static func text(_ sizes: [FolderSize]) -> String {
        let data = (try? JSONEncoder().encode(sizes)) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self) + "\n" + end + "\n"
    }

    /// The sizes, or nil while the helper hasn't finished writing.
    public static func sizes(from text: String) -> [FolderSize]? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count >= 2, lines.last == Substring(end) else { return nil }
        return try? JSONDecoder().decode([FolderSize].self, from: Data(lines[lines.count - 2].utf8))
    }
}

/// Asks "Vibe Clean Measure", the helper inside the app, to measure. It's the one you give Full Disk Access, and its
/// sandbox lets it read but never write or delete. launchd starts it, so macOS checks the helper's own permission and
/// not Vibe Clean's (a process Vibe Clean started itself would be judged as Vibe Clean). Falls back to measuring here
/// when the helper isn't there or doesn't answer.
public struct HelperFolderMeasurer: FolderMeasuring {
    /// The helper's .app bundle.
    public let helper: URL
    public let fallback: any FolderMeasuring
    /// Long enough for a big Photos library on an external disk: 650 GB took over three minutes while something else
    /// read the disk. A helper that hangs is stopped and the folders are measured here instead; one that ends without
    /// answering isn't waited for.
    public var timeout: TimeInterval = 20 * 60

    public init(helper: URL, fallback: any FolderMeasuring = LocalFolderMeasurer()) {
        self.helper = helper
        self.fallback = fallback
    }

    public static let executableName = "VibeCleanMeasure"

    public func measure(_ folders: [URL]) -> [FolderSize] {
        let executable = helper.appendingPathComponent("Contents/MacOS/\(Self.executableName)")
        guard FileManager.default.isExecutableFile(atPath: executable.path),
              let sizes = run(executable, folders: folders), sizes.count == folders.count
        else { return fallback.measure(folders) }
        return sizes
    }

    func run(_ executable: URL, folders: [URL]) -> [FolderSize]? {
        let label = "com.fredymederos.KeepMyMacClean.MeasureHelper.\(UUID().uuidString)"
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(label, isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: work) }
        let output = work.appendingPathComponent("sizes.txt")
        let job = work.appendingPathComponent("job.plist")
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable.path] + folders.map(\.path),
            "RunAtLoad": true,
            "LaunchOnlyOnce": true,
            "StandardOutPath": output.path,
            "StandardErrorPath": "/dev/null",
            "ProcessType": "Background",
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
              (try? data.write(to: job)) != nil
        else { return nil }
        let domain = "gui/\(getuid())"
        guard let started = try? CommandRunner.run("/bin/launchctl", ["bootstrap", domain, job.path], timeout: 20), started.status == 0 else { return nil }
        defer { _ = try? CommandRunner.run("/bin/launchctl", ["bootout", "\(domain)/\(label)"], timeout: 20) }
        return Self.answer(in: output, timeout: timeout) {
            // launchd forgets the job as soon as it ends, well or not.
            (try? CommandRunner.run("/bin/launchctl", ["print", "\(domain)/\(label)"], timeout: 20))?.status == 0
        }
    }

    /// What the helper writes to `output`, waiting for it while it runs.
    static func answer(in output: URL, timeout: TimeInterval, pause: TimeInterval = 0.5, isRunning: () -> Bool) -> [FolderSize]? {
        func written() -> [FolderSize]? {
            (try? String(contentsOf: output, encoding: .utf8)).flatMap(MeasureReport.sizes)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let sizes = written() { return sizes }
            // It may have answered right before ending.
            guard isRunning() else { return written() }
            Thread.sleep(forTimeInterval: pause)
        }
        return nil
    }
}

/// Where Vibe Clean Measure runs from: a copy outside Vibe Clean, in its Application Support folder. macOS judges a
/// helper nested inside an app by the app around it, so the copy inside Vibe Clean never had its own permission
/// (tried, 2026-12-24); a copy on its own has, and keeps it across updates because the permission follows the
/// Developer ID signature, not the file.
public enum MeasureHelperInstall {
    public static let name = "Vibe Clean Measure.app"

    /// Copies the helper the app carries to `folder`, again when its build or program differs. Returns the copy, or nil when
    /// the app carries none.
    public static func ensure(bundled: URL, in folder: URL) -> URL? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: bundled.path) else { return nil }
        let copy = folder.appendingPathComponent(name)
        if build(of: copy) != nil, build(of: copy) == build(of: bundled), executable(of: copy) == executable(of: bundled) {
            return copy
        }
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fileManager.removeItem(at: copy)
        do {
            try fileManager.copyItem(at: bundled, to: copy)
            return copy
        } catch {
            return nil
        }
    }

    /// The program itself: a debug build can change it without a new build number.
    static func executable(of app: URL) -> Data? {
        try? Data(contentsOf: app.appendingPathComponent("Contents/MacOS/VibeCleanMeasure"))
    }

    static func build(of app: URL) -> String? {
        guard let info = FileInfo.plist(at: app.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return info["CFBundleVersion"] as? String
    }
}
