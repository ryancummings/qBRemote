import SwiftUI

/// An icon next to its text. In a list, `Label` reserves a wide column for the icon.
struct CompactLabel: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage).accessibilityHidden(true)
            Text(title)
        }
    }
}

/// The state of a torrent as a small coloured label.
struct StateBadge: View {
    let state: TorrentState

    var body: some View {
        CompactLabel(state.displayName, systemImage: state.icon)
            .font(.caption2)
            .fontWeight(.medium)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(state.color.opacity(0.15))
            .foregroundStyle(state.color)
            .clipShape(Capsule())
    }
}

/// A round button that pauses or resumes a torrent. It shows a spinner during a change.
struct PauseResumeButton: View {
    let torrent: Torrent
    let isPending: Bool
    let perform: (TorrentAction) -> Void

    private var isPaused: Bool { torrent.state.isPaused }

    var body: some View {
        Button { perform(isPaused ? .resume : .pause) } label: {
            Group {
                if isPending {
                    ProgressView()
                } else {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                        .font(.body)
                }
            }
            .frame(width: 44, height: 44)
            .foregroundStyle(isPaused ? Color.green : Color.accentColor)
            .background((isPaused ? Color.green : Color.accentColor).opacity(0.15), in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .disabled(isPending)
        .accessibilityLabel(isPaused ? "Resume \(torrent.name)" : "Pause \(torrent.name)")
        .accessibilityIdentifier(isPaused ? "resume_torrent_button" : "pause_torrent_button")
    }
}

/// The last failed torrent action.
struct ActionErrorRow: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .listRowBackground(Color.red.opacity(0.1))
        .accessibilityIdentifier("action_error_banner")
    }
}
