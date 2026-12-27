import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import qbremote

@MainActor
struct ActiveServerTests {
    private let statsJSON = "{\"dl_info_speed\":12,\"up_info_speed\":3,\"dl_info_data\":100,\"up_info_data\":20}"

    // MARK: - Refresh

    @Test("The first refresh works with an expired cookie", arguments: [
        (200, "Ok.", "SID=fresh"), (204, "", "QBT_SID_8080=fresh")
    ])
    func refresh(status: Int, body: String, cookie: String) async throws {
        let profile = ServerProfile(host: "localhost")
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "test-password"
        credentials.cookies[profile.id] = "expired"
        var logins = 0
        let transport = SessionTransport { request in
            if request.url?.path == "/api/v2/auth/login" {
                logins += 1
                return (status, body, ["Set-Cookie": "\(cookie); Path=/"])
            }
            guard request.value(forHTTPHeaderField: "Cookie") == cookie else { return (403, "", [:]) }
            return reply(to: request)
        }
        let server = makeServer(transport, credentials)
        server.follow(profile, pollsAutomatically: false)
        await server.refresh()
        #expect(logins == 1)
        #expect(server.torrents.isEmpty)
        #expect(server.stats?.downloadSpeed == 12)
        #expect(server.lastUpdated != nil)
        #expect(server.error == nil)
        #expect(server.connectionStatus == .connected)
        transport.handler = { _ in (500, "", [:]) }
        await server.refresh()
        #expect(server.error != nil)
        #expect(server.connectionStatus == .connected)
        #expect(server.stats?.downloadSpeed == 12)
    }

    @Test("Only the first load of an empty server shows the loading state")
    func loadingState() async {
        let transport = SessionTransport { request in reply(to: request) }
        let server = makeServer(transport)
        var states: [Bool] = []
        transport.handler = { request in
            states.append(server.isLoading)
            return reply(to: request)
        }
        server.follow(ServerProfile(host: "localhost"), pollsAutomatically: false)
        await server.refresh()
        await server.refresh()
        #expect(states == [true, true, false, false])
        #expect(!server.isLoading)
    }

    // MARK: - Polling

    @Test("A startup transport error does not trigger password login")
    func startupTransportError() async {
        let profile = ServerProfile(host: "localhost")
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "secret"
        let transport = SessionTransport { _ in throw URLError(.timedOut) }
        let server = makeServer(transport, credentials)
        server.follow(profile, pollsAutomatically: false)
        await server.refresh()
        #expect(transport.requests.map { $0.url?.path } == ["/api/v2/torrents/info"])
        #expect(server.error != nil)
        #expect(!server.isLoading)
        if case .error = server.connectionStatus {} else { Issue.record("Expected a failed connection") }
    }

    @Test("Polling recovers by itself after the login endpoint was unavailable")
    func loginOutage() async throws {
        let profile = fastProfile()
        let credentials = MemorySessionCredentials()
        credentials.cookies[profile.id] = "expired"
        credentials.passwords[profile.id] = "secret"
        var logins = 0
        let transport = SessionTransport { request in
            if request.url?.path == "/api/v2/auth/login" {
                logins += 1
                return logins <= 2 ? (503, "", [:]) : (200, "Ok.", ["Set-Cookie": "SID=fresh; Path=/"])
            }
            guard request.value(forHTTPHeaderField: "Cookie") == "SID=fresh" else { return (403, "", [:]) }
            return reply(to: request)
        }
        let server = makeServer(transport, credentials)
        server.follow(profile)
        try await eventually { server.lastUpdated != nil }
        #expect(logins == 3)
        #expect(server.error == nil)
        #expect(server.connectionStatus == .connected)
    }

    @Test("Polling continues after a network failure and recovers by itself")
    func networkFailure() async throws {
        var attempts = 0
        let transport = SessionTransport { request in
            attempts += 1
            if attempts <= 4 { throw URLError(.timedOut) }
            return reply(to: request)
        }
        let server = makeServer(transport)
        server.follow(fastProfile())
        try await eventually { server.error != nil }
        try await eventually { server.lastUpdated != nil }
        #expect(server.error == nil)
        #expect(server.connectionStatus == .connected)
    }

    @Test("A rejected login stops polling until a retry, which resumes it")
    func rejectedLogin() async throws {
        let profile = fastProfile()
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "wrong"
        var logins = 0
        let transport = SessionTransport { request in
            guard request.url?.path == "/api/v2/auth/login" else { return (403, "", [:]) }
            logins += 1
            return (200, "Fails.", [:])
        }
        let server = makeServer(transport, credentials)
        server.follow(profile)
        try await eventually { server.error != nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(logins == 1)
        // The torrents request and one login. A stats request would log in again.
        #expect(transport.requests.count == 2)

        // A brief interruption is not a retry. Reopening the app is.
        server.scenePhaseChanged(to: .inactive)
        server.scenePhaseChanged(to: .active)
        try await Task.sleep(for: .milliseconds(100))
        #expect(logins == 1)
        server.scenePhaseChanged(to: .background)
        server.scenePhaseChanged(to: .active)
        try await eventually { logins == 2 }

        transport.handler = { request in reply(to: request) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.error != nil)
        let requests = transport.requests.count
        server.retry()
        try await eventually { transport.requests.count >= requests + 6 }
        #expect(server.error == nil)
        #expect(server.connectionStatus == .connected)
    }

    @Test("A retry that ends in a network failure keeps trying until the server answers")
    func retryDuringOutage() async throws {
        let transport = SessionTransport { _ in (403, "", [:]) }
        let server = makeServer(transport)
        server.follow(fastProfile())
        try await eventually { server.serverSession?.isLoginRejected == true }
        var attempts = 0
        transport.handler = { request in
            attempts += 1
            if attempts <= 3 { throw URLError(.timedOut) }
            return reply(to: request)
        }
        server.retry()
        try await eventually { server.lastUpdated != nil }
        #expect(server.error == nil)
        #expect(server.serverSession?.isLoginRejected == false)
    }

    @Test("An operation that stays forbidden after a good login does not stop polling")
    func forbiddenOperation() async throws {
        let profile = fastProfile()
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "secret"
        let transport = SessionTransport { request in
            switch request.url?.lastPathComponent {
            case "login":       return (200, "Ok.", ["Set-Cookie": "SID=fresh; Path=/"])
            case "setLocation": return (403, "", [:])
            default:            return reply(to: request)
            }
        }
        let server = makeServer(transport, credentials)
        server.follow(profile)
        try await eventually { server.lastUpdated != nil }
        let editor = TorrentEditor(activeServer: server, session: server.serverSession, hashes: ["hash"])
        await editor.submit(.move(to: "/protected"))
        guard case .failure = editor.state else { Issue.record("The move should fail"); return }
        #expect(server.serverSession?.isLoginRejected == false)
        let requests = transport.requests.count
        try await eventually { transport.requests.count >= requests + 6 }
        try await eventually { server.connectionStatus == .connected && server.error == nil }
    }

    @Test("A refresh that stays forbidden after a good login waits for a retry")
    func forbiddenRefresh() async throws {
        let profile = fastProfile()
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "secret"
        var logins = 0
        let transport = SessionTransport { request in
            guard request.url?.lastPathComponent == "login" else { return (403, "", [:]) }
            logins += 1
            return (200, "Ok.", ["Set-Cookie": "SID=fresh; Path=/"])
        }
        let server = makeServer(transport, credentials)
        server.follow(profile)
        try await eventually { server.error != nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(logins == 1)
        transport.handler = { request in reply(to: request) }
        server.retry()
        let requests = transport.requests.count
        try await eventually { transport.requests.count >= requests + 6 }
        #expect(server.error == nil)
    }

    @Test("A rejected login counts even when its refresh was cancelled", arguments: [false, true])
    func cancelledRejection(afterRetry: Bool) async throws {
        let started = SessionGate()
        let finish = SessionGate()
        let profile = fastProfile()
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "wrong"
        var logins = 0
        let transport = SessionTransport { request in
            guard request.url?.path == "/api/v2/auth/login" else { return (403, "", [:]) }
            logins += 1
            started.open()
            await finish.wait()
            return (200, "Fails.", [:])
        }
        let server = makeServer(transport, credentials)
        server.follow(profile)
        if afterRetry { server.retry() }
        await started.wait()
        server.scenePhaseChanged(to: .inactive)
        finish.open()
        try await eventually { server.serverSession?.isLoginRejected == true }
        server.scenePhaseChanged(to: .active)
        try await eventually { server.error != nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(logins == 1)
    }

    @Test("A login rejected in the background leaves the reopen its one retry", arguments: [false, true], [false, true])
    func backgroundRejection(afterRetry: Bool, reopensFirst: Bool) async throws {
        let started = SessionGate()
        let finish = SessionGate()
        let profile = fastProfile()
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "wrong"
        var logins = 0
        let transport = SessionTransport { request in
            guard request.url?.path == "/api/v2/auth/login" else { return (403, "", [:]) }
            logins += 1
            started.open()
            await finish.wait()
            return (200, "Fails.", [:])
        }
        let server = makeServer(transport, credentials)
        server.follow(profile)
        if afterRetry { server.retry() }
        await started.wait()
        server.scenePhaseChanged(to: .background)
        if reopensFirst {
            // The answer can arrive only after the reopen, whose refresh then waits for the old login.
            server.scenePhaseChanged(to: .active)
            try await Task.sleep(for: .milliseconds(50))
            #expect(logins == 1)
            finish.open()
        } else {
            finish.open()
            try await eventually { server.serverSession?.isLoginRejected == true }
            // Let the cancelled refresh end before the app reopens.
            try await Task.sleep(for: .milliseconds(50))
            #expect(logins == 1)
            server.scenePhaseChanged(to: .active)
        }
        try await eventually { logins == 2 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(logins == 2)
    }

    @Test("A torrent action that outlasts a background rejection leaves the reopen its one retry", arguments: [false, true])
    func backgroundRejectionDuringAction(reopensFirst: Bool) async throws {
        let actionStarted = SessionGate()
        let finishAction = SessionGate()
        let loginStarted = SessionGate()
        let finishLogin = SessionGate()
        let profile = fastProfile()
        let credentials = MemorySessionCredentials()
        credentials.cookies[profile.id] = "saved"
        credentials.passwords[profile.id] = "wrong"
        var isExpired = false
        var logins = 0
        let transport = SessionTransport { request in
            switch request.url?.lastPathComponent {
            case "setLocation":
                actionStarted.open()
                await finishAction.wait()
                return (500, "", [:])
            case "login":
                logins += 1
                loginStarted.open()
                await finishLogin.wait()
                return (200, "Fails.", [:])
            default:
                return isExpired ? (403, "", [:]) : reply(to: request)
            }
        }
        let server = makeServer(transport, credentials)
        server.follow(profile)
        try await eventually { server.lastUpdated != nil }
        let action = Task { try? await server.perform(.move(to: "/new"), on: ["hash"], in: server.serverSession) }
        await actionStarted.wait()
        isExpired = true
        await loginStarted.wait()
        server.scenePhaseChanged(to: .background)
        finishLogin.open()
        try await eventually { server.serverSession?.isLoginRejected == true }
        try await Task.sleep(for: .milliseconds(50))

        // Neither the refresh after the action nor the shared old rejection may use up the retry.
        if reopensFirst { server.scenePhaseChanged(to: .active) } else { finishAction.open() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(logins == 1)
        if reopensFirst { finishAction.open() } else { server.scenePhaseChanged(to: .active) }
        try await eventually { logins == 2 }
        await action.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(logins == 2)
    }

    @Test("A login that another workflow starts after the reopen uses up the retry when it is rejected")
    func sharedLoginAfterReopen() async throws {
        let loginStarted = SessionGate()
        let finishLogin = SessionGate()
        let profile = fastProfile()
        let credentials = MemorySessionCredentials()
        credentials.cookies[profile.id] = "saved"
        credentials.passwords[profile.id] = "wrong"
        let transport = SessionTransport { request in reply(to: request) }
        let server = makeServer(transport, credentials)
        server.follow(profile)
        try await eventually { server.lastUpdated != nil }

        server.scenePhaseChanged(to: .background)
        var logins = 0
        transport.handler = { request in
            if request.url?.lastPathComponent == "login" {
                logins += 1
                loginStarted.open()
                await finishLogin.wait()
                return (200, "Fails.", [:])
            }
            if request.url?.path == "/api/v2/torrents/info", logins == 0 { throw URLError(.timedOut) }
            return (403, "", [:])
        }
        server.scenePhaseChanged(to: .active)
        try await eventually { server.error != nil }
        let suggestion = Task { await server.serverSession?.runUnlessRejected(.defaultSavePath) }
        await loginStarted.wait()
        // Let the next poll join that login.
        try await Task.sleep(for: .milliseconds(50))
        finishLogin.open()
        _ = await suggestion.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(logins == 1)
    }

    @Test("A login that another workflow finds rejected also stops polling")
    func rejectedLoginInSheet() async throws {
        let profile = ServerProfile(host: "localhost", pollingInterval: 0.2)
        let credentials = MemorySessionCredentials()
        credentials.cookies[profile.id] = "saved"
        credentials.passwords[profile.id] = "wrong"
        let transport = SessionTransport { request in reply(to: request) }
        let server = makeServer(transport, credentials)
        server.follow(profile)
        try await eventually { server.lastUpdated != nil }
        var logins = 0
        transport.handler = { request in
            guard request.url?.path == "/api/v2/auth/login" else { return (403, "", [:]) }
            logins += 1
            return (200, "Fails.", [:])
        }
        let editor = TorrentEditor(activeServer: server, session: server.serverSession, hashes: ["hash"])
        await editor.submit(.move(to: "/new"))
        #expect(logins == 1)
        // The next poll shows the error without a request.
        try await eventually { server.error != nil }
        try await Task.sleep(for: .milliseconds(300))
        #expect(logins == 1)
        await server.refreshAutomatically()
        #expect(logins == 1)
        server.retry()
        try await eventually { logins == 2 }
    }

    @Test("A manual refresh that gets through resumes polling after a rejected login")
    func manualRefreshResumes() async throws {
        let transport = SessionTransport { _ in (403, "", [:]) }
        let server = makeServer(transport)
        server.follow(fastProfile())
        try await eventually { server.error != nil }
        transport.handler = { request in reply(to: request) }
        let requests = transport.requests.count
        await server.refresh()
        try await eventually { transport.requests.count >= requests + 6 }
        #expect(server.error == nil)
    }

    @Test("Polling pauses while the app is not active")
    func scenePhase() async throws {
        let transport = SessionTransport { request in reply(to: request) }
        let server = makeServer(transport)
        server.follow(fastProfile())
        try await eventually { server.lastUpdated != nil }
        server.scenePhaseChanged(to: .background)
        try await Task.sleep(for: .milliseconds(50))
        let requests = transport.requests.count
        try await Task.sleep(for: .milliseconds(100))
        #expect(transport.requests.count == requests)
        server.scenePhaseChanged(to: .active)
        try await eventually { transport.requests.count > requests }
    }

    // MARK: - Following

    @Test("Switching servers clears the previous server's error and data")
    func switchClearsError() async {
        let transport = SessionTransport { request in
            if request.url?.host == "bad.local" { throw URLError(.cannotConnectToHost) }
            return reply(to: request)
        }
        let server = makeServer(transport)
        server.follow(ServerProfile(host: "bad.local"), pollsAutomatically: false)
        await server.refresh()
        #expect(server.error != nil)
        let next = ServerProfile(name: "Next", host: "good.local")
        server.follow(next, pollsAutomatically: false)
        #expect(server.error == nil)
        #expect(server.connectionStatus == .connecting)
        #expect(server.name == "Next")
        #expect(server.profileID == next.id)
        server.follow(nil)
        #expect(server.profileID == nil)
        #expect(server.serverSession == nil)
        #expect(server.name.isEmpty)
    }

    @Test("Following an unchanged profile keeps its session, and an edit replaces it")
    func followIsIdempotent() {
        let server = makeServer(SessionTransport { request in reply(to: request) })
        let profile = ServerProfile(host: "localhost")
        server.follow(profile, pollsAutomatically: false)
        let session = server.serverSession
        server.follow(profile, pollsAutomatically: false)
        #expect(server.serverSession === session)
        profile.lastUpdated = .now.addingTimeInterval(1)
        server.follow(profile, pollsAutomatically: false)
        #expect(server.serverSession !== session)
    }

    @Test("A previous server's delayed refresh does not overwrite the active server")
    func delayedRefresh() async {
        let started = SessionGate()
        let finish = SessionGate()
        let transport = SessionTransport { request in
            started.open()
            await finish.wait()
            return reply(to: request)
        }
        let server = makeServer(transport)
        server.follow(ServerProfile(host: "old.local"), pollsAutomatically: false)
        let refresh = Task { await server.refresh() }
        await started.wait()
        let next = ServerProfile(host: "new.local")
        server.follow(next, pollsAutomatically: false)
        finish.open()
        await refresh.value
        #expect(server.profileID == next.id)
        #expect(server.stats == nil)
        #expect(server.lastUpdated == nil)
        #expect(server.connectionStatus == .connecting)
    }

    @Test("Selecting a server marks only that profile active, and selecting it again retries")
    func selection() async throws {
        let container = try ModelContainer(for: ServerProfile.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let first = ServerProfile(host: "first.local")
        let second = ServerProfile(host: "second.local")
        container.mainContext.insert(first)
        container.mainContext.insert(second)
        let profiles = [first, second]
        #expect(ActiveServer.profile(in: profiles) === first)
        #expect(ActiveServer.profile(in: []) == nil)

        let transport = SessionTransport { _ in (403, "", [:]) }
        let server = makeServer(transport)
        server.select(second, in: profiles, context: container.mainContext)
        #expect(!first.isActive && second.isActive)
        #expect(ActiveServer.profile(in: profiles) === second)
        server.follow(second)
        try await eventually { server.error != nil }
        transport.handler = { request in reply(to: request) }
        server.select(second, in: profiles, context: container.mainContext)
        try await eventually { server.connectionStatus == .connected && server.error == nil }
    }

    @Test("After an edit, a delayed refresh does not send the new password to the old host")
    func editDuringRefresh() async {
        let started = SessionGate()
        let finish = SessionGate()
        let profile = ServerProfile(host: "old.local")
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "old"
        let transport = SessionTransport { request in
            started.open()
            await finish.wait()
            return request.url?.path == "/api/v2/transfer/info" ? (403, "", [:]) : reply(to: request)
        }
        let server = makeServer(transport, credentials)
        server.follow(profile, pollsAutomatically: false)
        let refresh = Task { await server.refresh() }
        await started.wait()
        profile.host = "new.local"
        profile.lastUpdated = .now.addingTimeInterval(1)
        credentials.passwords[profile.id] = "new"
        server.follow(profile, pollsAutomatically: false)
        finish.open()
        await refresh.value
        #expect(transport.requests.map { $0.url?.path } == ["/api/v2/torrents/info"])
        #expect(server.error == nil)
    }

    // MARK: - Helpers

    private func fastProfile() -> ServerProfile {
        ServerProfile(host: "localhost", pollingInterval: 0.01)
    }

    private func makeServer(
        _ transport: SessionTransport, _ credentials: MemorySessionCredentials = MemorySessionCredentials()
    ) -> ActiveServer {
        ActiveServer(sessionFactory: QBServerSessionFactory(makeService: { url, allowUntrustedSSL in
            QBittorrentAPIService(baseURL: url, allowUntrustedSSL: allowUntrustedSSL, transport: transport)
        }, credentials: credentials))
    }

    private func reply(to request: URLRequest) -> (Int, String, [String: String]) {
        (200, request.url?.path == "/api/v2/transfer/info" ? statsJSON : "[]", [:])
    }

    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("The condition did not become true in time")
    }
}
