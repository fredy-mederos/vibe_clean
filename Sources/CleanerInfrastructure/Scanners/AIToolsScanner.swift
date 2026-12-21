import CleanerApplication
import CleanerDomain
import Foundation

/// Conversations that AI coding tools save so you can resume them. Old ones and big recent ones are offered, for
/// review: they're your history, but the tools don't need them to work; the rest of the recent ones are listed and
/// kept. The Claude app's own data is listed and kept too. Their settings, memory and the apps' data are never
/// touched.
public struct AIToolsScanner: CleanupScanner {
    public let categoryID = "ai"
    public let title = "AI coding tools"
    public let symbol = "sparkles"

    /// Conversations not changed for this long are offered.
    let olderThan: TimeInterval
    /// Newer conversations at least this big are offered too, on their own line; the rest are only shown.
    let largeConversation: Int64

    public init(olderThan: TimeInterval = 30 * 86_400, largeConversation: Int64 = 50_000_000) {
        self.olderThan = olderThan
        self.largeConversation = largeConversation
    }

    public func probes(in context: ScanContext) -> [ItemProbe] {
        [
            .one { codexConversations(context) },
            .one { claudeCodeConversations(context) },
            ItemProbe { recentClaudeCodeConversations(context) },
            .one { recentCodexConversations(context) },
        ] + ClaudeAppData.parts.map { part in .one { part.item(context) } }
    }

    /// `~/.codex/sessions/<year>/<month>/<day>/rollout-….jsonl`, one file per conversation.
    func codexConversations(_ context: ScanContext, now: Date = Date()) -> CleanupItem? {
        let cutoff = now.addingTimeInterval(-olderThan)
        var files: [URL] = []
        var newest: Date?
        if let walker = FileManager.default.enumerator(
            at: context.path(".codex/sessions"), includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]
        ) {
            for case let file as URL in walker where file.pathExtension == "jsonl" {
                guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      values.isRegularFile == true, let modified = values.contentModificationDate, modified < cutoff
                else { continue }
                files.append(file)
                newest = max(newest ?? modified, modified)
            }
        }
        return item(
            id: "ai.codex.conversations", title: "Codex conversations", count: files.count, urls: files, newest: newest,
            days: olderThan, resume: "codex resume", revealURL: context.path(".codex/sessions")
        )
    }

    /// `~/.claude/projects/<project>/<session>.jsonl`, with the `<session>/` folder of its subagents and tool
    /// output. Claude Code removes these itself after `cleanupPeriodDays` (30 by default), so only older ones are
    /// offered. The project's `memory/` and anything else stays.
    func claudeCodeConversations(_ context: ScanContext, now: Date = Date()) -> CleanupItem? {
        let keptDays = (FileInfo.json(at: context.path(".claude/settings.json"))?["cleanupPeriodDays"] as? Int).map(Double.init) ?? 0
        let days = max(olderThan, keptDays * 86_400)
        let cutoff = now.addingTimeInterval(-days)
        var urls: [URL] = []
        var count = 0
        var newest: Date?
        for project in FileInfo.subdirectories(of: context.path(".claude/projects")) {
            for name in FileInfo.childNames(of: project) where name.hasSuffix(".jsonl") {
                let transcript = project.appendingPathComponent(name)
                guard let modified = FileInfo.modificationDate(transcript), modified < cutoff else { continue }
                urls.append(transcript)
                count += 1
                newest = max(newest ?? modified, modified)
                let folder = transcript.deletingPathExtension()
                if FileInfo.isDirectory(folder), folder.lastPathComponent != "memory" { urls.append(folder) }
            }
        }
        return item(
            id: "ai.claude.conversations", title: "Claude Code conversations", count: count, urls: urls, newest: newest,
            days: days, resume: "claude --resume", revealURL: context.path(".claude/projects")
        )
    }

    /// Claude Code's transcripts from the last `cleanupPeriodDays`: the big ones are offered on their own line, the
    /// rest are listed and kept, so you see all the space conversations take.
    func recentClaudeCodeConversations(_ context: ScanContext, now: Date = Date()) -> [CleanupItem] {
        let keptDays = (FileInfo.json(at: context.path(".claude/settings.json"))?["cleanupPeriodDays"] as? Int).map(Double.init) ?? 0
        let days = max(olderThan, keptDays * 86_400)
        let cutoff = now.addingTimeInterval(-days)
        var large: [(urls: [URL], size: Int64, modified: Date)] = []
        var rest: [URL] = []
        var restCount = 0
        var newestRest: Date?
        for project in FileInfo.subdirectories(of: context.path(".claude/projects")) {
            for name in FileInfo.childNames(of: project) where name.hasSuffix(".jsonl") {
                let transcript = project.appendingPathComponent(name)
                guard let modified = FileInfo.modificationDate(transcript), modified >= cutoff else { continue }
                var urls = [transcript]
                let folder = transcript.deletingPathExtension()
                if FileInfo.isDirectory(folder), folder.lastPathComponent != "memory" { urls.append(folder) }
                let size = DirectorySize.reclaimableSize(of: urls)
                if size >= largeConversation {
                    large.append((urls, size, modified))
                } else {
                    rest += urls
                    restCount += 1
                    newestRest = max(newestRest ?? modified, modified)
                }
            }
        }
        let age = "\(Int(days / 86_400)) days"
        var items: [CleanupItem] = []
        if !large.isEmpty {
            let size = large.reduce(0) { $0 + $1.size }
            items.append(CleanupItem(
                id: "ai.claude.conversations.large",
                title: "Large Claude Code conversations",
                detail: "\(ProjectFacts.count(large.count, "conversation")) over \(ByteFormat.short(largeConversation)) from the last \(age)",
                size: size,
                safety: .review,
                action: .removePaths(large.flatMap(\.urls)),
                reason: "Recent conversations that grew big, usually from pictures and long tool output. Claude Code keeps "
                    + "them for \(age) so you can pick them up again with claude --resume.",
                cost: "You can't resume or reread these conversations",
                costLevel: .dataLoss,
                afterCleaning: "New conversations are saved as before; settings and memory stay.",
                revealURL: context.path(".claude/projects"),
                lastUsed: large.map(\.modified).max(),
                dateKind: .modified
            ))
        }
        if restCount > 0 {
            items.append(CleanupItem(
                id: "ai.claude.conversations.recent",
                title: "Recent Claude Code conversations",
                detail: "Kept · \(ProjectFacts.count(restCount, "conversation")) from the last \(age)",
                size: DirectorySize.reclaimableSize(of: rest),
                safety: .review,
                action: .keep,
                reason: "Conversations Claude Code keeps for \(age) so you can pick them up again. It removes them itself after that.",
                afterCleaning: "Claude Code removes them after cleanupPeriodDays in ~/.claude/settings.json.",
                revealURL: context.path(".claude/projects"),
                lastUsed: newestRest,
                dateKind: .modified
            ))
        }
        return items
    }

    /// Codex's sessions from the last `olderThan`, listed and kept.
    func recentCodexConversations(_ context: ScanContext, now: Date = Date()) -> CleanupItem? {
        let cutoff = now.addingTimeInterval(-olderThan)
        var files: [URL] = []
        var newest: Date?
        if let walker = FileManager.default.enumerator(
            at: context.path(".codex/sessions"), includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]
        ) {
            for case let file as URL in walker where file.pathExtension == "jsonl" {
                guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      values.isRegularFile == true, let modified = values.contentModificationDate, modified >= cutoff
                else { continue }
                files.append(file)
                newest = max(newest ?? modified, modified)
            }
        }
        guard !files.isEmpty else { return nil }
        let age = "\(Int(olderThan / 86_400)) days"
        return CleanupItem(
            id: "ai.codex.conversations.recent",
            title: "Recent Codex conversations",
            detail: "Kept · \(ProjectFacts.count(files.count, "conversation")) from the last \(age)",
            size: DirectorySize.reclaimableSize(of: files),
            safety: .review,
            action: .keep,
            reason: "Conversations from the last \(age), kept so you can pick them up again with codex resume. "
                + "They're offered once they're older.",
            revealURL: context.path(".codex/sessions"),
            lastUsed: newest,
            dateKind: .modified
        )
    }

    private func item(
        id: String, title: String, count: Int, urls: [URL], newest: Date?, days: TimeInterval, resume: String, revealURL: URL
    ) -> CleanupItem? {
        let age = "\(Int(days / 86_400)) days"
        var item = CleanupItem.folders(
            id: id,
            title: title,
            detail: "\(ProjectFacts.count(count, "conversation")) older than \(age)",
            urls: urls,
            safety: .review,
            reason: "Conversations from more than \(age) ago, saved so you can pick them up again with \(resume). "
                + "The tool's settings and memory stay.",
            cost: "You can't resume or reread these conversations",
            costLevel: .dataLoss,
            afterCleaning: "New conversations are saved as before.",
            revealURL: revealURL,
            lastUsed: newest
        )
        item?.dateKind = .modified
        return item
    }
}

/// The Claude desktop app's own data: listed so you see it, and kept. The app manages and removes it from its
/// settings (Settings → Desktop app → Storage); nothing here deletes, moves or renames its folder.
struct ClaudeAppData: Sendable {
    let id: String
    let title: String
    let folders: [String]
    let reason: String

    static let root = "Library/Application Support/Claude"
    static let manage = "The Claude app manages it: Settings → Desktop app → Storage shows it and removes what's unused."

    static let parts: [ClaudeAppData] = [
        ClaudeAppData(id: "vm", title: "Claude app virtual machine", folders: ["vm_bundles"],
                      reason: "The Linux virtual machine the Claude app runs some tasks in."),
        ClaudeAppData(id: "scratch", title: "Claude app scratch workspaces", folders: ["scratch-workspaces"],
                      reason: "Folders the Claude app's sessions work in when they have no project folder."),
        ClaudeAppData(id: "code", title: "Claude Code versions in the Claude app",
                      folders: ["claude-code", "claude-code-vm", "claude-code-fixed"],
                      reason: "The copies of Claude Code the app downloaded to run its Code sessions."),
        ClaudeAppData(id: "caches", title: "Claude app caches",
                      folders: ["Cache.noindex", "Cache", "Code Cache", "GPUCache", "Service Worker"],
                      reason: "Web pages and scripts the app keeps to start faster."),
    ]

    func item(_ context: ScanContext) -> CleanupItem? {
        let base = context.path(Self.root)
        let urls = folders.map { base.appendingPathComponent($0) }.filter(FileInfo.exists)
        guard !urls.isEmpty else { return nil }
        let size = DirectorySize.reclaimableSize(of: urls)
        return CleanupItem(
            id: "ai.claude-app.\(id)",
            title: title,
            detail: "Kept · managed by the Claude app",
            size: size,
            safety: .review,
            action: .keep,
            reason: "\(reason) \(Self.manage)",
            afterCleaning: "Open Claude → Settings → Desktop app → Storage (or type /storage in a Code session).",
            revealURL: urls.count == 1 ? urls[0] : base,
            lastUsed: urls.compactMap(FileInfo.modificationDate).max(),
            dateKind: .modified
        )
    }
}
