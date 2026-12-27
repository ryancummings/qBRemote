//
//  TorrentDetailSnapshotTests.swift
//  qbremoteSnapshotTests
//
//  The "Added On" row uses the simulator's time zone. Run these tests in
//  America/New_York to match the reference images. See CONTRIBUTING.md.
//

import SnapshotTesting
import SwiftUI
import Testing

@testable import qbremote

extension SnapshotSuite {

    @MainActor
    @Suite
    struct TorrentDetailSnapshotTests {

        private func detailView(for torrent: Torrent) async -> some View {
            let server = await SnapshotFixtures.activeServer()
            let files = TorrentFiles(session: server.serverSession, torrentHash: torrent.hash)
            await files.reload()
            return NavigationStack {
                TorrentDetailView(
                    torrent: torrent, session: server.serverSession, activeServer: server, files: files
                )
            }
        }

        @Test("Torrent detail — downloading")
        func torrentDetailDownloading() async {
            assertScreenSnapshot(await detailView(for: SnapshotFixtures.downloadingTorrent))
        }

        @Test("Torrent detail — paused")
        func torrentDetailPaused() async {
            assertScreenSnapshot(
                await detailView(for: SnapshotFixtures.pausedTorrent),
                devices: [SnapshotEnvironment.primaryDevice]
            )
        }

        @Test("Torrent files")
        func torrentFiles() async throws {
            let server = await SnapshotFixtures.activeServer()
            let film = try #require(server.torrents.first { $0.category == "Movies" })
            let session = try #require(server.serverSession)
            try await session.run(.setFilePriority(hash: film.hash, indexes: [1], priority: .skip))
            let files = TorrentFiles(session: session, torrentHash: film.hash)
            await files.reload()
            assertScreenSnapshot(
                NavigationStack { TorrentFilesView(model: files, activeServer: ActiveServer()) { _, _ in } },
                devices: [SnapshotEnvironment.primaryDevice]
            )
        }
    }
}
