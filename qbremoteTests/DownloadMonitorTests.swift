import Foundation
import Testing
@testable import qbremote

@MainActor
struct DownloadMonitorTests {
    private final class Notifier: DownloadNotifier {
        var isAllowed = true
        var posts: [[String]] = []
        func requestPermission() async -> Bool { isAllowed }
        func post(_ names: [String], server: String) async { posts.append(names) }
    }

    private let defaults: UserDefaults
    private let notifier = Notifier()
    private let profile = ServerProfile(host: "localhost")
    private let service = MockQBittorrentAPIService(simulate: false)

    init() throws {
        defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        service.mockTorrents = [torrent("a", progress: 0.5), torrent("b", progress: 1)]
    }

    private func torrent(_ hash: String, progress: Double, state: TorrentState = .downloading) -> Torrent {
        Torrent(hash: hash, name: hash.uppercased(), state: state, progress: progress, size: 10)
    }

    /// A new monitor each time, because a background run starts from the saved record.
    private func monitor(_ makeService: (@MainActor (URL, Bool) -> any QBSessionAdapter)? = nil) -> DownloadMonitor {
        let service = self.service
        return DownloadMonitor(
            defaults: defaults,
            sessionFactory: QBServerSessionFactory(
                makeService: makeService ?? { _, _ in service }, credentials: MemorySessionCredentials()
            ),
            notifier: notifier
        )
    }

    @Test("Reports each finished download once, including one that was added since")
    func finished() async {
        #expect(await monitor().setEnabled(true))
        monitor().noteRefresh(of: service.mockTorrents, from: profile)
        await monitor().refreshInBackground(profile)
        #expect(notifier.posts.isEmpty)

        service.mockTorrents = [torrent("a", progress: 1), torrent("b", progress: 1), torrent("c", progress: 1)]
        await monitor().refreshInBackground(profile)
        await monitor().refreshInBackground(profile)
        #expect(notifier.posts == [["A", "C"]])
    }

    @Test("What the user saw in the app, and a recheck, cause no notification")
    func seenAndRechecked() async {
        _ = await monitor().setEnabled(true)
        monitor().noteRefresh(of: [torrent("a", progress: 1), torrent("b", progress: 1)], from: profile)
        service.mockTorrents = [torrent("a", progress: 1), torrent("b", progress: 0.2, state: .checkingUP)]
        await monitor().refreshInBackground(profile)
        service.mockTorrents = [torrent("a", progress: 1), torrent("b", progress: 1)]
        await monitor().refreshInBackground(profile)
        #expect(notifier.posts.isEmpty)
    }

    @Test("Without permission, without a record, or for another server, nothing is sent")
    func inactive() async {
        notifier.isAllowed = false
        #expect(await monitor().setEnabled(true) == false)
        #expect(!monitor().isEnabled)

        notifier.isAllowed = true
        _ = await monitor().setEnabled(true)
        #expect(await monitor().refreshInBackground(profile) == nil)
        monitor().noteRefresh(of: [], from: ServerProfile(host: "other.local"))
        #expect(await monitor().refreshInBackground(profile) == nil)

        // The widget still needs the torrents while notifications are off.
        _ = await monitor().setEnabled(false)
        monitor().noteRefresh(of: [], from: profile)
        #expect(await monitor().refreshInBackground(profile)?.count == 2)
        #expect(notifier.posts.isEmpty)
    }

    @Test("A rejected login stops background refreshes until the app connects or the profile changes")
    func rejectedLogin() async {
        let transport = SessionTransport { request in
            request.url?.path == "/api/v2/auth/login" ? (200, "Fails.", [:]) : (403, "", [:])
        }
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "wrong"
        func run() async {
            await DownloadMonitor(defaults: defaults, sessionFactory: QBServerSessionFactory(makeService: { url, _ in
                QBittorrentAPIService(baseURL: url, transport: transport)
            }, credentials: credentials), notifier: notifier).refreshInBackground(profile)
        }
        func logins() -> Int { transport.requests.filter { $0.url?.path == "/api/v2/auth/login" }.count }
        _ = await monitor().setEnabled(true)
        monitor().noteRefresh(of: [], from: profile)
        await run()
        await run()
        #expect(logins() == 1)
        profile.lastUpdated = .now.addingTimeInterval(1)
        await run()
        #expect(logins() == 2)
        await run()
        #expect(logins() == 2)
        monitor().noteRefresh(of: [], from: profile)
        await run()
        #expect(logins() == 3)
    }
}
