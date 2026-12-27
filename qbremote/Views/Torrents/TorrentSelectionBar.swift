import SwiftUI

/// The actions for the selected torrents.
struct TorrentSelectionBar: View {
    let torrents: [Torrent]
    let notice: String?
    let perform: (TorrentAction) -> Void
    let setCategory: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
            Text(torrents.isEmpty ? "Select Torrents" : "\(torrents.count) Selected")
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .accessibilityIdentifier("selection_count")
            HStack(spacing: 0) {
                button("Resume", "play.fill", .green, "bulk_resume_button") { perform(.resume) }
                button("Pause", "pause.fill", .orange, "bulk_pause_button") { perform(.pause) }
                button("Category", "folder", .blue, "bulk_category_button", action: setCategory)
                button("Delete", "trash", .red, "bulk_delete_button", action: delete)
            }
            .disabled(torrents.isEmpty)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 5, y: 2)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func button(
        _ title: String, _ icon: String, _ color: Color, _ identifier: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title3)
                Text(title)
                    .font(.caption2)
            }
            .foregroundStyle(torrents.isEmpty ? Color.secondary : color)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}
