//
//  QBittorrentAPIService.swift
//  qbremote
//

import Foundation

// MARK: - Errors

enum QBError: LocalizedError {
    case invalidURL
    case unauthorized
    case forbidden
    case loginFailed(String)
    case torrentNotAdded
    case invalidTorrentFile
    case requestFailed(Int)
    case decodingFailed(String)
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:               return "Invalid server URL. Check the host and port."
        case .unauthorized:             return "Unauthorized (401). Check credentials or reverse proxy headers."
        case .forbidden:                return "Forbidden (403). Session expired, IP banned, or invalid subnet."
        case .loginFailed(let msg):     return "Login failed: \(msg)"
        case .torrentNotAdded:          return "The server did not add the torrent. It may already be in the list."
        case .invalidTorrentFile:       return "The server could not read this torrent file."
        case .requestFailed(let code):  return "Request failed with HTTP \(code)."
        case .decodingFailed(let msg):  return "Failed to parse server response: \(msg)"
        case .networkError(let err):
            if let urlErr = err as? URLError {
                switch urlErr.code {
                case .timedOut:             return "Connection timed out. Is the server reachable?"
                case .cannotConnectToHost:  return "Cannot connect to host. Check IP address and port."
                case .networkConnectionLost: return "Network connection lost."
                case .notConnectedToInternet: return "No internet / network connection."
                case .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .secureConnectionFailed:
                    return "SSL Certificate Error. If using a self-signed certificate, enable 'Allow Untrusted SSL' in server settings."
                default: break
                }
            }
            return "Network error: \(err.localizedDescription)"
        }
    }
}

// MARK: - API Service

@MainActor
final class QBittorrentAPIService: QBSessionAdapter {

    // MARK: - State

    private(set) var baseURL: URL
    /// The value alone for a cookie named `SID`, or `name=value`. See `sessionCookie(in:for:)`.
    private var sessionCookie: String?

    private let transport: any QBittorrentTransport

    // MARK: - Init

    init(
        baseURL: URL,
        allowUntrustedSSL: Bool = false,
        transport: (any QBittorrentTransport)? = nil
    ) {
        self.baseURL = baseURL
        self.transport = transport ?? URLSessionQBittorrentTransport(
            allowUntrustedSSL: allowUntrustedSSL
        )
    }

    // MARK: - Session Cookie Management

    func setSessionCookie(_ cookie: String?) {
        self.sessionCookie = cookie
    }

    // MARK: - Auth

    /// Logs in and returns the session cookie to save, or an empty string if the server sent none.
    func login(username: String, password: String) async throws -> String {
        let url = baseURL.appending(path: "/api/v2/auth/login")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(baseURL.absoluteString, forHTTPHeaderField: "Referer")
        request.httpBody = "username=\(username.urlEncoded)&password=\(password.urlEncoded)"
            .data(using: .utf8)

        let (data, response) = try await performRequest(request, authenticated: false)

        guard let http = response as? HTTPURLResponse else { throw QBError.loginFailed("No HTTP response") }
        if http.statusCode == 401 { throw QBError.loginFailed("Invalid username or password.") }
        if http.statusCode == 403 { throw QBError.loginFailed("IP banned due to failed login attempts") }
        // qBittorrent 5.2 and later answer 204 without a body. Earlier versions answer 200.
        guard http.statusCode == 200 || http.statusCode == 204 else { throw QBError.requestFailed(http.statusCode) }

        if let cookie = Self.sessionCookie(in: http, for: url) {
            self.sessionCookie = cookie
            return cookie
        }
        if http.statusCode == 204 { return "" }

        // Fallback: body might be "Ok." or "Fails."
        let body = String(data: data, encoding: .utf8) ?? ""
        if body.lowercased().contains("ok") {
            // Some older builds don't set SID on default auth – treat as success, no cookie
            return ""
        }
        throw QBError.loginFailed(body)
    }

    func logout() async throws {
        try await postEmpty(path: "/api/v2/auth/logout")
        sessionCookie = nil
    }

    // MARK: - Torrents

    nonisolated struct TorrentCategory: Decodable {
        let name: String
        let savePath: String

        enum CodingKeys: String, CodingKey {
            case name
            case savePath = "save_path"
        }
    }

    func getTorrents(filter: TorrentFilter = .all) async throws -> [Torrent] {
        var components = URLComponents(url: baseURL.appending(path: "/api/v2/torrents/info"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "filter", value: filter.apiValue)]
        let request = try authenticatedGET(url: components.url!)
        let (data, _) = try await performRequest(request)
        return try await decode([Torrent].self, from: data)
    }

    func getGlobalStats() async throws -> GlobalStats {
        let request = try authenticatedGET(url: baseURL.appending(path: "/api/v2/transfer/info"))
        let (data, _) = try await performRequest(request)
        return try await decode(GlobalStats.self, from: data)
    }

    func getDefaultSavePath() async throws -> String {
        let request = try authenticatedGET(url: baseURL.appending(path: "/api/v2/app/defaultSavePath"))
        let (data, _) = try await performRequest(request)
        return String(data: data, encoding: .utf8) ?? ""
    }

    func getTorrentCategories() async throws -> [String: TorrentCategory] {
        let request = try authenticatedGET(url: baseURL.appending(path: "/api/v2/torrents/categories"))
        let (data, _) = try await performRequest(request)
        do {
            return try await decode([String: TorrentCategory].self, from: data)
        } catch {
            // Some versions return an empty array if there are no categories instead of an empty dictionary.
            if let _ = try? await decode([TorrentCategory].self, from: data) {
                return [:]
            }
            throw error
        }
    }

    func getPreferences() async throws -> ServerPreferences {
        let request = try authenticatedGET(url: baseURL.appending(path: "/api/v2/app/preferences"))
        let (data, _) = try await performRequest(request)
        return try await decode(ServerPreferences.self, from: data)
    }

    func setPreferences(_ preferences: ServerPreferences) async throws {
        let encoder = JSONEncoder()
        let jsonData = try encoder.encode(preferences)
        guard let jsonString = String(data: jsonData, encoding: .utf8) else {
            throw QBError.decodingFailed("Failed to encode preferences to string")
        }
        let body = "json=\(jsonString.urlEncoded)"
        try await postForm(path: "/api/v2/app/setPreferences", body: body)
    }

    // MARK: - Add Torrents

    func addTorrentByURL(_ magnetOrURL: String, options: AddTorrentOptions) async throws {
        var body = "urls=\(magnetOrURL.urlEncoded)"
        for field in options.fields { body += "&\(field.name)=\(field.value.urlEncoded)" }
        try await add(formRequest(path: "/api/v2/torrents/add", body: body))
    }

    func addTorrentByData(_ data: Data, filename: String, options: AddTorrentOptions) async throws {
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: baseURL.appending(path: "/api/v2/torrents/add"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(baseURL.absoluteString, forHTTPHeaderField: "Referer")
        addSessionCookie(to: &request)

        var body = Data()
        // torrent file part
        body.append("--\(boundary)\r\n".utf8Data)
        body.append("Content-Disposition: form-data; name=\"torrents\"; filename=\"\(filename)\"\r\n".utf8Data)
        body.append("Content-Type: application/x-bittorrent\r\n\r\n".utf8Data)
        body.append(data)
        body.append("\r\n".utf8Data)
        for field in options.fields {
            body.append("--\(boundary)\r\n".utf8Data)
            body.append("Content-Disposition: form-data; name=\"\(field.name)\"\r\n\r\n".utf8Data)
            body.append("\(field.value)\r\n".utf8Data)
        }
        body.append("--\(boundary)--\r\n".utf8Data)
        request.httpBody = body

        try await add(request)
    }

    /// qBittorrent before 5.2 answers a refused torrent with 200 and "Fails.". Later versions answer 409.
    private func add(_ request: URLRequest) async throws {
        do {
            let (data, _) = try await performRequest(request)
            if String(data: data, encoding: .utf8) == "Fails." { throw QBError.torrentNotAdded }
        } catch QBError.requestFailed(409) {
            throw QBError.torrentNotAdded
        } catch QBError.requestFailed(415) {
            throw QBError.invalidTorrentFile
        }
    }

    // MARK: - Torrent Actions

    func pauseTorrents(hashes: [String]) async throws {
        let body = "hashes=\(hashes.joined(separator: "|"))"
        try await postForm(path: "/api/v2/torrents/stop", body: body)
    }

    func resumeTorrents(hashes: [String]) async throws {
        let body = "hashes=\(hashes.joined(separator: "|"))"
        try await postForm(path: "/api/v2/torrents/start", body: body)
    }

    func deleteTorrents(hashes: [String], deleteFiles: Bool) async throws {
        let body = "hashes=\(hashes.joined(separator: "|"))&deleteFiles=\(deleteFiles ? "true" : "false")"
        try await postForm(path: "/api/v2/torrents/delete", body: body)
    }

    func setTorrentLocation(hashes: [String], location: String) async throws {
        let body = "hashes=\(hashes.joined(separator: "|"))&location=\(location.urlEncoded)"
        try await postForm(path: "/api/v2/torrents/setLocation", body: body)
    }

    func setTorrentCategory(hashes: [String], category: String) async throws {
        let body = "hashes=\(hashes.joined(separator: "|"))&category=\(category.urlEncoded)"
        try await postForm(path: "/api/v2/torrents/setCategory", body: body)
    }

    func createCategory(_ category: String) async throws {
        do {
            try await postForm(path: "/api/v2/torrents/createCategory", body: "category=\(category.urlEncoded)&savePath=")
        } catch QBError.requestFailed(409) {
            // It exists already, or the name is not allowed. Setting it on a torrent then fails.
        }
    }

    func getTorrentTags() async throws -> [String] {
        do {
            let request = try authenticatedGET(url: baseURL.appending(path: "/api/v2/torrents/tags"))
            let (data, _) = try await performRequest(request)
            return try await decode([String].self, from: data)
        } catch let error as QBError {
            switch error {
            case .unauthorized, .forbidden, .networkError, .invalidURL: throw error
            default:                                                   return []
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return []
        }
    }

    func addTorrentTags(hashes: [String], tags: [String]) async throws {
        let body = "hashes=\(hashes.joined(separator: "|"))&tags=\(tags.joined(separator: ",").urlEncoded)"
        try await postForm(path: "/api/v2/torrents/addTags", body: body)
    }

    func removeTorrentTags(hashes: [String], tags: [String]) async throws {
        let body = "hashes=\(hashes.joined(separator: "|"))&tags=\(tags.joined(separator: ",").urlEncoded)"
        try await postForm(path: "/api/v2/torrents/removeTags", body: body)
    }

    // MARK: - Files

    func getTorrentFiles(hash: String) async throws -> [TorrentFile] {
        let url = baseURL.appending(path: "/api/v2/torrents/files")
            .appending(queryItems: [URLQueryItem(name: "hash", value: hash)])
        let (data, _) = try await performRequest(authenticatedGET(url: url))
        return try await decode([TorrentFile].self, from: data)
    }

    func setFilePriority(hash: String, indexes: [Int], priority: FilePriority) async throws {
        let ids = indexes.map(String.init).joined(separator: "|")
        try await postForm(path: "/api/v2/torrents/filePrio", body: "hash=\(hash)&id=\(ids)&priority=\(priority.rawValue)")
    }

    // MARK: - Private Helpers

    private func authenticatedGET(url: URL) throws -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(baseURL.absoluteString, forHTTPHeaderField: "Referer")
        addSessionCookie(to: &req)
        return req
    }

    private func postForm(path: String, body: String) async throws {
        try await performRequestIgnoringBody(formRequest(path: path, body: body))
    }

    private func formRequest(path: String, body: String) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(baseURL.absoluteString, forHTTPHeaderField: "Referer")
        addSessionCookie(to: &request)
        request.httpBody = body.data(using: .utf8)
        return request
    }

    private func postEmpty(path: String) async throws {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.setValue(baseURL.absoluteString, forHTTPHeaderField: "Referer")
        addSessionCookie(to: &request)
        try await performRequestIgnoringBody(request)
    }

    @discardableResult
    private func performRequest(_ request: URLRequest, authenticated: Bool = true) async throws -> (Data, URLResponse) {
        do {
            let (data, response) = try await transport.data(for: request)
            if authenticated, let http = response as? HTTPURLResponse {
                if http.statusCode == 401 {
                    throw QBError.unauthorized
                } else if http.statusCode == 403 {
                    throw QBError.forbidden
                } else if http.statusCode >= 400 {
                    throw QBError.requestFailed(http.statusCode)
                }
            }
            return (data, response)
        } catch let err as QBError {
            throw err
        } catch {
            throw QBError.networkError(error)
        }
    }

    private func performRequestIgnoringBody(_ request: URLRequest) async throws {
        let (_, response) = try await performRequest(request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 {
                throw QBError.unauthorized
            } else if http.statusCode == 403 {
                throw QBError.forbidden
            } else if http.statusCode >= 400 {
                throw QBError.requestFailed(http.statusCode)
            }
        }
    }

    nonisolated private func decode<T: Decodable & Sendable>(_ type: T.Type, from data: Data) async throws -> T {
        do {
            return try await Task.detached {
                try JSONDecoder().decode(type, from: data)
            }.value
        } catch {
            throw QBError.decodingFailed(error.localizedDescription)
        }
    }

    private func addSessionCookie(to request: inout URLRequest) {
        guard let sessionCookie else { return }
        let isNamed = sessionCookie.hasPrefix(Self.portCookiePrefix)
        request.setValue(isNamed ? sessionCookie : "SID=\(sessionCookie)", forHTTPHeaderField: "Cookie")
    }

    /// qBittorrent 5.2 and later add the server's own Web UI port to the cookie name. That port can
    /// differ from the one in the address, so the name is kept with the value.
    private static let portCookiePrefix = "QBT_SID_"

    /// The session cookie in a login response: the value alone for `SID`, or `name=value`.
    private static func sessionCookie(in response: HTTPURLResponse, for url: URL) -> String? {
        guard let header = response.value(forHTTPHeaderField: "Set-Cookie") else { return nil }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url)
        if let cookie = cookies.first(where: { $0.name.hasPrefix(portCookiePrefix) }) {
            return "\(cookie.name)=\(cookie.value)"
        }
        return cookies.first { $0.name == "SID" }?.value
    }
}

// MARK: - String extensions

private extension String {
    var urlEncoded: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
    var utf8Data: Data { Data(utf8) }
}

private extension Data {
    mutating func append(_ string: String) {
        if let data = string.data(using: .utf8) { append(data) }
    }
    var utf8Data: Data { self }
}
