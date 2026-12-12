import Charts
import CleanerApplication
import CleanerDomain
import SwiftUI

/// The ⓘ popover: why an item is listed, what cleaning it costs, and what happens afterwards.
struct ItemInfoView: View {
    @Environment(AppModel.self) private var model
    let item: CleanupItem

    var body: some View {
        let suggestion = item.safety == .personal ? model.suggestion(for: item) : nil
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(ByteFormat.standard(item.size))
                    .font(.system(.callout, design: .rounded).weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondaryText)
            }

            if let project = item.project {
                let blurb = model.projectBlurb(for: item)
                section("About this project", symbol: "folder") {
                    if let blurb {
                        Text(blurb.text)
                    }
                    Text([project.stack, project.activity(now: Date())].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                    if let subject = project.lastCommitSubject, project.description != nil || blurb?.isGenerated == true {
                        Text("Latest commit: \(subject)")
                            .font(.caption)
                            .foregroundStyle(Palette.secondaryText)
                    }
                    if blurb?.isGenerated == true {
                        Label("Summarized on this Mac by Apple Intelligence", systemImage: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(Palette.purple)
                    }
                }
            }

            if let text = suggestion?.text ?? item.reason {
                section(item.safety == .personal ? "Suggestion" : "Why it's listed", symbol: item.safety == .personal ? "lightbulb" : "questionmark.circle") {
                    Text(text)
                    if suggestion?.isGenerated == true {
                        Label("Written on this Mac by Apple Intelligence", systemImage: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(Palette.purple)
                    }
                }
            }

            if let cost = item.cost {
                section("What it costs", symbol: item.costLevel?.symbol ?? "checkmark.circle") {
                    if let level = item.costLevel {
                        Tag(text: level.label, color: level.textColor)
                    }
                    Text(cost)
                        .foregroundStyle(item.costLevel == .dataLoss ? Palette.red : Color.primary)
                }
            }

            ActionTargets(item: item)

            if let after = item.afterCleaning {
                section("After cleaning", symbol: "arrow.triangle.2.circlepath") {
                    Text(after)
                }
            }

            if !item.blockers.isEmpty {
                Label("Quit \(item.blockers.map(\.name).joined(separator: " and ")) before cleaning for best results.", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }

            if item.revealURL != nil {
                Button("Reveal in Finder") { model.reveal(item) }
                    .buttonStyle(.link)
                    .font(.callout)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    private func section(_ title: String, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.secondaryText)
                .textCase(.uppercase)
            content()
        }
    }
}

/// Exactly what cleaning touches: the folders deleted, the files moved to the Trash, or the command run.
struct ActionTargets: View {
    @Environment(AppModel.self) private var model
    let item: CleanupItem
    @State private var showsAll = false

    /// Shown before "Show all".
    private let previewCount = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.secondaryText)
                .textCase(.uppercase)
            switch item.action {
            case .removePaths(let urls), .moveToTrash(let urls):
                if item.checkedWithGit {
                    Label(urls.count == 1 ? "Ignored by git, nothing tracked inside" : "All ignored by git, nothing tracked inside",
                          systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(Palette.green)
                }
                paths(urls)
                if !item.skipped.isEmpty {
                    skippedList
                }
            case .removeWorktree(_, let worktree, _):
                if let info = item.worktree, info.isMerged, let base = info.base {
                    Label("Merged into \(base), nothing uncommitted", systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(Palette.green)
                } else if let keeper = item.worktree?.commitsKeptOn {
                    Label("Nothing uncommitted, its commits stay on \(keeper)", systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(Palette.green)
                }
                paths([worktree])
                Text("With git worktree remove, which stops if anything in it changed. The branch stays.")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            case .command(let executable, let arguments):
                Text(([URL(fileURLWithPath: executable).lastPathComponent] + arguments).joined(separator: " "))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            case .keep:
                Text("Nothing. It's listed so you can see the space it takes.")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
        }
    }

    private var title: String {
        switch item.action {
        case .removePaths(let urls): urls.count == 1 ? "Deletes this folder" : "Deletes these \(urls.count) folders"
        case .moveToTrash: "Moves to the Trash"
        case .removeWorktree: "Removes this worktree"
        case .command: "Runs"
        case .keep: "Kept"
        }
    }

    private var symbol: String {
        switch item.action {
        case .removePaths, .removeWorktree: "trash"
        case .moveToTrash: "arrow.up.trash"
        case .command: "terminal"
        case .keep: "lock"
        }
    }

    @ViewBuilder
    private func paths(_ urls: [URL]) -> some View {
        let sorted = urls.sorted { display($0) < display($1) }
        let visible = showsAll ? sorted : Array(sorted.prefix(previewCount))
        let list = VStack(alignment: .leading, spacing: 2) {
            ForEach(visible, id: \.self) { url in
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Text(display(url))
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Reveal \(model.displayPath(url)) in Finder")
            }
        }
        if showsAll, sorted.count > 12 {
            // Explicit height: inside a self-sizing popover a ScrollView has no natural height.
            ScrollView { list }.frame(height: 200)
        } else {
            list
        }
        if sorted.count > previewCount {
            Button(showsAll ? "Show fewer" : "Show all \(sorted.count)") {
                showsAll.toggle()
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }

    /// Folders a rule matched but git didn't confirm, so they're kept.
    private var skippedList: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(item.skipped.count == 1 ? "Kept 1 folder" : "Kept \(item.skipped.count) folders", systemImage: "hand.raised")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.secondaryText)
                .padding(.top, 6)
            ForEach(item.skipped, id: \.self) { folder in
                HStack(spacing: 6) {
                    Text(display(folder.url))
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(folder.reason)
                        .font(.caption)
                        .foregroundStyle(Palette.orange)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
        }
    }

    /// Inside a project or worktree, paths are relative to it ("app/build"); otherwise "~/…".
    private func display(_ url: URL) -> String {
        if item.project != nil || item.worktree != nil, let base = item.revealURL?.standardizedFileURL.path {
            let path = url.standardizedFileURL.path
            if path.hasPrefix(base + "/") { return String(path.dropFirst(base.count + 1)) + "/" }
        }
        return model.displayPath(url)
    }
}
