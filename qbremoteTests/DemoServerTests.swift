import Foundation
import SwiftUI
import Testing
@testable import qbremote

@MainActor
struct DemoServerTests {
    private func server(_ service: MockQBittorrentAPIService) -> ActiveServer {
        ActiveServer(sessionFactory: QBServerSessionFactory(
            makeService: { _, _ in service }, credentials: MemorySessionCredentials()
        ))
    }

    @Test("The demo server loads through a normal refresh and keeps its filters after a reopen")
    func normalRefresh() async throws {
        let server = server(MockQBittorrentAPIService(simulate: false))
        let profile = try #require(ActiveServer.profile(in: DemoServer.profiles))
        server.follow(profile, pollsAutomatically: false)
        await server.refresh()
        #expect(server.name == "Demo Server")
        #expect(server.connectionStatus == .connected)
        #expect(server.torrents.count == Torrent.mockData().count)
        #expect(server.stats?.downloadSpeed == 3_000_000)

        server.browsing.activeCategoryFilter = "OS"
        server.scenePhaseChanged(to: .background)
        server.scenePhaseChanged(to: .active)
        server.follow(ActiveServer.profile(in: DemoServer.profiles), pollsAutomatically: false)
        #expect(server.browsing.activeCategoryFilter == "OS")
    }

    @Test("A demo action shows after the refresh")
    func actions() async throws {
        let server = server(MockQBittorrentAPIService(simulate: false))
        server.follow(DemoServer.profiles.first, pollsAutomatically: false)
        await server.refresh()
        let torrent = try #require(server.torrents.first { $0.state == .downloading })
        try await server.perform(.pause, on: [torrent.hash], in: server.serverSession)
        await server.refresh()
        #expect(server.torrents.first { $0.hash == torrent.hash }?.state == .pausedDL)
    }

    @Test("Demo numbers move forward with time, and fixed data does not", arguments: [true, false])
    func movement(simulate: Bool) async throws {
        let service = MockQBittorrentAPIService(simulate: simulate)
        let before = service.mockTorrents
        service.lastTick = .now.addingTimeInterval(-10)
        let after = try await service.getTorrents(filter: .all)
        let downloading = before.indices.filter { before[$0].state == .downloading }
        #expect(!downloading.isEmpty)
        for index in downloading {
            #expect((after[index].progress > before[index].progress) == simulate)
            // Ten seconds must not finish a download or lose the progress it started with.
            #expect(after[index].progress < before[index].progress + 0.2)
        }
        let stats = try await service.getGlobalStats()
        #expect((stats.downloadedData > 10_000_000_000) == simulate)
        #expect(stats.downloadSpeed == after.map(\.downloadSpeed).reduce(0, +))
    }

    @Test("Demo servers have fixed and different IDs")
    func profiles() {
        #expect(Set(DemoServer.profiles.map(\.id)).count == DemoServer.profiles.count)
        #expect(DemoServer.profiles.first?.id.uuidString == "DE500000-0000-0000-0000-000000000001")
    }
}
