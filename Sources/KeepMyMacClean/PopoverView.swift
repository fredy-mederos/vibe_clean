import Charts
import CleanerApplication
import CleanerDomain
import SwiftUI

struct PopoverView: View {
    @Environment(AppModel.self) private var model
    @State private var listHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0

    /// The list grows with its content up to this height, then scrolls.
    #if DEBUG
    /// `-SnapshotFullList YES` shows the whole list, for pictures of it.
    private let maxListHeight: CGFloat = UserDefaults.standard.bool(forKey: "SnapshotFullList") ? 20_000 : 430
    #else
    private let maxListHeight: CGFloat = 430
    #endif

    var body: some View {
        VStack(spacing: 0) {
            HeaderView()
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)
            DigestCard()
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            FilterChips()
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            content
            FooterBar()
        }
        .frame(width: 440)
        .background(Palette.popoverBackground)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        .background(MenuWindowHeight(height: contentHeight))
        // If the window is ever taller than the content, keep the content at the top.
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.snappy(duration: 0.2), value: model.phase)
    }

    @ViewBuilder
    private var content: some View {
        let categories = model.visibleCategories
        if categories.isEmpty {
            EmptyState()
                .frame(maxWidth: .infinity, minHeight: 150)
        } else {
            ScrollView {
                VStack(spacing: 6) {
                    CategoryOrderBar()
                    ForEach(categories) { category in
                        CategoryCard(category: category)
                    }
                    if model.filter == nil, !model.isScanning {
                        ForEach(model.panel.shown) { disk in
                            DiskBreakdownCard(breakdown: model.panel.breakdown(of: disk, categories: model.categories), disk: disk)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(max(listHeight, 44), maxListHeight))
            .disabled(model.phase != .idle)
        }
    }
}

/// Largest · By kind: how the list of categories is ordered.
struct CategoryOrderBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            Spacer()
            Text("Sort")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
            Picker("Sort", selection: Binding(
                get: { model.settings.categoryOrder },
                set: { order in withAnimation(.snappy(duration: 0.25)) { model.setCategoryOrder(order) } }
            )) {
                ForEach(CategoryOrder.allCases, id: \.self) { order in
                    Text(order.label).tag(order)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help("Largest puts what frees the most first; the categories you can't clean come after, biggest first too.")
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - Header

struct HeaderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if model.panel.isSeveral { severalDisks } else { oneDisk }
    }

    /// A ring for each disk, then the scan's state and the buttons.
    private var severalDisks: some View {
        VStack(alignment: .leading, spacing: 8) {
            DiskRings()
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(statusLine)
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                    TrendLine()
                }
                Spacer(minLength: 0)
                buttons
                    .offset(x: 6)
            }
        }
    }

    private var oneDisk: some View {
        HStack(alignment: .top, spacing: 14) {
            UsageRing(fraction: model.disk?.usedFraction ?? 0, tint: model.spaceStatus.tint)
                .frame(width: 56, height: 56)

            // The buttons sit beside the big number only, so the lines below get the full width.
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(model.menuBarText)
                            .font(.system(size: 26, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(model.isLowOnSpace ? Palette.red : Color.primary)
                            .contentTransition(.numericText())
                        Text("free")
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundStyle(Palette.secondaryText)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    buttons
                        .offset(x: 6)
                }
                Text(statusLine)
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                TrendLine()
                    .padding(.top, 2)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            if model.isScanning {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 26, height: 26)
                    .help("Scanning…")
            } else {
                IconButton(symbol: "arrow.clockwise", help: "Scan again") {
                    Task { await model.rescan() }
                }
            }
            IconButton(symbol: "gearshape", help: "Settings") {
                NSApp.activate()
                openSettings()
            }
            IconButton(symbol: "power", help: "Quit \(BuildInfo.name)") {
                NSApp.terminate(nil)
            }
        }
    }

    private var statusLine: String {
        var parts: [String] = []
        if !model.panel.isSeveral, let disk = model.disk { parts.append("of \(ByteFormat.short(disk.total))") }
        if model.isScanning {
            if let status = model.scanStatus, model.categories.isEmpty {
                parts.append(status.lowercased())
            } else {
                parts.append(model.pendingMeasurements > 0 ? "measuring \(model.pendingMeasurements) more…" : "scanning…")
            }
            if !model.staleIDs.isEmpty, let lastScan = model.lastScan {
                parts.append("dimmed rows are from \(lastScan.formatted(.relative(presentation: .named)))")
            }
        } else if let lastScan = model.lastScan {
            parts.append("scanned \(lastScan.formatted(.relative(presentation: .named)))")
        }
        return parts.joined(separator: " · ")
    }
}

struct UsageRing: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 6)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -2) {
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("used")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(Palette.secondaryText)
            }
        }
        .animation(.easeOut(duration: 0.4), value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Int(fraction * 100)) percent used")
    }
}

/// "−2.1 GB/day · full in ~14 days" with a 7-day sparkline.
struct TrendLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let trend = model.trend {
            let tint = tint(trend)
            HStack(spacing: 6) {
                Image(systemName: symbol(trend))
                    .foregroundStyle(tint ?? Palette.secondaryText)
                Text(text(trend))
                    .foregroundStyle(tint ?? Palette.secondaryText)
                    .lineLimit(1)
                    .layoutPriority(1)
                if model.recentSamples.count >= 2 {
                    Sparkline(samples: model.recentSamples, tint: tint ?? .accentColor)
                        .frame(width: 54, height: 14)
                }
            }
            .font(.caption)
        } else {
            Label("Trend shows up after a day", systemImage: "chart.line.flattrend.xyaxis")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
        }
    }

    private func text(_ trend: SpaceTrend) -> String {
        let rate = ByteFormat.short(Int64(abs(trend.bytesPerDay)))
        if trend.bytesPerDay >= SpaceHistory.meaningfulRate {
            if let days = trend.daysUntilFull, days < 60 {
                return "−\(rate)/day · full in ~\(max(Int(days), 1)) days"
            }
            return "Losing about \(rate) a day"
        }
        if trend.bytesPerDay <= -SpaceHistory.meaningfulRate {
            return "Gaining about \(rate) a day"
        }
        return "Stable this week"
    }

    private func symbol(_ trend: SpaceTrend) -> String {
        if trend.bytesPerDay >= SpaceHistory.meaningfulRate { return "chart.line.downtrend.xyaxis" }
        if trend.bytesPerDay <= -SpaceHistory.meaningfulRate { return "chart.line.uptrend.xyaxis" }
        return "chart.line.flattrend.xyaxis"
    }

    /// Warning color when the disk fills up within a month, otherwise none.
    private func tint(_ trend: SpaceTrend) -> Color? {
        guard let days = trend.daysUntilFull else { return nil }
        if days < 7 { return Palette.red }
        if days < 30 { return Palette.orange }
        return nil
    }
}

struct Sparkline: View {
    let samples: [SpaceSample]
    let tint: Color

    var body: some View {
        Chart(samples, id: \.date) { sample in
            LineMark(
                x: .value("Date", sample.date),
                y: .value("Free", Double(sample.available) / 1e9)
            )
            .interpolationMethod(.monotone)
            .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .foregroundStyle(tint)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartYScale(domain: .automatic(includesZero: false))
    }
}

// MARK: - Weekly summary

/// "Free space down 9 GB this week" with what grew, and a shortcut to the biggest grower.
struct DigestCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let facts = model.digestFacts, let text = model.digestText {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: facts.netChange < 0 ? "chart.bar.xaxis.ascending" : "chart.bar.xaxis")
                        .foregroundStyle(Color.accentColor)
                    Text(text.headline)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                if !text.body.isEmpty {
                    Text(text.body)
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let grower = facts.biggestGrower, let item = model.allItems.first(where: { $0.id == grower.id }) {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { model.focus(onItem: item.id) }
                    } label: {
                        Label("Select \(item.title) · \(ByteFormat.short(item.size))", systemImage: "scope")
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .padding(.top, 2)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(cornerRadius: 10, fill: Color.accentColor.opacity(0.07))
        }
    }
}

// MARK: - Filter chips

/// Totals per kind; tapping one shows only that kind.
struct FilterChips: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            chip(.safe, title: "Safe", help: "Rebuilt automatically when needed")
            chip(.review, title: "Review", help: "Probably not needed, worth a look")
            chip(.personal, title: "My files", help: "Your large files and downloads, moved to the Trash")
        }
    }

    private func chip(_ safety: Safety, title: String, help: String) -> some View {
        let isActive = model.filter == safety
        return Button {
            withAnimation(.snappy(duration: 0.2)) { model.toggleFilter(safety) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Circle().fill(safety.tint).frame(width: 6, height: 6)
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                    Spacer(minLength: 0)
                    if isActive {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(safety.tint)
                    }
                }
                Text(ByteFormat.short(model.total(safety)))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(cornerRadius: 10, fill: isActive ? safety.tint.opacity(0.18) : Palette.card)
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isActive ? safety.tint.opacity(0.5) : .clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help(isActive ? "Show everything" : "Show only: \(help.lowercased())")
    }
}

struct EmptyState: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 8) {
            if model.isScanning {
                ProgressView().controlSize(.small)
                Text(model.scanStatus ?? "Scanning…")
                    .font(.callout)
                    .foregroundStyle(Palette.secondaryText)
            } else {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.green.gradient)
                Text(model.filter == nil ? "Nothing to clean right now" : "Nothing of this kind to clean")
                    .font(.callout)
                    .foregroundStyle(Palette.secondaryText)
                if model.filter != nil {
                    Button("Show everything") { model.filter = nil }
                        .buttonStyle(.link)
                        .font(.callout)
                }
            }
        }
    }
}
