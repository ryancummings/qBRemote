//
//  TorrentRowView.swift
//  qbremote
//

import SwiftUI

/// A torrent as a card, with its state as a coloured edge.
struct TorrentRowView: View {
    let torrent: Torrent
    let isPending: Bool
    /// `nil` outside selection mode.
    let isSelected: Bool?
    /// Opens the torrent, or selects it in selection mode.
    let onTap: () -> Void
    let perform: (TorrentAction) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    if let isSelected {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    }
                    details
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("torrent_row_\(torrent.name)")
            .accessibilityAddTraits(isSelected == true ? .isSelected : [])

            if isSelected == nil {
                PauseResumeButton(torrent: torrent, isPending: isPending, perform: perform)
            }
        }
        .padding(12)
        .padding(.leading, 4)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(torrent.state.color)
                .frame(width: 4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(isPending ? 0.6 : 1)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(torrent.name)
                    .accessibilityIdentifier("torrent_name_\(torrent.name)")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(2)
                Spacer(minLength: 8)
                StateBadge(state: torrent.state)
                    .layoutPriority(1)
            }

            ProgressView(value: torrent.progressPercent)
                .tint(torrent.state.color)

            Text(activity)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack {
                Text("\(torrent.completed.sizeString) / \(torrent.size.sizeString)")
                    .monospacedDigit()
                Spacer(minLength: 8)
                if !torrent.category.isEmpty {
                    Label(torrent.category, systemImage: "folder")
                        .labelReservedIconWidth(0)
                        .labelIconToTitleSpacing(4)
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    /// Percent, time left, speeds, and ratio, without the values that say nothing now.
    private var activity: String {
        var parts = ["\(Int(torrent.progressPercent * 100))%"]
        if torrent.downloadSpeed > 0 {
            parts.append(torrent.etaDisplay)
            parts.append("↓ \(torrent.downloadSpeed.speedString)")
        }
        if torrent.uploadSpeed > 0 { parts.append("↑ \(torrent.uploadSpeed.speedString)") }
        if torrent.ratio > 0 { parts.append("Ratio \(String(format: "%.2f", torrent.ratio))") }
        return parts.joined(separator: " · ")
    }
}
