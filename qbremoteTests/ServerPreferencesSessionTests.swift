import Foundation
import SwiftData
import Testing
@testable import qbremote

@MainActor
struct ServerPreferencesSessionTests {
    private let prefsJSON = "{\"listen_port\":6881,\"web_ui_port\":8080,\"use_https\":false,\"up_limit\":2048,\"dl_limit\":3072,\"alt_up_limit\":4096,\"alt_dl_limit\":5120}"

    @Test("Preference reads and writes recover authentication once", arguments: [false, true], [401, 403])
    func retry(saving: Bool, status: Int) async throws {
        let profile = ServerProfile(host: "selected.local", port: 8080)
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "secret"
        credentials.cookies[profile.id] = "saved"
        var attempts = 0
        var logins = 0
        let target = saving ? "setPreferences" : "preferences"
        let transport = SessionTransport { request in
            #expect(request.url?.host == "selected.local")
            if request.url?.lastPathComponent == "login" {
                logins += 1
                return (200, "Ok.", ["Set-Cookie": "SID=fresh; Path=/"])
            }
            if request.url?.lastPathComponent == target {
                attempts += 1
                if attempts == 1 { return (status, "", [:]) }
            }
            return (200, prefsJSON, [:])
        }
        let (viewModel, container) = try makeViewModel(profile, transport, credentials: credentials)
        defer { withExtendedLifetime(container) {} }
        await viewModel.loadPreferences()
        if saving {
            viewModel.draft?.uploadLimit = "9"
            #expect(await viewModel.savePreferences())
        }
        #expect(attempts == 2)
        #expect(logins == 1)
        #expect(viewModel.connectionStatus == .connected)
        #expect(!viewModel.showError)
        #expect(!viewModel.isLoading && !viewModel.isSaving)
        #expect(viewModel.draft?.uploadLimit == (saving ? "9" : "2"))
        #expect(viewModel.draft?.downloadLimit == "3")
        #expect(viewModel.draft?.altUploadLimit == "4")
        #expect(viewModel.draft?.altDownloadLimit == "5")
    }

    @Test("Saving converts limits and signals reconnect for either port or HTTPS changes", arguments: [false, true])
    func conversionsAndReconnect(changeHTTPS: Bool) async throws {
        let profile = ServerProfile(host: "localhost", port: 8080)
        let oldUpdated = Date(timeIntervalSince1970: 10)
        profile.lastUpdated = oldUpdated
        var saved: ServerPreferences?
        let transport = SessionTransport { request in
            if request.url?.lastPathComponent == "setPreferences" {
                let body = try #require(String(data: request.httpBody ?? Data(), encoding: .utf8))
                let json = try #require(String(body.dropFirst("json=".count)).removingPercentEncoding)
                saved = try JSONDecoder().decode(ServerPreferences.self, from: Data(json.utf8))
                return (200, "", [:])
            }
            return (200, prefsJSON, [:])
        }
        let (viewModel, container) = try makeViewModel(profile, transport)
        defer { withExtendedLifetime(container) {} }
        await viewModel.loadPreferences()
        #expect(!viewModel.hasConnectionSettingsChanged)
        if changeHTTPS { viewModel.draft?.values.use_https = true } else { viewModel.draft?.webUIPort = "9090" }
        #expect(viewModel.hasConnectionSettingsChanged)
        viewModel.draft?.uploadLimit = "7"
        viewModel.draft?.downloadLimit = "8"
        viewModel.draft?.altUploadLimit = "9"
        viewModel.draft?.altDownloadLimit = "10"
        #expect(await viewModel.savePreferences())
        #expect(saved?.up_limit == 7168)
        #expect(saved?.dl_limit == 8192)
        #expect(saved?.alt_up_limit == 9216)
        #expect(saved?.alt_dl_limit == 10240)
        #expect(saved?.listen_port == nil)
        #expect(saved?.web_ui_port == (changeHTTPS ? nil : 9090))
        #expect(saved?.use_https == (changeHTTPS ? true : nil))
        #expect(profile.port == (changeHTTPS ? 8080 : 9090))
        #expect(profile.useHTTPS == changeHTTPS)
        #expect(profile.lastUpdated > oldUpdated)
    }

    @Test("Preference failures have bounded retries and preserve the profile",
          arguments: [false, true], [401, 403, 500, -1])
    func failure(saving: Bool, status: Int) async throws {
        let profile = ServerProfile(host: "localhost", port: 8080)
        let credentials = MemorySessionCredentials()
        credentials.passwords[profile.id] = "secret"
        let transport = SessionTransport { _ in (200, prefsJSON, [:]) }
        let (viewModel, container) = try makeViewModel(profile, transport, credentials: credentials)
        defer { withExtendedLifetime(container) {} }
        await viewModel.loadPreferences()
        viewModel.draft?.webUIPort = "9090"
        let oldUpdated = profile.lastUpdated
        var attempts = 0
        var logins = 0
        transport.handler = { request in
            if request.url?.lastPathComponent == "login" {
                logins += 1
                return (200, "Ok.", ["Set-Cookie": "SID=fresh; Path=/"])
            }
            attempts += 1
            if status == -1 { throw URLError(.timedOut) }
            return (status, "", [:])
        }
        if saving { #expect(await !viewModel.savePreferences()) } else { await viewModel.loadPreferences() }
        #expect(attempts == ((status == 401 || status == 403) ? 2 : 1))
        #expect(logins == ((status == 401 || status == 403) ? 1 : 0))
        #expect(viewModel.showError)
        #expect(profile.port == 8080)
        #expect(profile.lastUpdated == oldUpdated)
        #expect(!viewModel.isLoading && !viewModel.isSaving)
        if status == 500 {
            #expect(viewModel.connectionStatus == .connected)
        } else if case .error = viewModel.connectionStatus {} else {
            Issue.record("Expected failed connection")
        }
    }

    @Test("A save sends only the changed settings, and nothing when nothing changed")
    func onlyChanges() async throws {
        let json = "{\"listen_port\":6881,\"web_ui_port\":8080,\"dl_limit\":1000000,\"up_limit\":1000000,\"dht\":true,\"pex\":true}"
        var bodies: [String] = []
        let transport = SessionTransport { request in
            guard request.url?.lastPathComponent == "setPreferences" else { return (200, json, [:]) }
            bodies.append(String(data: request.httpBody ?? Data(), encoding: .utf8)?.removingPercentEncoding ?? "")
            return (200, "", [:])
        }
        let (viewModel, container) = try makeViewModel(ServerProfile(host: "localhost"), transport)
        defer { withExtendedLifetime(container) {} }
        await viewModel.loadPreferences()
        #expect(await viewModel.savePreferences())
        #expect(bodies.isEmpty)
        viewModel.draft?.values.dht = false
        #expect(await viewModel.savePreferences())
        // The limits are not whole KB/s, so sending them would change them.
        #expect(bodies == ["json={\"dht\":false}"])
        #expect(await viewModel.savePreferences())
        #expect(bodies.count == 1)
        viewModel.draft?.downloadLimit = ""
        #expect(await viewModel.savePreferences())
        #expect(bodies.last == "json={\"dl_limit\":0}")
    }

    @Test("An invalid port or limit is reported and never sent", arguments: ["", "0", "65536", "80a"])
    func invalidPort(port: String) async throws {
        let transport = SessionTransport { _ in (200, prefsJSON, [:]) }
        let profile = ServerProfile(host: "localhost", port: 8080)
        let (viewModel, container) = try makeViewModel(profile, transport)
        defer { withExtendedLifetime(container) {} }
        await viewModel.loadPreferences()
        #expect(viewModel.validate())
        viewModel.draft?.webUIPort = port
        #expect(!viewModel.validate())
        #expect(viewModel.showError)
        #expect(viewModel.errorMessage.contains("Web UI Port"))
        #expect(await !viewModel.savePreferences())
        viewModel.draft?.webUIPort = "8080"
        viewModel.draft?.uploadLimit = "99999999999999999999"
        #expect(!viewModel.validate())
        #expect(transport.requests.count == 1)
        #expect(profile.port == 8080)
    }

    @Test("Settings use the names of the qBittorrent Web API")
    func settingNames() throws {
        let json = "{\"incomplete_files_ext\":true,\"lsd\":true,\"scheduler_days\":3}"
        let preferences = try JSONDecoder().decode(ServerPreferences.self, from: Data(json.utf8))
        #expect(preferences == ServerPreferences(schedule_days: 3, lpd: true, append_extension: true))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(data: try encoder.encode(preferences), encoding: .utf8) == json)
    }

    @Test("A change of only the hour or the minute sends both", arguments: [true, false])
    func scheduleTime(changeHour: Bool) throws {
        var draft = ServerPreferencesDraft(ServerPreferences(
            schedule_from_hour: 8, schedule_from_min: 0, schedule_to_hour: 20, schedule_to_min: 30
        ))
        if changeHour { draft.values.schedule_from_hour = 9 } else { draft.values.schedule_to_min = 45 }
        #expect(try draft.changes() == (changeHour
            ? ServerPreferences(schedule_from_hour: 9, schedule_from_min: 0)
            : ServerPreferences(schedule_to_hour: 20, schedule_to_min: 45)))
    }

    @Test("An HTTPS change writes the port of a profile that had none", arguments: [false, true])
    func impliedPort(usedHTTPS: Bool) async throws {
        let json = "{\"web_ui_port\":\(usedHTTPS ? 443 : 80),\"use_https\":\(usedHTTPS)}"
        let transport = SessionTransport { _ in (200, json, [:]) }
        let profile = ServerProfile(host: "localhost", port: nil, useHTTPS: usedHTTPS)
        let (viewModel, container) = try makeViewModel(profile, transport)
        defer { withExtendedLifetime(container) {} }
        await viewModel.loadPreferences()
        #expect(viewModel.isDirectConnection)
        viewModel.draft?.values.use_https = !usedHTTPS
        #expect(await viewModel.savePreferences())
        #expect(profile.port == (usedHTTPS ? 443 : 80))
        #expect(profile.useHTTPS == !usedHTTPS)
    }

    @Test("A server behind a reverse proxy keeps its saved address", arguments: [true, false])
    func reverseProxy(proxyUsesHTTPS: Bool) async throws {
        let transport = SessionTransport { _ in (200, prefsJSON, [:]) }
        let profile = ServerProfile(host: "proxy.example.com", port: nil, useHTTPS: proxyUsesHTTPS, lastUpdated: .distantPast)
        let (viewModel, container) = try makeViewModel(profile, transport)
        defer { withExtendedLifetime(container) {} }
        await viewModel.loadPreferences()
        viewModel.draft?.webUIPort = "9090"
        viewModel.draft?.values.use_https = true
        #expect(viewModel.hasConnectionSettingsChanged)
        #expect(await viewModel.savePreferences())
        #expect(profile.port == nil)
        #expect(profile.useHTTPS == proxyUsesHTTPS)
        #expect(profile.lastUpdated == .distantPast)
    }

    @Test("A followed address change clears the old cookie and keeps the password")
    func credentials() async throws {
        let transport = SessionTransport { _ in (200, prefsJSON, [:]) }
        let profile = ServerProfile(host: "localhost", port: 8080)
        let saved = DraftTestCredentials()
        saved.passwords[profile.id] = "secret"
        saved.cookies[profile.id] = "stale"
        let (viewModel, container) = try makeViewModel(profile, transport, savedCredentials: saved)
        defer { withExtendedLifetime(container) {} }
        await viewModel.loadPreferences()
        viewModel.draft?.webUIPort = "9090"
        #expect(await viewModel.savePreferences())
        #expect(profile.port == 9090)
        #expect(saved.passwords[profile.id] == "secret")
        #expect(saved.cookies[profile.id] == nil)

        // A failed profile save must say so and keep the old address.
        viewModel.draft?.webUIPort = "7070"
        saved.failNextWrite = true
        #expect(await !viewModel.savePreferences())
        #expect(viewModel.errorMessage.contains("could not update its saved address"))
        #expect(profile.port == 9090)
        #expect(saved.passwords[profile.id] == "secret")
    }

    private func makeViewModel(
        _ profile: ServerProfile, _ transport: SessionTransport,
        credentials: MemorySessionCredentials = MemorySessionCredentials(),
        savedCredentials: DraftTestCredentials = DraftTestCredentials()
    ) throws -> (ServerPreferencesViewModel, ModelContainer) {
        let container = try ModelContainer(for: ServerProfile.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.insert(profile)
        let viewModel = ServerPreferencesViewModel()
        viewModel.configure(with: profile, context: container.mainContext, sessionFactory: QBServerSessionFactory(makeService: { url, allowUntrustedSSL in
            QBittorrentAPIService(baseURL: url, allowUntrustedSSL: allowUntrustedSSL, transport: transport)
        }, credentials: credentials), credentials: savedCredentials)
        return (viewModel, container)
    }
}
