import Foundation
import SwiftData

// MARK: - Typed Operations

/// Only this file can construct operations. Each value replays one API call.
struct QBOperation<Value: Sendable> {
    fileprivate let execute: @MainActor (any QBittorrentAPIServiceProtocol) async throws -> Value

    private init(_ execute: @escaping @MainActor (any QBittorrentAPIServiceProtocol) async throws -> Value) {
        self.execute = execute
    }
}

extension QBOperation where Value == [Torrent] {
    static func torrents(filter: TorrentFilter = .all) -> Self {
        Self { try await $0.getTorrents(filter: filter) }
    }
}

extension QBOperation where Value == [TorrentFile] {
    static func torrentFiles(hash: String) -> Self {
        Self { try await $0.getTorrentFiles(hash: hash) }
    }
}

extension QBOperation where Value == GlobalStats {
    static var globalStats: Self {
        Self { try await $0.getGlobalStats() }
    }
}

extension QBOperation where Value == ServerPreferences {
    static var preferences: Self {
        Self { try await $0.getPreferences() }
    }
}

extension QBOperation where Value == Void {
    static func setPreferences(_ preferences: ServerPreferences) -> Self {
        Self { try await $0.setPreferences(preferences) }
    }

    static func pauseTorrents(hashes: [String]) -> Self {
        Self { try await $0.pauseTorrents(hashes: hashes) }
    }

    static func resumeTorrents(hashes: [String]) -> Self {
        Self { try await $0.resumeTorrents(hashes: hashes) }
    }

    static func deleteTorrents(hashes: [String], deleteFiles: Bool = false) -> Self {
        Self { try await $0.deleteTorrents(hashes: hashes, deleteFiles: deleteFiles) }
    }
}

extension QBOperation where Value == String {
    static var defaultSavePath: Self {
        Self { try await $0.getDefaultSavePath() }
    }
}

extension QBOperation where Value == [String: QBittorrentAPIService.TorrentCategory] {
    static var torrentCategories: Self {
        Self { try await $0.getTorrentCategories() }
    }
}

extension QBOperation where Value == [String] {
    static var torrentTags: Self {
        Self { try await $0.getTorrentTags() }
    }
}

extension QBOperation where Value == Void {
    static func setTorrentLocation(hashes: [String], location: String) -> Self {
        Self { try await $0.setTorrentLocation(hashes: hashes, location: location) }
    }

    static func setTorrentCategory(hashes: [String], category: String) -> Self {
        Self { try await $0.setTorrentCategory(hashes: hashes, category: category) }
    }

    static func createCategory(_ category: String) -> Self {
        Self { try await $0.createCategory(category) }
    }

    static func addTorrentTags(hashes: [String], tags: [String]) -> Self {
        Self { try await $0.addTorrentTags(hashes: hashes, tags: tags) }
    }

    static func removeTorrentTags(hashes: [String], tags: [String]) -> Self {
        Self { try await $0.removeTorrentTags(hashes: hashes, tags: tags) }
    }

    static func setFilePriority(hash: String, indexes: [Int], priority: FilePriority) -> Self {
        Self { try await $0.setFilePriority(hash: hash, indexes: indexes, priority: priority) }
    }
}

extension QBOperation where Value == Void {
    static func addTorrentByURL(_ url: String, options: AddTorrentOptions) -> Self {
        Self { try await $0.addTorrentByURL(url, options: options) }
    }

    static func addTorrentByData(_ data: Data, filename: String, options: AddTorrentOptions) -> Self {
        Self { try await $0.addTorrentByData(data, filename: filename, options: options) }
    }
}

// MARK: - Credentials

@MainActor
protocol QBSessionCredentials: AnyObject, Sendable {
    func loadPassword(for id: UUID) -> String?
    func loadCookie(for id: UUID) -> String?
    func saveCookie(_ cookie: String, for id: UUID)
    func deleteCookie(for id: UUID)
}

private final class KeychainSessionCredentials: QBSessionCredentials {
    func loadPassword(for id: UUID) -> String? { KeychainService.loadPassword(for: id) }
    func loadCookie(for id: UUID) -> String? { KeychainService.loadCookie(for: id) }
    func saveCookie(_ cookie: String, for id: UUID) { KeychainService.saveCookie(cookie, for: id) }
    func deleteCookie(for id: UUID) { KeychainService.deleteCookie(for: id) }
}

// MARK: - Server Session

/// Authenticated access to one saved profile. Scheduling belongs to the workflow.
///
/// Credentials are stored under the profile's ID. After an edit of the address, username, or
/// certificate rule, or a deletion, an older session no longer reads or writes them. Otherwise it
/// could send the new password to the old host.
@Observable
final class QBServerSession {
    private(set) var connectionStatus: ConnectionStatus = .connecting
    /// Whether a login was refused and no request has succeeded since. A 401 or 403 after a good
    /// login does not count: it concerns one operation, such as a move to a protected folder.
    /// Automatic work must then wait, because repeated bad logins can get the IP address banned.
    private(set) var isLoginRejected = false
    /// Numbers the login attempts. With `lastRejectedLogin`, a workflow can tell whether a login
    /// that started after a given moment was rejected.
    private(set) var authenticationGeneration = 0
    /// The number of the last login that the server refused, or 0.
    private(set) var lastRejectedLogin = 0

    private let profileID: UUID
    private let username: String
    private let isCurrent: () -> Bool
    private let service: any QBSessionAdapter
    private let credentials: any QBSessionCredentials
    private var loginTask: Task<Void, Error>?
    private var activeOperations = 0
    private var failureRevision = 0

    init(
        profile: ServerProfile,
        service: any QBSessionAdapter,
        credentials: (any QBSessionCredentials)? = nil
    ) throws {
        guard profile.baseURL != nil else { throw QBError.invalidURL }
        self.profileID = profile.id
        self.username = profile.username
        let (baseURL, username) = (profile.baseURL, profile.username)
        let (allowUntrustedSSL, wasSaved) = (profile.allowUntrustedSSL, profile.modelContext != nil)
        self.isCurrent = {
            // Reading the fields of a deleted model is an error.
            if profile.isDeleted || (wasSaved && profile.modelContext == nil) { return false }
            return profile.baseURL == baseURL && profile.username == username
                && profile.allowUntrustedSSL == allowUntrustedSSL
        }
        self.service = service
        self.credentials = credentials ?? KeychainSessionCredentials()
        if let cookie = self.credentials.loadCookie(for: profile.id), !cookie.isEmpty {
            self.service.setSessionCookie(cookie)
        } else {
            self.service.setSessionCookie(nil)
        }
    }

    isolated deinit {
        loginTask?.cancel()
    }

    func run<Value>(_ operation: QBOperation<Value>) async throws -> Value {
        try Task.checkCancellation()
        activeOperations += 1
        defer {
            activeOperations -= 1
            if activeOperations == 0 { loginTask = nil }
        }
        let revision = failureRevision
        let generation = authenticationGeneration
        do {
            // New operations also wait for an authentication attempt already in flight.
            if let loginTask { try await loginTask.value }
            try Task.checkCancellation()
            let result: Value
            do {
                result = try await operation.execute(service)
            } catch {
                try Task.checkCancellation()
                guard Self.isAuthenticationRejection(error) else { throw error }
                try await authenticate(after: generation)
                try Task.checkCancellation()
                // No catch-and-retry around this call: the retry budget is exactly one.
                result = try await operation.execute(service)
            }
            try Task.checkCancellation()
            if revision == failureRevision {
                connectionStatus = .connected
                isLoginRejected = false
            }
            return result
        } catch {
            if Self.isCancellation(error) || Task.isCancelled { throw CancellationError() }
            if Self.isAuthenticationRejection(error) {
                invalidateCookie()
            }
            if Self.failsConnection(error) {
                failureRevision += 1
                connectionStatus = .error(error.localizedDescription)
            }
            throw error
        }
    }

    /// Runs an operation that the user did not ask for, such as loading suggestions. It returns
    /// `nil` after a failure, and sends nothing while the login is rejected. Run such operations
    /// one after the other, so that a rejection stops the rest.
    func runUnlessRejected<Value>(_ operation: QBOperation<Value>) async -> Value? {
        guard !isLoginRejected else { return nil }
        return try? await run(operation)
    }

    private func authenticate(after generation: Int) async throws {
        // A delayed rejection from the old cookie shares even a completed login.
        if generation != authenticationGeneration, let loginTask {
            try await loginTask.value
            return
        }
        guard isCurrent() else { throw QBError.loginFailed("The server's settings changed. Try again.") }
        invalidateCookie()
        authenticationGeneration += 1
        let attempt = authenticationGeneration
        connectionStatus = .connecting
        let service = self.service
        let credentials = self.credentials
        let profileID = self.profileID
        let username = self.username
        let isCurrent = self.isCurrent
        let revision = failureRevision
        // Read now and not in the task, because an edit can come before the task starts.
        let savedPassword = credentials.loadPassword(for: profileID)
        let task = Task { [weak self] in
            do {
                guard let password = savedPassword else {
                    throw QBError.loginFailed("No password stored. Please re-enter credentials.")
                }
                let sid = try await service.login(username: username, password: password)
                try Task.checkCancellation()
                service.setSessionCookie(sid.isEmpty ? nil : sid)
                if !sid.isEmpty, isCurrent() { credentials.saveCookie(sid, for: profileID) }
                if self?.failureRevision == revision { self?.connectionStatus = .connected }
            } catch {
                let error = Self.loginError(from: error)
                // Record it here, because the operation that waits for this login can be cancelled.
                if case QBError.loginFailed = error { self?.recordRejectedLogin(error, attempt: attempt) }
                throw error
            }
        }
        loginTask = task
        // Keep the completed attempt so late failures share its result, including errors.
        try await task.value
    }

    private func recordRejectedLogin(_ error: any Error, attempt: Int) {
        isLoginRejected = true
        lastRejectedLogin = attempt
        failureRevision += 1
        connectionStatus = .error(error.localizedDescription)
    }

    private static func loginError(from error: any Error) -> any Error {
        if isCancellation(error) { return error }
        if let qbError = error as? QBError, failsConnection(qbError) { return qbError }
        // An outage of the login endpoint is not a rejected password.
        if case .requestFailed(let code) = error as? QBError, code >= 500 || code == 408 || code == 429 {
            return QBError.networkError(error)
        }
        return QBError.loginFailed(error.localizedDescription)
    }

    private func invalidateCookie() {
        service.setSessionCookie(nil)
        if isCurrent() { credentials.deleteCookie(for: profileID) }
    }

    private static func isAuthenticationRejection(_ error: Error) -> Bool {
        guard let error = error as? QBError else { return false }
        switch error {
        case .unauthorized, .forbidden: return true
        default:                       return false
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let error = error as? URLError, error.code == .cancelled { return true }
        if case .networkError(let underlying) = error as? QBError {
            return isCancellation(underlying)
        }
        return false
    }

    private static func failsConnection(_ error: Error) -> Bool {
        guard let error = error as? QBError else { return true }
        switch error {
        case .unauthorized, .forbidden, .loginFailed, .networkError, .invalidURL: return true
        case .decodingFailed, .requestFailed, .torrentNotAdded, .invalidTorrentFile: return false
        }
    }
}
