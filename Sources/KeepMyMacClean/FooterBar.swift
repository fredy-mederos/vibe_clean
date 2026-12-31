import Charts
import CleanerApplication
import CleanerDomain
import SwiftUI

// MARK: - Footer

struct FooterBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Group {
                switch model.phase {
                case .idle:
                    idle
                case .confirming:
                    confirming
                case .cleaning(let done, let total, let current):
                    cleaning(done: done, total: total, current: current)
                case .verifying:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Checking that everything is gone…")
                            .font(.caption)
                            .foregroundStyle(Palette.secondaryText)
                        Spacer()
                    }
                case .finished(let freed, let trashed, _, let errors):
                    finished(freed: freed, trashed: trashed, errors: errors)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .transition(.opacity)
            Divider()
            UpdateLine()
        }
        .background(Color.primary.opacity(0.035))
    }

    @ViewBuilder
    private var idle: some View {
        HStack(spacing: 10) {
            if model.selection.isEmpty {
                Text("Select what to clean")
                    .font(.callout)
                    .foregroundStyle(Palette.secondaryText)
                Spacer()
                Button("Select all safe") { model.selectAllSafe() }
                    .secondaryActionStyle()
                    .disabled(model.total(.safe) == 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(model.selection.count) selected")
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                    Text(ByteFormat.standard(model.selectedSize))
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                Spacer()
                Button("Clear") { model.selection.removeAll() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Palette.secondaryText)
                Button {
                    model.requestClean()
                } label: {
                    Label("Clean", systemImage: "sparkles")
                }
                .primaryActionStyle()
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var confirming: some View {
        let selected = model.selectedItems
        let toTrash = selected.filter(\.action.movesToTrash)
        let toDelete = selected.filter { !$0.action.movesToTrash }
        let deleteSize = toDelete.reduce(Int64(0)) { $0 + $1.size }
        let trashSize = toTrash.reduce(Int64(0)) { $0 + $1.size }
        let worktrees = toDelete.filter(\.action.removesWorktree)
        let reviewCount = selected.filter { $0.safety == .review }.count
        let sizes = model.panel.sizes(of: selected)
        let dataLoss = selected.filter { $0.costLevel == .dataLoss }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: toDelete.isEmpty ? "trash.fill" : "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(toDelete.isEmpty ? Color.blue : Color.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(headline(deleteCount: toDelete.count, deleteSize: deleteSize, trashCount: toTrash.count, trashSize: trashSize))
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if sizes.count > 1 {
                        Text(sizes.map { "\(ByteFormat.standard($0.bytes)) on \($0.disk.name)" }.joined(separator: " · "))
                            .font(.caption.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if toDelete.count > worktrees.count {
                        Text("Deleted permanently, not moved to the Trash. Build tools recreate them when needed.")
                            .font(.caption)
                            .foregroundStyle(Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !worktrees.isEmpty {
                        Text(worktrees.count == 1
                             ? "The worktree is removed with git worktree remove, which stops if it changed. Its branch stays."
                             : "Worktrees are removed with git worktree remove, which stops if one changed. Their branches stay.")
                            .font(.caption)
                            .foregroundStyle(Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !toTrash.isEmpty {
                        Text("Your files go to the Trash. Empty it afterwards to get the space back.")
                            .font(.caption)
                            .foregroundStyle(Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !dataLoss.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.octagon.fill")
                            Text(dataLossWarning(dataLoss))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Palette.red)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(cornerRadius: 8, fill: Color.red.opacity(0.1))
                    }
                    if reviewCount > 0 {
                        Label("\(reviewCount) marked Review", systemImage: "eye")
                            .font(.caption)
                            .foregroundStyle(Palette.orange)
                    }
                    if !model.runningBlockers.isEmpty {
                        Label("Quit \(model.runningBlockers.map(\.name).joined(separator: ", ")) first for best results", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(Palette.orange)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { model.cancelClean() }
                    .secondaryActionStyle()
                    .keyboardShortcut(.cancelAction)
                Button(toDelete.isEmpty ? "Move to Trash" : (dataLoss.isEmpty ? "Delete" : "Delete anyway"), role: .destructive) {
                    Task { await model.clean() }
                }
                .primaryActionStyle(tint: toDelete.isEmpty ? .blue : .red)
            }
        }
    }

    /// "2 can't be recovered: Unused Docker volumes, Emulator: Pixel 8."
    private func dataLossWarning(_ items: [CleanupItem]) -> String {
        let names = items.prefix(3).map(\.title).joined(separator: ", ")
        let more = items.count > 3 ? " and \(items.count - 3) more" : ""
        let subject = items.count == 1 ? "1 item loses data" : "\(items.count) items lose data"
        return "\(subject) that can't be recovered: \(names)\(more)."
    }

    private func headline(deleteCount: Int, deleteSize: Int64, trashCount: Int, trashSize: Int64) -> String {
        func items(_ count: Int) -> String { count == 1 ? "1 item" : "\(count) items" }
        func files(_ count: Int) -> String { count == 1 ? "1 file" : "\(count) files" }
        switch (deleteCount > 0, trashCount > 0) {
        case (true, true):
            return "Delete \(items(deleteCount)) (\(ByteFormat.standard(deleteSize))) and move \(files(trashCount)) (\(ByteFormat.standard(trashSize))) to the Trash?"
        case (false, true):
            return "Move \(files(trashCount)) to the Trash (\(ByteFormat.standard(trashSize)))?"
        default:
            return "Delete \(items(deleteCount)) and free about \(ByteFormat.standard(deleteSize))?"
        }
    }

    private func cleaning(done: Int, total: Int, current: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Cleaning \(current)…")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(1)
                Spacer()
                Text("\(done + 1) of \(total)")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .monospacedDigit()
            }
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .progressViewStyle(.linear)
        }
    }

    private func finished(freed: Int64, trashed: Int64, errors: [String]) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: errors.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title2)
                .foregroundStyle(errors.isEmpty ? Color.green : Color.orange)
                .symbolEffect(.bounce, value: freed)
            VStack(alignment: .leading, spacing: 3) {
                if freed > 0 {
                    Text("Freed about \(ByteFormat.standard(freed))")
                        .font(.system(size: 13, weight: .semibold))
                }
                if trashed > 0 {
                    Text(freed > 0
                         ? "\(ByteFormat.standard(trashed)) moved to the Trash. Empty it to get that space back."
                         : "Moved \(ByteFormat.standard(trashed)) to the Trash. Empty it to get the space back.")
                        .font(freed > 0 ? .caption : .system(size: 13, weight: .semibold))
                        .foregroundStyle(freed > 0 ? Palette.secondaryText : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if freed == 0, trashed == 0 {
                    Text("Nothing was cleaned")
                        .font(.system(size: 13, weight: .semibold))
                }
                ForEach(errors.prefix(3), id: \.self) { error in
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Palette.red)
                        .lineLimit(2)
                }
            }
            Spacer()
            Button("Done") { model.phase = .idle }
                .secondaryActionStyle()
                .keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - Version and updates

/// "Version 0.4.0" and Check for Updates, which turns into a green Update Available when GitHub has a newer
/// version (found at launch, once a day, or when clicked).
struct UpdateLine: View {
    private let updater = AppUpdater.shared
    /// Shows "Up to Date" or "Couldn't Check" for a few seconds after a check you asked for.
    @State private var showsResult = false

    var body: some View {
        HStack(spacing: 8) {
            Text("Version \(BuildInfo.version)")
                .foregroundStyle(Palette.secondaryText)
            Spacer()
            if let release = updater.available {
                Button("Update Available: \(release.version)") { updater.download(release) }
                    .foregroundStyle(Palette.green)
                    .help("Download \(BuildInfo.name) \(release.version) from GitHub")
            } else {
                Button(label, action: check)
                    .foregroundStyle(Palette.secondaryText)
                    .disabled(updater.isChecking)
                    .help(showsResult ? updater.failure ?? "This is the newest version" : "Ask GitHub for a newer version")
            }
        }
        .font(.caption)
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private var label: String {
        if updater.isChecking { return "Checking…" }
        if showsResult { return updater.failure == nil ? "Up to Date" : "Couldn't Check" }
        return "Check for Updates"
    }

    private func check() {
        Task {
            await updater.check()
            showsResult = true
            try? await Task.sleep(for: .seconds(3))
            showsResult = false
        }
    }
}
