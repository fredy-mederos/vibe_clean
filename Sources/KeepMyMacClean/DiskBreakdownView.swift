import CleanerDomain
import SwiftUI

/// The whole disk in one bar: what Vibe Clean can clean, what it only lists, macOS and apps, everything else and
/// the free space, so the parts add up to what Finder shows.
struct DiskBreakdownCard: View {
    @Environment(AppModel.self) private var model
    let breakdown: DiskBreakdown
    let disk: Disk
    @Environment(\.openURL) private var openURL
    @State private var hovered: DiskBreakdown.Part?

    /// System Settings → General → Storage.
    static let storageSettings = URL(string: "x-apple.systempreferences:com.apple.settings.Storage")

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                SymbolTile(symbol: disk.symbol, tint: .gray)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.panel.isSeveral ? disk.name : "The whole disk")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Where the \(ByteFormat.short(breakdown.disk.total)) go")
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                }
                Spacer()
                if disk.isStartup, let storage = Self.storageSettings {
                    Button("Storage Settings…") { openURL(storage) }
                        .controlSize(.small)
                        .help("Open System Settings → General → Storage, which also sees the folders Vibe Clean can't read")
                }
            }
            bar
                .frame(height: 10)
                .padding(.leading, 40)
            VStack(spacing: 3) {
                ForEach(breakdown.parts, id: \.part) { part, bytes in
                    row(part, bytes: bytes)
                }
            }
            .padding(.leading, 40)
            if let hovered {
                Text([hovered.explanation, hovered == .everythingElse ? breakdown.everythingElseNote : nil].compactMap { $0 }.joined(separator: " "))
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 40)
            } else if let note = breakdown.everythingElseNote {
                Text("Everything else: \(note)")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 40)
            } else if breakdown.disk.purgeable > 0 {
                Text("Free includes \(ByteFormat.short(breakdown.disk.purgeable)) macOS frees by itself when it needs room.")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .padding(.leading, 40)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .card()
    }

    private var bar: some View {
        GeometryReader { geometry in
            HStack(spacing: 1.5) {
                ForEach(breakdown.parts, id: \.part) { part, bytes in
                    let fraction = breakdown.disk.total > 0 ? Double(bytes) / Double(breakdown.disk.total) : 0
                    Rectangle()
                        .fill(part.tint.opacity(hovered == nil || hovered == part ? 1 : 0.35))
                        .frame(width: max(fraction * geometry.size.width - 1.5, 0))
                }
            }
            .clipShape(Capsule())
        }
    }

    private func row(_ part: DiskBreakdown.Part, bytes: Int64) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(part.tint)
                .frame(width: 7, height: 7)
            Text(part.label)
            Spacer()
            Text(ByteFormat.standard(bytes))
                .monospacedDigit()
        }
        .font(.caption)
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? part : (hovered == part ? nil : hovered) }
        .help(part.explanation)
    }
}

extension DiskBreakdown.Part {
    var tint: Color {
        switch self {
        case .cleanable: .green
        case .shownOnly: .orange
        case .system: .gray
        case .projectFiles: .blue
        case .protectedData: .teal
        case .otherData: .brown
        case .everythingElse: .purple
        case .free: Color.primary.opacity(0.12)
        }
    }
}
