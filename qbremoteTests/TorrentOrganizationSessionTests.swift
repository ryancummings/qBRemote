import Foundation
import Testing
@testable import qbremote

@MainActor
struct TorrentOrganizationSessionTests {
    private func activeServer(transport: SessionTransport, password: String? = nil) -> ActiveServer {
        let profile = ServerProfile(host: "selected.local")
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = password
        let server = ActiveServer(sessionFactory: QBServerSessionFactory(makeService: { url, allowUntrustedSSL in
            QBittorrentAPIService(baseURL: url, allowUntrustedSSL: allowUntrustedSSL, transport: transport)
        }, credentials: credentials))
        server.follow(profile, pollsAutomatically: false)
        return server
    }

    @Test("Edit sheets recover once and expose submission outcomes", arguments: [200, 403, 500])
    func submissions(retryStatus: Int) async throws {
        var counts: [String: Int] = [:]
        let transport = SessionTransport { request in
            #expect(request.url?.host == "selected.local")
            let path = try #require(request.url?.path)
            if path == "/api/v2/auth/login" { return (200, "Ok.", ["Set-Cookie": "SID=fresh; Path=/"]) }
            guard ["setLocation", "setCategory", "addTags", "removeTags"].contains(request.url?.lastPathComponent) else {
                return (200, "[]", [:])
            }
            counts[path, default: 0] += 1
            return (counts[path] == 1 ? 401 : retryStatus, "", [:])
        }
        let server = activeServer(transport: transport, password: "secret")
        var edit = TagEdit(tags: ["old", "kept"])
        edit.remove("old")
        edit.add(" new ")
        #expect(edit.action == .changeTags(adding: ["new"], removing: ["old"]))

        for action in [.move(to: "/new"), .setCategory(""), edit.action] as [TorrentAction] {
            let editor = TorrentEditor(activeServer: server, session: server.serverSession, torrentHash: "hash")
            #expect(editor.state == .idle)
            await editor.submit(action)
            if retryStatus == 200 {
                #expect(editor.state == .success)
            } else {
                guard case .failure(let message) = editor.state else { Issue.record("\(action) should fail"); return }
                #expect(!message.isEmpty)
            }
            // The sheet shows its own failure, so the list must not repeat it.
            #expect(server.actionError == nil)
        }
        #expect(counts["/api/v2/torrents/setLocation"] == 2)
        #expect(counts["/api/v2/torrents/setCategory"] == 2)
        #expect(counts["/api/v2/torrents/addTags"] == 2)
        #expect(counts["/api/v2/torrents/removeTags"] == (retryStatus == 200 ? 2 : nil))
        let bodies = transport.requests.compactMap { $0.httpBody.flatMap { String(data: $0, encoding: .utf8) } }
        #expect(bodies.contains("hashes=hash&location=%2Fnew"))
        #expect(bodies.contains("hashes=hash&category="))
        #expect(bodies.contains("hashes=hash&tags=new"))
        #expect(bodies.contains("hashes=hash&tags=old") == (retryStatus == 200))
    }

    @Test("Setting a category creates it first, also when it exists", arguments: [200, 409])
    func newCategory(createStatus: Int) async {
        let transport = SessionTransport { request in
            (request.url?.lastPathComponent == "createCategory" ? createStatus : 200, "[]", [:])
        }
        let server = activeServer(transport: transport)
        let editor = TorrentEditor(activeServer: server, session: server.serverSession, torrentHash: "hash")
        await editor.submit(.setCategory("New One"))
        #expect(editor.state == .success)
        let changes = transport.requests.filter { $0.httpMethod == "POST" }
        #expect(changes.map { $0.url?.lastPathComponent } == ["createCategory", "setCategory"])
        #expect(changes.first?.httpBody == Data("category=New%20One&savePath=".utf8))
    }

    @Test("Unchanged tags send no request")
    func unchangedTags() {
        var edit = TagEdit(tags: ["kept"])
        edit.add("  ")
        edit.add("kept")
        #expect(edit.action.operations(for: "hash").isEmpty)
    }

    @Test("An edit without a server fails")
    func noServer() async {
        let editor = TorrentEditor(activeServer: ActiveServer(), session: nil, torrentHash: "hash")
        await editor.submit(.setCategory("x"))
        #expect(editor.state == .failure("No active server connection."))
    }

    @Test("Tag suggestions recover from authentication rejection", arguments: [401, 403])
    func tagSuggestionRecovery(status: Int) async throws {
        var reads = 0
        let transport = SessionTransport { request in
            if request.url?.path == "/api/v2/auth/login" {
                return (200, "Ok.", ["Set-Cookie": "SID=fresh; Path=/"])
            }
            reads += 1
            return reads == 1 ? (status, "", [:]) : (200, "[\"restored\"]", [:])
        }
        let server = activeServer(transport: transport, password: "secret")
        let editor = TorrentEditor(activeServer: server, session: server.serverSession, torrentHash: "hash")
        await editor.loadSuggestions(TorrentSuggestions.tags)
        #expect(editor.suggestions == ["restored"])
        #expect(reads == 2)
        #expect(server.connectionStatus == .connected)
    }

    @Test("Suggestions log in once when the login is rejected")
    func rejectedSuggestions() async throws {
        let transport = SessionTransport { request in
            request.url?.path == "/api/v2/auth/login" ? (200, "Fails.", [:]) : (403, "", [:])
        }
        let session = try #require(activeServer(transport: transport, password: "wrong").serverSession)
        #expect(await TorrentSuggestions.savePaths(from: session).isEmpty)
        #expect(await TorrentSuggestions.categories(from: session).isEmpty)
        #expect(await TorrentSuggestions.tags(from: session).isEmpty)
        #expect(transport.requests.filter { $0.url?.path == "/api/v2/auth/login" }.count == 1)
    }

    @Test("Suggestions are sorted and unique, and empty when the server fails")
    func suggestions() async throws {
        let transport = SessionTransport { request in
            switch request.url?.path {
            case "/api/v2/app/defaultSavePath": return (200, "/Zulu", [:])
            case "/api/v2/torrents/categories":
                return (200, "{\"Beta\":{\"name\":\"Beta\",\"save_path\":\"/alpha\"},\"alpha\":{\"name\":\"alpha\",\"save_path\":\"/Zulu\"}}", [:])
            case "/api/v2/torrents/tags": return (200, "[\"Zulu\",\"alpha\"]", [:])
            default: return (200, "[]", [:])
            }
        }
        let session = try #require(activeServer(transport: transport).serverSession)
        #expect(await TorrentSuggestions.savePaths(from: session) == ["/alpha", "/Zulu"])
        #expect(await TorrentSuggestions.categories(from: session) == ["alpha", "Beta"])
        #expect(await TorrentSuggestions.tags(from: session) == ["alpha", "Zulu"])
        transport.handler = { _ in (500, "", [:]) }
        #expect(await TorrentSuggestions.savePaths(from: session).isEmpty)
        #expect(await TorrentSuggestions.categories(from: session).isEmpty)
        #expect(await TorrentSuggestions.tags(from: session).isEmpty)
    }

    @Test("Typed text puts matching suggestions first")
    func ranking() {
        let paths = ["/archive", "/Movies", "/tv"]
        #expect(TorrentSuggestions.ranked(paths, matching: "") == paths)
        #expect(TorrentSuggestions.ranked(paths, matching: "mov") == ["/Movies", "/archive", "/tv"])
    }

    @Test("A torrent's tags ignore spaces, repeats, and empty names")
    func tagParsing() {
        var torrent = Torrent(hash: "hash", name: "Name", state: .downloading, progress: 0, size: 1)
        torrent.tags = " old, old, kept, "
        #expect(torrent.tagSet == ["old", "kept"])
    }
}
