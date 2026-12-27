import Foundation
import Testing
@testable import qbremote

@MainActor
struct TorrentFilesTests {
    private let answer = """
    [{"index":0,"name":"Show/Season 1/One.mkv","size":100,"progress":0.5,"priority":1},
     {"index":3,"name":"Read Me.txt","size":1,"progress":1,"priority":0},
     {"index":4,"name":"Other","size":1,"progress":0,"priority":4}]
    """

    private func session(_ transport: SessionTransport, password: String? = nil) throws -> QBServerSession {
        let profile = ServerProfile(host: "localhost")
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = password
        return try QBServerSession(
            profile: profile,
            service: QBittorrentAPIService(baseURL: #require(profile.baseURL), transport: transport),
            credentials: credentials
        )
    }

    @Test("Files keep the server's index and priority")
    func decoding() async throws {
        let transport = SessionTransport { _ in (200, answer, [:]) }
        let model = TorrentFiles(session: try session(transport), torrentHash: "abc")
        #expect(model.files == nil)
        await model.reload()
        let files = try #require(model.files)
        #expect(files.map(\.index) == [0, 3, 4])
        #expect(files.map(\.priority) == [.normal, .skip, .normal])
        #expect(files[0].filename == "One.mkv")
        #expect(files[0].folder == "Show/Season 1")
        #expect(files[1].folder.isEmpty)
        #expect(transport.requests.first?.url?.path == "/api/v2/torrents/files")
        #expect(transport.requests.first?.url?.query == "hash=abc")
    }

    @Test("A failed reload keeps the last files, and a later one recovers")
    func recovery() async throws {
        let transport = SessionTransport { _ in (200, answer, [:]) }
        let model = TorrentFiles(session: try session(transport), torrentHash: "abc")
        await model.reload()
        transport.handler = { _ in (500, "", [:]) }
        await model.reload()
        #expect(model.files?.count == 3)
        #expect(model.error != nil)
        transport.handler = { _ in (200, "[]", [:]) }
        await model.reload()
        #expect(model.files?.isEmpty == true)
        #expect(model.error == nil)
    }

    @Test("Automatic reloads stop after a refusal, so that the password is not sent again")
    func refusal() async throws {
        let transport = SessionTransport { request in
            request.url?.path == "/api/v2/auth/login"
                ? (200, "Ok.", ["Set-Cookie": "SID=fresh; Path=/"]) : (403, "", [:])
        }
        let model = TorrentFiles(session: try session(transport, password: "secret"), torrentHash: "abc")
        await model.reload()
        await model.reload()
        #expect(model.error != nil)
        #expect(transport.requests.filter { $0.url?.path == "/api/v2/auth/login" }.count == 1)
    }

    @Test("The files load again after the session recovers from a rejected login")
    func recoveredLogin() async throws {
        let transport = SessionTransport { request in
            request.url?.path == "/api/v2/auth/login" ? (200, "Fails.", [:]) : (403, "", [:])
        }
        let session = try session(transport, password: "secret")
        let model = TorrentFiles(session: session, torrentHash: "abc")
        await model.reload()
        #expect(session.isLoginRejected)
        #expect(model.error != nil)

        transport.handler = { request in (200, request.url?.path == "/api/v2/torrents/files" ? answer : "[]", [:]) }
        _ = try await session.run(.torrents())
        await model.reload()
        #expect(model.files?.count == 3)
        #expect(model.error == nil)
    }

    @Test("A reload during another one runs again, so that the newest priorities win")
    func overlappingReloads() async throws {
        let gate = SessionGate()
        let transport = SessionTransport { _ in (200, "[]", [:]) }
        transport.handler = { _ in
            if transport.requests.count == 1 {
                await gate.wait()
                return (200, "[]", [:])
            }
            return (200, answer, [:])
        }
        let model = TorrentFiles(session: try session(transport), torrentHash: "abc")
        let first = Task { await model.reload() }
        while transport.requests.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        await model.reload()
        gate.open()
        await first.value
        #expect(transport.requests.count == 2)
        #expect(model.files?.count == 3)
    }

    @Test("Demo files remember a priority")
    func demoFiles() async throws {
        let service = MockQBittorrentAPIService(simulate: false)
        let film = try #require(service.mockTorrents.first { $0.category == "Movies" })
        try await service.setFilePriority(hash: film.hash, indexes: [1, 2], priority: .skip)
        let files = try await service.getTorrentFiles(hash: film.hash)
        #expect(files.map(\.priority) == [.normal, .skip, .skip])
        #expect(files.map(\.size).reduce(0, +) == film.size)
    }
}
