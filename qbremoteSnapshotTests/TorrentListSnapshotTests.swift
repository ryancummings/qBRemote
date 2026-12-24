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
        func torrentListPopulated() async {
            let activeServer = await SnapshotFixtures.activeServer()
            assertScreenSnapshot(
                NavigationStack { TorrentListView(activeServer: activeServer) }
                    .modelContainer(SnapshotFixtures.emptyContainer)
            )
        }

        @Test("Torrent list — empty")
        func torrentListEmpty() async {
            let activeServer = await SnapshotFixtures.activeServer(torrents: [])
            assertScreenSnapshot(
                NavigationStack { TorrentListView(activeServer: activeServer) }
                    .modelContainer(SnapshotFixtures.emptyContainer),
                devices: [SnapshotEnvironment.primaryDevice]
            )
        }

        @Test("Torrent list — connection error")
        func torrentListConnectionError() async {
            let message = "Could not connect to the server. Please check the address and your network."
            let activeServer = await SnapshotFixtures.activeServer(error: SnapshotError(errorDescription: message))
            assertScreenSnapshot(
                NavigationStack { TorrentListView(activeServer: activeServer) }
                    .modelContainer(SnapshotFixtures.emptyContainer),
                devices: [SnapshotEnvironment.primaryDevice]
            )
        }
    }
}

private struct SnapshotError: LocalizedError {
    let errorDescription: String?
}
