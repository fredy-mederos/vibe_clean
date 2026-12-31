import Charts
import CleanerApplication
import CleanerDomain
import SwiftUI

// MARK: - Categories

struct CategoryCard: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory
    @State private var isHovering = false

    private var isExpanded: Bool { model.expanded.contains(category.id) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                CheckBox(state: model.selectionState(of: category)) { model.toggle(category) }
                    // Nothing in a category of kept items can be selected: the box keeps its place, unseen.
                    .opacity(category.cleanableItems.isEmpty ? 0 : 1)
                    .disabled(category.cleanableItems.isEmpty)
                SymbolTile(symbol: category.symbol, tint: category.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(category.title)
                        .font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 6) {
                        Text(category.items.count == 1 ? "1 item" : "\(category.items.count) items")
                        if category.keptSize > 0 {
                            Label("\(ByteFormat.short(category.keptSize)) kept", systemImage: "lock.fill")
                                .labelStyle(CompactLabelStyle())
                                .help("Shown for their size, never cleaned")
                        }
                        if let growth = model.growth(ofCategory: category.id) {
                            Label("+\(ByteFormat.short(growth.bytes)) since \(growth.since.formatted(.dateTime.weekday(.abbreviated)))", systemImage: "arrow.up.right")
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(Palette.orange)
                                .help("Grew by \(ByteFormat.standard(growth.bytes)) since \(growth.since.formatted(date: .abbreviated, time: .omitted))")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 6)
                // A category with only kept items shows what they take, dimmed: nothing in it is cleaned.
                let onlyKept = category.cleanableItems.isEmpty
                let showsKept = category.totalSize == 0 && (category.keptSize > 0 || onlyKept)
                let unmeasured = category.items.contains(where: \.isUnreadable)
                let shown = showsKept ? category.keptSize : category.totalSize
                Text(onlyKept && unmeasured ? (shown > 0 ? "≥ " + ByteFormat.standard(shown) : "?") : ByteFormat.standard(shown))
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(showsKept ? Palette.secondaryText : Color.primary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.snappy(duration: 0.22)) { model.toggleExpanded(category) }
            }

            if isExpanded {
                Divider()
                    .padding(.leading, 46)
                    .padding(.trailing, 10)
                if category.items.count > 1 {
                    OrderBar(category: category)
                }
                InactiveRow(category: category)
                PrivateFoldersRow(category: category)
                VStack(spacing: 0) {
                    // Worktrees of more than one repository are listed by repository, to clean one project's at once.
                    if let groups = category.worktreeGroups(order: model.order(of: category)), groups.count > 1 {
                        ForEach(groups) { group in
                            WorktreeGroupView(group: group)
                        }
                    } else {
                        ForEach(model.orderedItems(of: category)) { item in
                            ItemRow(item: item)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .card(fill: isHovering && !isExpanded ? Palette.cardHover : Palette.card)
        .onHover { isHovering = $0 }
    }
}

/// Under Photos, Mail and apps' data, or Other data, when macOS kept some of it private: how to let Vibe Clean
/// Measure read it.
struct PrivateFoldersRow: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory

    var body: some View {
        // Other data's folders that only macOS reads stay closed with the permission too: no use asking for it.
        if category.items.contains(where: { $0.coverage != nil && (!$0.id.hasPrefix("other.") || $0.id == "other.unreadable") }) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(Palette.secondaryText)
                Text(model.measureHelper == nil
                    ? "macOS keeps part of this private. System Settings → General → Storage shows what it takes."
                    : "macOS keeps part of this private. Give Vibe Clean Measure Full Disk Access to see it all: it can only read, never change or delete.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button(model.measureHelper == nil ? "Storage…" : "Allow…") { model.openPrivateFolderAccess() }
                    .controlSize(.small)
            }
            .font(.caption)
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.leading, 34)
        }
    }
}

/// Oldest · Newest · Largest: how the category's list is ordered, remembered for each category.
struct OrderBar: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory

    var body: some View {
        HStack(spacing: 6) {
            Text("Sort")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
            Picker("Sort", selection: Binding(
                get: { model.order(of: category) },
                set: { order in withAnimation(.snappy(duration: 0.2)) { model.setOrder(order, of: category) } }
            )) {
                ForEach(ItemOrder.allCases, id: \.self) { order in
                    Text(order.label).tag(order)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            Spacer()
        }
        .padding(.leading, 40)
        .padding(.trailing, 8)
        .padding(.top, 6)
    }
}

/// When something was last used, short and colored by whether it can go: orange while it may still be in use (two
/// days), green once it's a month old. Kept things are never green: nothing in them is cleaned.
struct AgeBadge: View {
    let date: Date?
    var kind: DateKind = .used
    var isKept = false

    var body: some View {
        if let date {
            Text(Self.text(for: date))
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(color(for: date))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(color(for: date).opacity(0.13)))
                .fixedSize()
                .help("\(kind.label.capitalized) \(date.formatted(date: .abbreviated, time: .shortened))")
        }
    }

    /// "today", "3 days", "2 wk", "5 mo", "2 yr".
    static func text(for date: Date, now: Date = Date()) -> String {
        let days = Int(now.timeIntervalSince(date) / 86_400)
        switch days {
        case ..<1: return "today"
        case 1: return "1 day"
        case ..<14: return "\(days) days"
        case ..<60: return "\(days / 7) wk"
        case ..<730: return "\(days / 30) mo"
        default: return "\(days / 365) yr"
        }
    }

    private func color(for date: Date) -> Color {
        switch AgeBand(lastUsed: date, now: Date()) {
        case .recent: Palette.orange
        case .middling: Palette.secondaryText
        case .old: isKept ? Palette.secondaryText : Palette.green
        }
    }
}

/// The size, easy to read: what cleaning frees, and under it what the whole thing takes when that's more.
struct SizeColumn: View {
    let size: Int64
    var whole: Int64?
    var isKept = false
    /// How much of it could be measured: "?" when nothing, "≥" when only part.
    var coverage: Coverage?

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(coverage == .unreadable ? "?" : (coverage == .partial ? "≥ " : "") + ByteFormat.standard(size))
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isKept ? Palette.secondaryText : Color.primary)
            if let whole, whole > size {
                Text("of \(ByteFormat.short(whole))")
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondaryText)
            }
        }
        .frame(minWidth: 58, alignment: .trailing)
    }
}

/// "5 not used in 3+ months · 6.2 GB  Select" for projects and DerivedData you haven't touched.
struct InactiveRow: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory

    var body: some View {
        let inactive = model.inactiveItems(in: category)
        if !inactive.isEmpty {
            let size = inactive.reduce(Int64(0)) { $0 + $1.size }
            let months = model.settings.inactiveAfterMonths
            Button {
                model.selectInactive(in: category)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "moon.zzz.fill")
                        .foregroundStyle(.indigo)
                    Text("\(inactive.count) not used in \(months)+ month\(months == 1 ? "" : "s")")
                        .foregroundStyle(.primary)
                    Text(ByteFormat.standard(size))
                        .foregroundStyle(Palette.secondaryText)
                    Spacer()
                    Text("Select")
                        .fontWeight(.medium)
                        .foregroundStyle(Palette.blue)
                }
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .card(cornerRadius: 7, fill: Color.indigo.opacity(0.08))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 40)
            .padding(.trailing, 8)
            .padding(.top, 6)
        }
    }
}

/// One repository's worktrees under Git worktrees: a row that selects them all, then the worktrees, longest unused
/// first. Tapping the row folds them away.
struct WorktreeGroupView: View {
    @Environment(AppModel.self) private var model
    let group: WorktreeGroup
    @State private var isHovering = false

    private var isExpanded: Bool { !model.collapsedGroups.contains(group.id) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                CheckBox(state: model.selectionState(of: group.items)) { model.toggle(group.items) }
                    .help("Select all \(group.repositoryName) worktrees")
                Image(systemName: "folder.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.repositoryName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                AgeBadge(date: group.lastUsed, isKept: group.items.allSatisfy(\.isKept))
                SizeColumn(size: group.diskSize)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.05 : 0))
            }
            .padding(.leading, 32)
            .padding(.trailing, 4)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .onTapGesture {
                withAnimation(.snappy(duration: 0.2)) { model.toggleCollapsed(group) }
            }

            if isExpanded {
                ForEach(group.items) { item in
                    ItemRow(item: item, indent: 52, showsRepository: false)
                }
            }
        }
    }

    /// "3 worktrees · 2.1 GB can be freed".
    private var subtitle: String {
        var parts = [group.items.count == 1 ? "1 worktree" : "\(group.items.count) worktrees"]
        if group.size == 0 {
            parts.append("nothing to clean")
        } else if group.size < group.diskSize {
            parts.append("\(ByteFormat.short(group.size)) can be freed")
        }
        return parts.joined(separator: " · ")
    }
}

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: CleanupItem
    /// How far the row is from the card's edge: further in under a repository's worktrees.
    var indent: CGFloat = 32
    /// Whether the worktree line names the repository; not under a row that already does.
    var showsRepository = true
    @State private var isHovering = false
    @State private var showsInfo = false

    private var isSelected: Bool { model.selection.contains(item.id) && model.canSelect(item) }
    /// From the last scan, not measured again yet.
    private var isStale: Bool { model.staleIDs.contains(item.id) }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if item.isKept {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: 16, height: 16)
                    .help("Kept: shown for its size, never cleaned")
            } else {
                CheckBox(state: isSelected ? .on : .off) { model.toggle(item) }
                    .disabled(!model.canSelect(item))
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(item.title)
                        .font(.system(size: 12.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    ExternalDiskMark(item: item)
                }
                if let worktree = item.worktree {
                    LandingLine(worktree: worktree, offersOnlyBuildFolders: !item.action.paths.isEmpty && !worktree.isLeftover)
                        .help(item.detail ?? "")
                } else if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                costLine
                suggestionLine
                projectLine
                worktreeLine
            }
            Spacer(minLength: 6)
            AgeBadge(date: item.lastUsed, kind: item.dateKind, isKept: item.isKept)
            VStack(alignment: .trailing, spacing: 3) {
                SizeColumn(size: item.size, whole: item.footprint, isKept: item.isKept, coverage: item.coverage)
                    .help(item.isUnreadable ? "macOS doesn't let Vibe Clean read it. System Settings → General → Storage shows its size." : "")
                if item.isKept {
                    Tag(text: "Kept", color: Palette.secondaryText)
                } else {
                    switch item.safety {
                    case .review: Tag(text: "Review", color: Palette.orange)
                    case .personal: Tag(text: "To Trash", color: Palette.blue)
                    case .safe: EmptyView()
                    }
                }
            }
            infoButton
        }
        .opacity(isStale ? 0.5 : 1)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(isHovering ? 0.05 : 0))
        }
        .padding(.leading, indent)
        .padding(.trailing, 4)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture { model.toggle(item) }
        .onAppear { model.requestSuggestion(for: item) }
        .contextMenu {
            Button("About this item") { showsInfo = true }
            Button("Reveal in Finder") { model.reveal(item) }
                .disabled(item.revealURL == nil)
        }
    }

    /// On Review rows: what cleaning costs, colored by how serious it is.
    @ViewBuilder
    private var costLine: some View {
        if item.safety == .review, let cost = item.cost, let level = item.costLevel {
            Label {
                Text(cost)
            } icon: {
                Image(systemName: level.symbol)
            }
            .font(.caption)
            .foregroundStyle(level.textColor)
            .lineLimit(1)
            .truncationMode(.tail)
            .labelStyle(CompactLabelStyle())
        }
    }

    /// On your own files: the suggestion, written on-device when Smarter suggestions is on.
    @ViewBuilder
    private var suggestionLine: some View {
        if item.safety == .personal, let suggestion = model.suggestion(for: item) {
            Label {
                Text(suggestion.text)
            } icon: {
                Image(systemName: suggestion.isGenerated ? "sparkles" : "lightbulb")
            }
            .font(.caption)
            .foregroundStyle(suggestion.isGenerated ? Palette.purple : Palette.secondaryText)
            .lineLimit(1)
            .truncationMode(.tail)
            .labelStyle(CompactLabelStyle())
        }
    }

    /// On project rows: what the project is.
    @ViewBuilder
    private var projectLine: some View {
        if let blurb = model.projectBlurb(for: item) {
            Label {
                Text(blurb.text)
            } icon: {
                Image(systemName: blurb.isGenerated ? "sparkles" : "text.alignleft")
            }
            .font(.caption)
            .foregroundStyle(blurb.isGenerated ? Palette.purple : Palette.secondaryText)
            .lineLimit(1)
            .truncationMode(.tail)
            .labelStyle(CompactLabelStyle())
        }
    }

    /// On worktree rows: the repository, the branch unless it's the title, and the app that made it.
    @ViewBuilder
    private var worktreeLine: some View {
        if let worktree = item.worktree {
            // A leftover folder has no branch or commit to name.
            let at = worktree.isLeftover ? nil : worktree.branch ?? "detached at \(worktree.head.prefix(7))"
            let parts = [showsRepository ? worktree.repositoryName : nil, at == item.title ? nil : at, worktree.tool].compactMap { $0 }
            Label {
                Text(parts.joined(separator: " · "))
            } icon: {
                Image(systemName: "arrow.triangle.branch")
            }
            .font(.caption)
            .foregroundStyle(Palette.secondaryText)
            .lineLimit(1)
            .truncationMode(.tail)
            .labelStyle(CompactLabelStyle())
        }
    }

    @ViewBuilder
    private var infoButton: some View {
        if item.reason != nil || item.cost != nil || item.afterCleaning != nil {
            Button {
                showsInfo.toggle()
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(isHovering || showsInfo ? Palette.secondaryText : Palette.secondaryText.opacity(0.6))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("What cleaning this costs")
            .accessibilityLabel("About \(item.title)")
            .popover(isPresented: $showsInfo, arrowEdge: .leading) {
                ItemInfoView(item: item)
                    .environment(model)
            }
        }
    }

    /// The detail line. When it was used is in the badge.
    private var subtitle: String? {
        guard let detail = item.detail, !detail.isEmpty else { return nil }
        return detail
    }
}

/// On worktree rows: a green check when everything in it is in the main branch, a warning when something isn't, and
/// the little there is to add.
struct LandingLine: View {
    let worktree: WorktreeInfo
    /// The worktree stays, and only its build folders are cleaned.
    let offersOnlyBuildFolders: Bool

    var body: some View {
        HStack(spacing: 5) {
            Label(worktree.landingLabel, systemImage: symbol)
                .labelStyle(CompactLabelStyle())
                .fontWeight(.semibold)
                .foregroundStyle(color)
                .layoutPriority(1)
            if let note {
                Text(note)
                    .foregroundStyle(Palette.secondaryText)
                    .truncationMode(.tail)
            }
        }
        .font(.caption)
        .lineLimit(1)
    }

    private var note: String? {
        let parts = [worktree.landingNote, offersOnlyBuildFolders ? "build only" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var symbol: String {
        switch worktree.landing {
        case .landed: "checkmark.circle.fill"
        case .pending: "exclamationmark.triangle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    private var color: Color {
        switch worktree.landing {
        case .landed: Palette.green
        case .pending: Palette.orange
        case .unknown: Palette.secondaryText
        }
    }
}

/// Icon and text close together, icon sized to the text.
struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}
