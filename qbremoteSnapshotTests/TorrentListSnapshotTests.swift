//
//  TorrentListSnapshotTests.swift
//  qbremoteSnapshotTests
//

import SnapshotTesting
import SwiftData
import SwiftUI
import Testing

@testable import qbremote

extension SnapshotSuite {

    @MainActor
    @Suite
    struct TorrentListSnapshotTests {

        @Test("Torrent list — populated")
        func torrentListPopulated() throws {
            let activeServer = SnapshotFixtures.activeServer()
            assertScreenSnapshot(
                NavigationStack { TorrentListView(activeServer: activeServer) }
                    .modelContainer(SnapshotFixtures.emptyContainer)
            )
        }

        @Test("Torrent list — empty")
        func torrentListEmpty() throws {
            let activeServer = SnapshotFixtures.activeServer(torrents: [])
            assertScreenSnapshot(
                NavigationStack { TorrentListView(activeServer: activeServer) }
                    .modelContainer(SnapshotFixtures.emptyContainer),
                devices: [SnapshotEnvironment.primaryDevice]
            )
        }

        @Test("Torrent list — connection error")
        func torrentListConnectionError() throws {
            let message = "Could not connect to the server. Please check the address and your network."
            // Disconnected: no live transfer stats.
            let activeServer = SnapshotFixtures.activeServer(torrents: [], stats: nil, status: .error(message))
            assertScreenSnapshot(
                NavigationStack { TorrentListView(activeServer: activeServer) }
                    .modelContainer(SnapshotFixtures.emptyContainer),
                devices: [SnapshotEnvironment.primaryDevice]
            )
        }
    }
}
