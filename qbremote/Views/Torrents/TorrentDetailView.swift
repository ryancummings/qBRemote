//
//  TorrentDetailView.swift
//  qbremote
//

import SwiftUI

struct TorrentDetailView: View {
    let torrent: Torrent
    /// The session that `torrent` came from.
    let session: QBServerSession?
    let activeServer: ActiveServer

    @Environment(\.dismiss) private var dismiss
    @State private var showDeleteConfirm = false
    @State private var showMoveSheet = false
    @State private var showCategorySheet = false
    @State private var showTagsSheet = false

    var body: some View {
        List {
            // MARK: Progress
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(torrent.state.displayName, systemImage: torrent.state.icon)
                            .foregroundStyle(torrent.state.color)
                            .font(.headline)
                        Spacer()
                        Text("\(Int(torrent.progressPercent * 100))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: torrent.progressPercent)
                        .tint(torrent.state.color)
                }
                .padding(.vertical, 4)
            } header: { Text("Progress") }

            // MARK: Transfer
            Section("Transfer") {
                DetailRow(label: "Download Speed", value: torrent.downloadSpeed.speedString)
                DetailRow(label: "Upload Speed", value: torrent.uploadSpeed.speedString)
                DetailRow(label: "ETA", value: torrent.etaDisplay)
                DetailRow(label: "Total Size", value: torrent.size.sizeString)
                DetailRow(label: "Downloaded", value: torrent.completed.sizeString)
                DetailRow(label: "Uploaded", value: torrent.uploaded.sizeString)
                DetailRow(label: "Ratio", value: String(format: "%.3f", torrent.ratio))
            }

            // MARK: Peers
            Section("Peers") {
                DetailRow(label: "Seeds", value: "\(torrent.seedCount)")
                DetailRow(label: "Leechers", value: "\(torrent.leechCount)")
            }

            // MARK: Info
            Section("Info") {
                DetailRow(label: "Added On", value: torrent.addedOnDisplay)
                DetailRow(label: "Time Active", value: torrent.activeDurationDisplay)
                DetailRow(label: "Save Path", value: torrent.savePath.isEmpty ? "—" : torrent.savePath)
                DetailRow(label: "Tracker", value: torrent.tracker.isEmpty ? "—" : torrent.tracker)
                DetailRow(label: "Category", value: torrent.category.isEmpty ? "—" : torrent.category)
                DetailRow(label: "Tags", value: torrent.tags.isEmpty ? "—" : torrent.tags.replacingOccurrences(of: ",", with: ", "))
                DetailRow(label: "Hash", value: torrent.hash)
                    .font(.caption)
            }

        }
        .safeAreaInset(edge: .bottom) {
            bottomActionRow
        }
        .navigationTitle(torrent.name)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete \"\(torrent.name)\"?", isPresented: $showDeleteConfirm) {
            Button("Delete Torrent Only", role: .destructive) {
                activeServer.start(.delete(files: false), on: torrent, in: session)
                dismiss()
            }
            Button("Delete With Files", role: .destructive) {
                activeServer.start(.delete(files: true), on: torrent, in: session)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Are you sure you want to delete this torrent?")
        }
        // After a change, this screen closes so that the user returns to the refreshed list.
        .sheet(isPresented: $showMoveSheet) {
            MoveTorrentView(torrent: torrent, session: session, activeServer: activeServer) { dismiss() }
        }
        .sheet(isPresented: $showCategorySheet) {
            SetCategoryView(torrent: torrent, session: session, activeServer: activeServer) { dismiss() }
        }
        .sheet(isPresented: $showTagsSheet) {
            SetTagsView(torrent: torrent, session: session, activeServer: activeServer) { dismiss() }
        }
    }

    // MARK: - Bottom Actions
    
    private var bottomActionRow: some View {
        HStack(spacing: 0) {
            if torrent.state.isPaused {
                actionButton(title: "Resume", icon: "play.fill", color: .green, identifier: "resume_torrent_button") {
                    activeServer.start(.resume, on: torrent, in: session)
                    dismiss()
                }
            } else {
                actionButton(title: "Pause", icon: "pause.fill", color: .orange, identifier: "pause_torrent_button") {
                    activeServer.start(.pause, on: torrent, in: session)
                    dismiss()
                }
            }
            
            Divider().frame(height: 32)
            
            actionButton(title: "Category", icon: "folder.badge.gearshape", color: .blue, identifier: "category_button") {
                showCategorySheet = true
            }
            
            Divider().frame(height: 32)
            
            actionButton(title: "Tags", icon: "tag", color: .cyan, identifier: "tags_button") {
                showTagsSheet = true
            }
            
            Divider().frame(height: 32)
            
            actionButton(title: "Move", icon: "folder", color: .indigo, identifier: "move_button") {
                showMoveSheet = true
            }
            
            Divider().frame(height: 32)
            
            actionButton(title: "Delete", icon: "trash", color: .red, identifier: "delete_torrent_button") {
                showDeleteConfirm = true
            }
        }
        .padding(.vertical, 12)
        .background(.regularMaterial)
    }

    private func actionButton(title: String, icon: String, color: Color, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title3)
                Text(title)
                    .font(.caption2)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}


// MARK: - Helper Row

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
