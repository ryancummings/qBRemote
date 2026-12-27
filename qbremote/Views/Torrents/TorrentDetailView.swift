//
//  TorrentDetailView.swift
//  qbremote
//

import SwiftUI

struct TorrentDetailView: View {
    /// The torrent as it was when the screen opened.
    private let opened: Torrent
    /// The session that the torrent came from.
    private let session: QBServerSession?
    private let activeServer: ActiveServer

    @Environment(\.dismiss) private var dismiss
    @State private var files: TorrentFiles
    @State private var showDeleteConfirm = false
    @State private var showMoveSheet = false
    @State private var showCategorySheet = false
    @State private var showTagsSheet = false

    /// The files shown here. The files screen shows the rest.
    private static let filePreviewCount = 5

    /// - Parameter files: Files that are already loaded, for tests.
    init(torrent: Torrent, session: QBServerSession?, activeServer: ActiveServer, files: TorrentFiles? = nil) {
        self.opened = torrent
        self.session = session
        self.activeServer = activeServer
        self._files = State(initialValue: files ?? TorrentFiles(session: session, torrentHash: torrent.hash))
    }

    /// The latest values from the list. A hash can exist on two servers, so another server's
    /// torrent never replaces this one.
    private var torrent: Torrent {
        guard session === activeServer.serverSession else { return opened }
        return activeServer.torrents.first { $0.hash == opened.hash } ?? opened
    }

    private var isPending: Bool { activeServer.pendingHashes.contains(opened.hash) }

    var body: some View {
        let torrent = self.torrent
        List {
            if let actionError = activeServer.actionError {
                ActionErrorRow(message: actionError) { activeServer.dismissActionError() }
            }

            Section { header(torrent) }
            Section("Transfer") { TransferGrid(torrent: torrent) }
            filesSection
            organizationSection(torrent)

            Section("Info") {
                DetailRow(label: "Added On", value: torrent.addedOnDisplay)
                DetailRow(label: "Tracker", value: torrent.tracker.isEmpty ? "—" : torrent.tracker)
                DetailRow(label: "Hash", value: torrent.hash)
                    .font(.caption)
            }
        }
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Delete Torrent", systemImage: "trash", role: .destructive) { showDeleteConfirm = true }
                    .tint(.red)
                    .accessibilityIdentifier("delete_torrent_button")
            }
        }
        .onChange(of: activeServer.lastUpdated, initial: true) { _, _ in
            Task { await files.reload() }
        }
        .alert("Delete \"\(torrent.name)\"?", isPresented: $showDeleteConfirm) {
            Button("Delete Torrent Only", role: .destructive) {
                activeServer.start(.delete(files: false), on: [torrent], in: session)
                dismiss()
            }
            Button("Delete With Files", role: .destructive) {
                activeServer.start(.delete(files: true), on: [torrent], in: session)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Are you sure you want to delete this torrent?")
        }
        .sheet(isPresented: $showMoveSheet) {
            MoveTorrentView(torrent: torrent, session: session, activeServer: activeServer) {}
        }
        .sheet(isPresented: $showCategorySheet) {
            SetCategoryView(torrents: [torrent], session: session, activeServer: activeServer) {}
        }
        .sheet(isPresented: $showTagsSheet) {
            SetTagsView(torrent: torrent, session: session, activeServer: activeServer) {}
        }
    }

    // MARK: - Header

    private func header(_ torrent: Torrent) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(torrent.name)
                        .font(.headline)
                        .lineLimit(4)
                        .textSelection(.enabled)
                    StateBadge(state: torrent.state)
                }
                Spacer(minLength: 0)
                PauseResumeButton(torrent: torrent, isPending: isPending) { action in
                    activeServer.start(action, on: [torrent], in: session)
                }
            }

            ProgressView(value: torrent.progressPercent)
                .tint(torrent.state.color)

            HStack {
                Text("\(torrent.completed.sizeString) of \(torrent.size.sizeString)")
                Spacer()
                Text("\(Int(torrent.progressPercent * 100))%")
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Files

    @ViewBuilder
    private var filesSection: some View {
        Section("Files") {
            if let list = files.files, !list.isEmpty {
                ForEach(list.prefix(Self.filePreviewCount)) { file in
                    TorrentFileRow(file: file) { setPriority($0, [file.index]) }
                }
                if list.count > 1 {
                    NavigationLink {
                        TorrentFilesView(model: files, activeServer: activeServer, setPriority: setPriority)
                    } label: {
                        Text("All \(list.count) Files")
                    }
                    .accessibilityIdentifier("all_files_link")
                }
            } else if files.files != nil {
                Text(torrent.state.isPaused
                     ? "The server does not know the files yet. Resume the torrent to fetch its metadata."
                     : "The server does not know the files yet. It is still fetching the torrent's metadata.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if files.error == nil, session != nil {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
            if let error = files.error { FilesErrorLabel(message: error) }
        }
    }

    private func setPriority(_ priority: FilePriority, _ indexes: [Int]) {
        activeServer.start(.setFilePriority(priority, indexes: indexes), on: [torrent], in: session)
    }

    // MARK: - Organization

    private func organizationSection(_ torrent: Torrent) -> some View {
        Section("Organization") {
            EditRow(label: "Save Path", value: torrent.savePath, icon: "folder", identifier: "move_button") {
                showMoveSheet = true
            }
            EditRow(label: "Category", value: torrent.category, icon: "square.grid.2x2", identifier: "category_button") {
                showCategorySheet = true
            }
            EditRow(
                label: "Tags", value: torrent.tagSet.sorted().joined(separator: ", "),
                icon: "tag", identifier: "tags_button"
            ) {
                showTagsSheet = true
            }
        }
    }
}

// MARK: - Transfer Grid

private struct TransferGrid: View {
    let torrent: Torrent
    @ScaledMetric(relativeTo: .subheadline) private var columnWidth = 92.0

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: columnWidth), alignment: .topLeading)], alignment: .leading, spacing: 14) {
            cell("Download", torrent.downloadSpeed.speedString)
            cell("Upload", torrent.uploadSpeed.speedString)
            cell("ETA", torrent.etaDisplay)
            cell("Downloaded", torrent.downloaded.sizeString)
            cell("Uploaded", torrent.uploaded.sizeString)
            cell("Ratio", String(format: "%.2f", torrent.ratio))
            cell("Seeds", "\(torrent.seedCount)")
            cell("Leechers", "\(torrent.leechCount)")
            cell("Active", torrent.activeDurationDisplay)
        }
        .padding(.vertical, 4)
    }

    private func cell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Rows

private struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
    }
}

/// A value that opens its edit sheet.
private struct EditRow: View {
    let label: String
    let value: String
    let icon: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Label(label, systemImage: icon)
                    .foregroundStyle(.primary)
                Spacer()
                Text(value.isEmpty ? "None" : value)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .tint(.primary)
        .accessibilityIdentifier(identifier)
    }
}
