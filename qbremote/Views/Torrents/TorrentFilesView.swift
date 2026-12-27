import SwiftUI

/// All files of a torrent, with a priority menu for each one.
struct TorrentFilesView: View {
    let model: TorrentFiles
    let activeServer: ActiveServer
    let setPriority: (FilePriority, [Int]) -> Void

    var body: some View {
        let files = model.files ?? []
        List {
            if let actionError = activeServer.actionError {
                ActionErrorRow(message: actionError) { activeServer.dismissActionError() }
            }
            if let error = model.error { FilesErrorLabel(message: error) }
            ForEach(files) { file in
                TorrentFileRow(file: file) { setPriority($0, [file.index]) }
            }
        }
        .navigationTitle("Files")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Set All Files", systemImage: "checklist") {
                    ForEach(FilePriority.allCases) { priority in
                        Button(priority.displayName, systemImage: priority.icon) {
                            setPriority(priority, files.map(\.index))
                        }
                    }
                }
                .accessibilityIdentifier("set_all_files_menu")
            }
        }
    }
}

/// Why the last reload of the files failed.
struct FilesErrorLabel: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

struct TorrentFileRow: View {
    let file: TorrentFile
    let setPriority: (FilePriority) -> Void

    private var isSkipped: Bool { file.priority == .skip }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(file.filename)
                    .font(.subheadline)
                    .lineLimit(2)
                    .foregroundStyle(isSkipped ? .secondary : .primary)
                if !file.folder.isEmpty {
                    Text(file.folder)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if !isSkipped {
                    ProgressView(value: file.progressPercent)
                        .tint(file.progressPercent >= 1 ? .green : .blue)
                }
                Text(isSkipped
                     ? "\(file.size.sizeString) · Not downloading"
                     : "\(file.size.sizeString) · \(Int(file.progressPercent * 100))%")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            Menu {
                Picker("Priority", selection: Binding(get: { file.priority }, set: { setPriority($0) })) {
                    ForEach(FilePriority.allCases) { priority in
                        Label(priority.displayName, systemImage: priority.icon).tag(priority)
                    }
                }
            } label: {
                Image(systemName: file.priority.icon)
                    .font(.title3)
                    .foregroundStyle(isSkipped ? Color.secondary : Color.accentColor)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Priority of \(file.filename)")
            .accessibilityValue(file.priority.displayName)
            .accessibilityIdentifier("file_priority_\(file.index)")
        }
    }
}
