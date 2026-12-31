import CleanerDomain
import SwiftUI

extension Disk {
    var symbol: String { isStartup ? "internaldrive" : "externaldrive" }
}

/// One ring for each disk, side by side. Clicking one shows only what's on it; clicking it again shows them all.
struct DiskRings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
            ForEach(model.panel.all) { disk in
                DiskRing(disk: disk)
            }
        }
    }
}

struct DiskRing: View {
    @Environment(AppModel.self) private var model
    let disk: Disk

    private var isPicked: Bool { model.panel.picked == disk.id }

    var body: some View {
        let status = DiskPanel.status(of: disk, threshold: model.settings.lowSpaceThresholdBytes)
        Button {
            withAnimation(.snappy(duration: 0.2)) { model.panel.toggle(disk) }
        } label: {
            HStack(spacing: 10) {
                UsageRing(fraction: disk.space.usedFraction, tint: status.tint)
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 1) {
                    Label(disk.name, systemImage: disk.symbol)
                        .labelStyle(CompactLabelStyle())
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(ByteFormat.short(disk.space.available))
                            .font(.system(size: 19, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(status == .low ? Palette.red : Color.primary)
                            .contentTransition(.numericText())
                        Text("free")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(Palette.secondaryText)
                    }
                    .lineLimit(1)
                    Text("of \(ByteFormat.short(disk.space.total))")
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .card(cornerRadius: 12, fill: isPicked ? Color.accentColor.opacity(0.14) : Palette.card)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isPicked ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .help(isPicked ? "Show every disk" : "Show only what's on \(disk.name)")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// Next to an item's name when the list mixes disks: it's on an external one.
struct ExternalDiskMark: View {
    @Environment(AppModel.self) private var model
    let item: CleanupItem

    var body: some View {
        if let disk = model.panel.externalDiskToName(for: item) {
            Image(systemName: disk.symbol)
                .font(.system(size: 9.5))
                .foregroundStyle(Palette.secondaryText)
                .help("On \(disk.name)")
                .accessibilityLabel("On \(disk.name)")
        }
    }
}

/// Settings: which of the connected external disks are shown and cleaned.
struct DisksSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let external = model.panel.connected.external
        if !external.isEmpty {
            Section {
                ForEach(external) { disk in
                    Toggle(isOn: Binding(
                        get: { !model.settings.ignoredDisks.contains(disk.id) },
                        set: { model.setDisk(disk, isOn: $0) }
                    )) {
                        Label(disk.name, systemImage: disk.symbol)
                    }
                }
            } header: {
                Text("External disks")
            } footer: {
                Text("Shown with their own ring and cleaned with the same rules as this Mac while they're connected.")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
        }
    }
}
