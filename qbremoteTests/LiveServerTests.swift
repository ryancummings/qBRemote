import Foundation
import Testing
@testable import qbremote

/// Runs against a real, disposable qBittorrent server with the username `admin` and no torrents.
/// It adds and deletes a torrent. To run it, set `TEST_RUNNER_QB_LIVE_URL` and
/// `TEST_RUNNER_QB_LIVE_PASSWORD` for `xcodebuild test`. Without them the suite is skipped.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["QB_LIVE_URL"] != nil))
struct LiveServerTests {
    private let environment = ProcessInfo.processInfo.environment

    @Test("Logs in, adds a torrent once, stops it, and deletes it")
    func workflow() async throws {
        let url = try #require(environment["QB_LIVE_URL"].flatMap(URL.init(string:)))
        let password = environment["QB_LIVE_PASSWORD"] ?? ""
        let profile = ServerProfile(
            host: try #require(url.host()), port: url.port, username: "admin", useHTTPS: url.scheme == "https"
        )
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = password
        let session = try QBServerSession(
            profile: profile, service: QBittorrentAPIService(baseURL: url), credentials: credentials
        )
        // Stop here on a server that is in use.
        try #require(try await session.run(.torrents()).isEmpty)
        #expect(credentials.cookies[profile.id]?.isEmpty == false)

        let hash = "0123456789abcdef0123456789abcdef01234567"
        let magnet = "magnet:?xt=urn:btih:\(hash)&dn=live-test"
        let options = AddTorrentOptions(category: "Live Test", tags: ["live", "test"], startsPaused: true)
        try await session.run(.addTorrentByURL(magnet, options: options))
        let added = try #require(try await poll(session) { $0.contains { $0.hash == hash } }.first)
        #expect(added.state.isPaused)
        #expect(added.category == "Live Test")
        #expect(added.tagSet == ["live", "test"])
        #expect(try await session.run(.torrentFiles(hash: hash)).isEmpty)
        for operation in TorrentAction.setCategory("Live \(UUID())").operations(for: [hash]) {
            try await session.run(operation)
        }
        try await session.run(.resumeTorrents(hashes: [hash]))
        _ = try await poll(session) { $0.first?.state.isPaused == false }

        do {
            try await session.run(.addTorrentByURL(magnet, options: AddTorrentOptions()))
            Issue.record("The server accepted the same torrent twice")
        } catch QBError.torrentNotAdded {}
        #expect(session.connectionStatus == .connected)

        try await session.run(.pauseTorrents(hashes: [hash]))
        _ = try await poll(session) { $0.first?.state.isPaused == true }
        try await session.run(.deleteTorrents(hashes: [hash], deleteFiles: true))
        _ = try await poll(session) { $0.isEmpty }

        // A wrong password must read as a rejected login, not as an outage.
        credentials.cookies[profile.id] = nil
        credentials.passwords[profile.id] = "wrong-password"
        let rejected = try QBServerSession(
            profile: profile, service: QBittorrentAPIService(baseURL: url), credentials: credentials
        )
        await #expect(throws: QBError.self) { try await rejected.run(.torrents()) }
        #expect(rejected.isLoginRejected)
    }

    /// The server applies a change shortly after it answers.
    private func poll(_ session: QBServerSession, until isDone: ([Torrent]) -> Bool) async throws -> [Torrent] {
        for _ in 0..<20 {
            let torrents = try await session.run(.torrents())
            if isDone(torrents) { return torrents }
            try await Task.sleep(for: .milliseconds(500))
        }
        Issue.record("The server did not apply the change")
        return try await session.run(.torrents())
    }
}
