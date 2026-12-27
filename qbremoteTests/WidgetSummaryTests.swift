import Foundation
import Testing
@testable import qbremote

@MainActor
struct WidgetSummaryTests {
    private let torrents = [
        Torrent(hash: "slow", name: "Slow", state: .stalledDL, progress: 0.9, size: 10, eta: 8_640_000),
        Torrent(hash: "late", name: "Late", state: .downloading, progress: 0.5, downloadSpeed: 5, size: 10, eta: 100),
        Torrent(hash: "soon", name: "Soon", state: .downloading, progress: 0.1, downloadSpeed: 7, size: 10, eta: 10),
        Torrent(hash: "none", name: "None", state: .metaDL, progress: 0, size: 0, eta: -1),
        Torrent(hash: "seed", name: "Seed", state: .uploading, progress: 1, uploadSpeed: 3, size: 10),
        Torrent(hash: "idle", name: "Idle", state: .stoppedDL, progress: 0.2, size: 10)
    ]

    @Test("The summary counts by state and lists the downloads that finish first")
    func summary() {
        let summary = WidgetPublisher.summary(of: torrents, serverName: "Home", date: .distantPast)
        #expect(summary.downloadSpeed == 12)
        #expect(summary.uploadSpeed == 3)
        #expect(summary.downloadingCount == 4)
        #expect(summary.seedingCount == 1)
        #expect(summary.downloads.map(\.name) == ["Soon", "Late", "Slow"])
        #expect(summary.downloads.last?.timeLeft == "∞")
    }

    @Test("A saved summary can be read back and removed")
    func storage() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let summary = WidgetPublisher.summary(of: torrents, serverName: "Home", date: Date(timeIntervalSince1970: 1))
        WidgetSummary.save(summary, to: defaults)
        #expect(WidgetSummary.load(from: defaults) == summary)
        WidgetSummary.save(nil, to: defaults)
        #expect(WidgetSummary.load(from: defaults) == nil)
    }
}
