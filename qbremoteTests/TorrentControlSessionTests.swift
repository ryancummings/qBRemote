import Foundation
import Testing
@testable import qbremote

@MainActor
struct TorrentControlSessionTests {
    enum Control: CaseIterable, Sendable {
        case pause, resume, delete, deleteFiles, move, category, tags, files

        var path: String {
            switch self {
            case .pause:                return "/api/v2/torrents/stop"
            case .resume:               return "/api/v2/torrents/start"
            case .delete, .deleteFiles: return "/api/v2/torrents/delete"
            case .move:                 return "/api/v2/torrents/setLocation"
            case .category:             return "/api/v2/torrents/setCategory"
            case .tags:                 return "/api/v2/torrents/addTags"
            case .files:                return "/api/v2/torrents/filePrio"
            }
        }

        var body: String {
            switch self {
            case .pause, .resume: return "hashes=target"
            case .delete:         return "hashes=target&deleteFiles=false"
            case .deleteFiles:    return "hashes=target&deleteFiles=true"
            case .move:           return "hashes=target&location=%2Fdownloads"
            case .category:       return "hashes=target&category="
            case .tags:           return "hashes=target&tags=new"
            case .files:          return "hash=target&id=0|2&priority=0"
            }
        }

        var action: TorrentAction {
            switch self {
            case .pause:       return .pause
            case .resume:      return .resume
            case .delete:      return .delete(files: false)
            case .deleteFiles: return .delete(files: true)
            case .move:        return .move(to: "/downloads")
            case .category:    return .setCategory("")
            case .tags:        return .changeTags(adding: ["new"], removing: [])
            case .files:       return .setFilePriority(.skip, indexes: [0, 2])
            }
        }
    }

    @Test("Controls recover authentication once, keeping pending state through one refresh",
          arguments: Control.allCases, [401, 403])
    func authenticationRecovery(control: Control, status: Int) async throws {
        try await exercise(control, firstStatus: status, retryStatus: 200, expectedMutations: 2, expectedLogins: 1)
    }

    @Test("Controls never replay non-authentication failures or retry a second rejection",
          arguments: Control.allCases, [400, 404, 500, 401, 403, -1])
    func boundedFailure(control: Control, status: Int) async throws {
        let rejected = status == 401 || status == 403
        try await exercise(control, firstStatus: status, retryStatus: status,
                           expectedMutations: rejected ? 2 : 1, expectedLogins: rejected ? 1 : 0)
    }

    @Test("Typed controls preserve selected hashes and deletion mode")
    func typedControls() async throws {
        let profile = ServerProfile(host: "localhost")
        let transport = SessionTransport { _ in (200, "", [:]) }
        let session = try QBServerSession(
            profile: profile,
            service: QBittorrentAPIService(baseURL: #require(profile.baseURL), transport: transport),
            credentials: MemorySessionCredentials()
        )
        try await session.run(.pauseTorrents(hashes: ["one", "two"]))
        try await session.run(.resumeTorrents(hashes: ["one", "two"]))
        try await session.run(.deleteTorrents(hashes: ["one", "two"], deleteFiles: true))
        #expect(transport.requests.map { $0.url?.lastPathComponent } == ["stop", "start", "delete"])
        #expect(transport.requests.map { String(data: $0.httpBody ?? Data(), encoding: .utf8) }
                == ["hashes=one|two", "hashes=one|two", "hashes=one|two&deleteFiles=true"])
    }

    @Test("One action covers several torrents, and names their number when it fails")
    func severalTorrents() async throws {
        let started = SessionGate()
        let answer = SessionGate()
        let transport = SessionTransport { request in
            guard request.httpMethod == "POST" else { return (200, "[]", [:]) }
            started.open()
            await answer.wait()
            return (500, "", [:])
        }
        let server = makeServer(transport)
        server.follow(ServerProfile(host: "localhost"), pollsAutomatically: false)
        let other = Torrent(hash: "other", name: "Other", state: .downloading, progress: 0, size: 100)
        server.start(.pause, on: [], in: server.serverSession)
        server.start(.pause, on: [target, other], in: server.serverSession)
        await started.wait()
        #expect(server.pendingHashes == ["target", "other"])
        answer.open()
        try await finish(server)
        #expect(transport.requests.filter { $0.httpMethod == "POST" }.map(\.httpBody) == [Data("hashes=target|other".utf8)])
        #expect(server.actionError?.hasPrefix("Could not pause 2 torrents.") == true)

        // A new action on either torrent clears the message.
        transport.handler = { _ in (200, "[]", [:]) }
        try await server.perform(.resume, on: ["other"], in: server.serverSession)
        #expect(server.actionError == nil)
    }

    @Test("A torrent stays pending until the last of its overlapping actions ends")
    func overlappingActions() async throws {
        let started = SessionGate()
        let answer = SessionGate()
        let transport = SessionTransport { request in
            if request.url?.path == "/api/v2/torrents/stop" {
                started.open()
                await answer.wait()
            }
            return (200, "[]", [:])
        }
        let server = makeServer(transport)
        server.follow(ServerProfile(host: "localhost"), pollsAutomatically: false)
        server.start(.pause, on: [target], in: server.serverSession)
        await started.wait()
        try await server.perform(.resume, on: ["target", "other"], in: server.serverSession)
        for _ in 0..<2000 where server.pendingHashes != ["target"] { try await Task.sleep(for: .milliseconds(1)) }
        #expect(server.pendingHashes == ["target"])
        answer.open()
        try await finish(server)
    }

    @Test("A selection action does not start after a filter hides one of its torrents")
    func hiddenSelection() async throws {
        let transport = SessionTransport { _ in (200, "[]", [:]) }
        let server = makeServer(transport)
        server.follow(ServerProfile(host: "localhost"), pollsAutomatically: false)
        let done = Torrent(hash: "other", name: "Other", state: .uploading, progress: 1, size: 100)
        let downloading = Torrent(hash: "target", name: "Target", state: .downloading, progress: 0, size: 100)
        server.browsing.torrents = [downloading, done]
        server.browsing.activeFilter = .downloading
        let session = server.serverSession
        #expect(!server.startIfShown(.delete(files: true), on: [downloading, done], in: session))
        let editor = TorrentEditor(activeServer: server, session: session, hashes: ["target", "other"], onlyIfShown: true)
        await editor.submit(.setCategory("new"))
        guard case .failure = editor.state else { Issue.record("The edit must not run"); return }
        #expect(transport.requests.isEmpty)

        #expect(server.startIfShown(.delete(files: true), on: [downloading], in: session))
        try await finish(server)
        #expect(transport.requests.first?.url?.path == "/api/v2/torrents/delete")
    }

    @Test("An action whose login is rejected logs in once", arguments: Control.allCases)
    func rejectedLogin(control: Control) async throws {
        let profile = ServerProfile(host: "localhost")
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "wrong"
        let transport = SessionTransport { request in
            request.url?.path == "/api/v2/auth/login" ? (200, "Fails.", [:]) : (403, "", [:])
        }
        let server = makeServer(transport, credentials)
        server.follow(profile, pollsAutomatically: false)
        server.start(control.action, on: [target], in: server.serverSession)
        try await finish(server)
        #expect(transport.requests.map { $0.url?.path } == [control.path, "/api/v2/auth/login"])
        #expect(server.error != nil)
        #expect(server.pendingHashes.isEmpty)
    }

    @Test("A delayed action does not report on or refresh the server that replaced it")
    func serverSwitch() async throws {
        let started = SessionGate()
        let finish = SessionGate()
        let transport = SessionTransport { _ in
            started.open()
            await finish.wait()
            throw URLError(.timedOut)
        }
        let server = makeServer(transport)
        server.follow(ServerProfile(host: "old.local"), pollsAutomatically: false)
        let oldSession = server.serverSession
        let action = Task { try await server.perform(.pause, on: [target.hash], in: oldSession) }
        await started.wait()
        #expect(server.pendingHashes == [target.hash])
        server.follow(ServerProfile(host: "new.local"), pollsAutomatically: false)
        #expect(server.pendingHashes.isEmpty)
        finish.open()
        await #expect(throws: QBError.self) { try await action.value }
        #expect(server.error == nil)
        #expect(transport.requests.count == 1)
    }

    @Test("An action for a torrent from a previous server is not sent", arguments: Control.allCases)
    func previousSession(control: Control) async throws {
        let transport = SessionTransport { _ in (200, "", [:]) }
        let server = makeServer(transport)
        server.follow(ServerProfile(host: "old.local"), pollsAutomatically: false)
        let oldSession = server.serverSession
        server.follow(ServerProfile(host: "new.local"), pollsAutomatically: false)
        await #expect(throws: TorrentActionError.serverChanged) {
            try await server.perform(control.action, on: [target.hash], in: oldSession)
        }
        #expect(transport.requests.isEmpty)
    }

    private let target = Torrent(hash: "target", name: "Target", state: .downloading, progress: 0, size: 100)

    private func makeServer(
        _ transport: SessionTransport, _ credentials: MemorySessionCredentials = MemorySessionCredentials()
    ) -> ActiveServer {
        ActiveServer(sessionFactory: QBServerSessionFactory(makeService: { url, allowUntrustedSSL in
            QBittorrentAPIService(baseURL: url, allowUntrustedSSL: allowUntrustedSSL, transport: transport)
        }, credentials: credentials))
    }

    private func exercise(
        _ control: Control, firstStatus: Int, retryStatus: Int, expectedMutations: Int, expectedLogins: Int
    ) async throws {
        let profile = ServerProfile(host: "selected.local")
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "secret"
        credentials.cookies[profile.id] = "saved"
        let transport = SessionTransport { _ in (200, "", [:]) }
        let server = makeServer(transport, credentials)
        server.follow(profile, pollsAutomatically: false)
        let torrent = target
        var mutations = 0
        var logins = 0
        var refreshes = 0
        transport.handler = { request in
            #expect(request.url?.host == "selected.local")
            #expect(server.pendingHashes == [torrent.hash])
            if request.url?.path == "/api/v2/auth/login" {
                logins += 1
                return (200, "Ok.", ["Set-Cookie": "SID=fresh; Path=/"])
            }
            if request.url?.path == control.path {
                mutations += 1
                #expect(String(data: request.httpBody ?? Data(), encoding: .utf8) == control.body)
                #expect(request.value(forHTTPHeaderField: "Cookie") == (mutations == 1 ? "SID=saved" : "SID=fresh"))
                if firstStatus == -1 { throw URLError(.timedOut) }
                return (mutations == 1 ? firstStatus : retryStatus, "", [:])
            }
            if request.url?.path == "/api/v2/torrents/info" {
                refreshes += 1
                return (200, "[]", [:])
            }
            return (200, "{\"dl_info_speed\":12,\"up_info_speed\":3,\"dl_info_data\":100,\"up_info_data\":20}", [:])
        }
        server.start(control.action, on: [torrent], in: server.serverSession)
        try await finish(server)
        #expect(mutations == expectedMutations)
        #expect(logins == expectedLogins)
        #expect(server.pendingHashes.isEmpty)
        #expect(refreshes == 1)
        #expect(server.lastUpdated != nil)
        #expect(server.stats?.downloadSpeed == 12)
        // The refresh that follows a failure must not hide it.
        #expect((server.actionError != nil) == (retryStatus != 200))
        server.dismissActionError()
        #expect(server.actionError == nil)
    }

    @Test("An action that fails after a server change does not report on the new server")
    func serverChangeDuringAction() async throws {
        let gate = SessionGate()
        let transport = SessionTransport { request in
            if request.url?.path == "/api/v2/torrents/stop" {
                await gate.wait()
                return (500, "", [:])
            }
            return (200, "[]", [:])
        }
        let server = makeServer(transport)
        server.follow(ServerProfile(host: "first.local"), pollsAutomatically: false)
        server.start(.pause, on: [target], in: server.serverSession)
        while transport.requests.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        #expect(server.pendingHashes == ["target"])

        server.follow(ServerProfile(host: "second.local"), pollsAutomatically: false)
        #expect(server.pendingHashes.isEmpty)
        gate.open()
        try await Task.sleep(for: .milliseconds(50))
        #expect(server.actionError == nil)
        #expect(server.pendingHashes.isEmpty)
        #expect(transport.requests.count == 1)
    }

    private func finish(_ server: ActiveServer) async throws {
        for _ in 0..<2000 {
            try await Task.sleep(for: .milliseconds(1))
            if server.pendingHashes.isEmpty { return }
        }
        Issue.record("The action did not finish")
    }
}
