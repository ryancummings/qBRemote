//
//  ActiveServer.swift
//  qbremote
//

import Foundation
import SwiftData
import SwiftUI

/// Follows the active server profile: its session, polling, connection status, and latest data.
///
/// Views report events (`follow`, `scenePhaseChanged`, `retry`) and read state.
/// This module decides when to poll.
@Observable
final class ActiveServer {

    // MARK: - State

    let browsing = TorrentBrowsing()
    var torrents: [Torrent] { browsing.torrents }
    private(set) var stats: GlobalStats?
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var lastUpdated: Date?
    private(set) var name = ""
    private(set) var url = ""
    private(set) var profileID: UUID?
    private(set) var serverSession: QBServerSession?
    /// The torrents with an action underway, from its start until the refresh after it ends.
    var pendingHashes: Set<String> { Set(pendingActions.keys) }
    /// How many actions are underway for each torrent, because they can overlap.
    private var pendingActions: [String: Int] = [:]
    /// The last failed torrent action. A successful refresh does not clear it.
    private(set) var actionError: String?
    private var actionErrorHashes: Set<String> = []

    var connectionStatus: ConnectionStatus {
        if let serverSession { return serverSession.connectionStatus }
        return error.map(ConnectionStatus.error) ?? .connecting
    }

    // MARK: - Lifecycle State

    private let sessionFactory: QBServerSessionFactory
    /// Learns what this server showed or refused, for background refreshes. Tests can leave it out.
    private let downloadMonitor: DownloadMonitor?
    private var followedRevision: Date?
    private var pollingInterval = 5.0
    private var pollingTask: Task<Void, Never>?
    private var pollsAutomatically = true
    private var isAppActive = true
    /// The number of the newest login when a retry or an app reopen last allowed one more.
    /// The rejection of any later login uses up that permission, whichever workflow started it.
    private var retryGrantedAtLogin: Int?
    /// Lets automatic refreshes try a rejected login once more. Without it, polling waits,
    /// because repeated bad logins can make qBittorrent ban the IP address.
    private var mayRetryLogin: Bool {
        guard let retryGrantedAtLogin, let serverSession else { return false }
        return serverSession.lastRejectedLogin <= retryGrantedAtLogin
    }
    private var wasInBackground = false
    /// The last refresh stayed forbidden after a good login. Polling then waits like after a
    /// rejected login, because each poll would send the password again.
    private var isRefreshForbidden = false

    init(sessionFactory: QBServerSessionFactory = QBServerSessionFactory(), downloadMonitor: DownloadMonitor? = nil) {
        self.sessionFactory = sessionFactory
        self.downloadMonitor = downloadMonitor
    }

    isolated deinit {
        pollingTask?.cancel()
    }

    // MARK: - Selection

    /// The profile that the app follows: the one marked active, or else the first.
    static func profile(in profiles: [ServerProfile]) -> ServerProfile? {
        profiles.first(where: { $0.isActive }) ?? profiles.first
    }

    /// Marks `profile` as the active one. The root view then follows it.
    /// Selecting the followed profile again retries its connection.
    func select(_ profile: ServerProfile, in profiles: [ServerProfile], context: ModelContext) {
        for other in profiles { other.isActive = false }
        profile.isActive = true
        try? context.save()
        if profile.id == profileID { retry() }
    }

    /// Follows a profile, or nothing. Repeated calls for an unchanged profile do nothing.
    /// - Parameter pollsAutomatically: `false` leaves refreshes to the caller, for tests.
    func follow(_ profile: ServerProfile?, pollsAutomatically: Bool = true) {
        guard profile?.id != profileID || profile?.lastUpdated != followedRevision else { return }

        stopPolling()
        self.pollsAutomatically = pollsAutomatically
        profileID = profile?.id
        followedRevision = profile?.lastUpdated
        pollingInterval = profile?.pollingInterval ?? 5.0
        name = profile?.displayName ?? ""
        url = profile?.baseURL?.absoluteString ?? ""
        serverSession = nil
        retryGrantedAtLogin = nil
        isRefreshForbidden = false
        browsing.torrents = []
        stats = nil
        lastUpdated = nil
        error = nil
        actionError = nil
        pendingActions = [:]
        isLoading = false

        guard let profile else { return }
        browsing.selectServer(profile.id)
        do {
            serverSession = try sessionFactory.session(for: profile)
            startPolling()
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - Polling

    /// Refreshes now and resumes polling, including after a rejected login.
    func retry() {
        retryGrantedAtLogin = serverSession?.authenticationGeneration
        startPolling()
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .active:
            isAppActive = true
            // Reopening the app counts as a retry. It is not granted earlier, because the refresh
            // after a torrent action can still run in the background and would use it up.
            if wasInBackground { retryGrantedAtLogin = serverSession?.authenticationGeneration }
            wasInBackground = false
            startPolling()
        case .inactive:
            isAppActive = false
            stopPolling()
        case .background:
            isAppActive = false
            wasInBackground = true
            stopPolling()
        @unknown default:
            break
        }
    }

    private func startPolling() {
        stopPolling()
        guard pollsAutomatically, isAppActive, serverSession != nil else { return }
        let interval = pollingInterval
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAutomatically()
                do { try await Task.sleep(for: .seconds(interval)) } catch { return }
            }
        }
    }

    private func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    // MARK: - Refresh

    /// Refreshes, unless the server refused the last login or refresh and nobody asked for a retry.
    func refreshAutomatically() async {
        guard let session = serverSession else { return }
        if session.isLoginRejected || isRefreshForbidden, !mayRetryLogin {
            // The rejection can come from another workflow, such as an edit sheet.
            if error == nil, case .error(let message) = session.connectionStatus { error = message }
            reportToMonitor(session)
            return
        }
        let grant = retryGrantedAtLogin
        let isAccepted = await refresh()
        // After a network failure the server has not judged the login yet, so the retry stays open.
        // A retry granted during this refresh, such as by an app reopen, is for the next one.
        if serverSession === session, isAccepted, retryGrantedAtLogin == grant { retryGrantedAtLogin = nil }
    }

    /// Refreshes now, even after a rejected login. Use this for a request from the user.
    /// - Returns: Whether the server accepted the login. The session records refusals.
    @discardableResult
    func refresh() async -> Bool {
        guard let session = serverSession else { return false }
        isLoading = lastUpdated == nil
        defer { if serverSession === session { isLoading = false } }
        do {
            // One after the other, so that a rejected login ends the refresh. Started together, the
            // second operation could log in again with the same rejected password.
            let fetchedTorrents = try await session.run(.torrents(filter: .all))
            guard serverSession === session else { return false }
            let fetchedStats = try await session.run(.globalStats)
            try Task.checkCancellation()
            guard serverSession === session else { return false }
            browsing.torrents = fetchedTorrents
            stats = fetchedStats
            error = nil
            lastUpdated = .now
            isRefreshForbidden = false
            reportToMonitor(session)
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard serverSession === session else { return false }
            self.error = error.localizedDescription
            reportToMonitor(session)
            switch error as? QBError {
            case .unauthorized, .forbidden:
                isRefreshForbidden = true
                return true
            default:
                return false
            }
        }
    }

    /// Tells the monitor what the user has seen, or that the server refused the login. A background
    /// refresh then does not repeat a refused password.
    private func reportToMonitor(_ session: QBServerSession) {
        guard let downloadMonitor, !DemoServer.isInUse, let profileID, let followedRevision else { return }
        let source = DownloadMonitor.Source(profileID: profileID, revision: followedRevision)
        if session.isLoginRejected {
            downloadMonitor.noteRejectedLogin(at: source)
        } else if error == nil {
            downloadMonitor.noteRefresh(of: torrents, from: source)
        }
    }

    // MARK: - Torrent Actions

    // Each action takes the session that its torrent came from. A torrent hash can exist on
    // two servers, so an action never runs on a server that the app switched to later.

    /// Starts an action that no sheet waits for. A failure appears in `actionError`.
    func start(_ action: TorrentAction, on torrents: [Torrent], in session: QBServerSession?) {
        guard let first = torrents.first else { return }
        let subject = torrents.count == 1 ? "\"\(first.name)\"" : "\(torrents.count) torrents"
        Task {
            do {
                try await perform(action, on: torrents.map(\.hash), in: session)
            } catch is CancellationError {
                return
            } catch {
                // After a rejected login, `error` already explains why the list stopped.
                guard serverSession === session, session?.isLoginRejected != true else { return }
                actionErrorHashes = Set(torrents.map(\.hash))
                actionError = "Could not \(action.verb) \(subject). \(error.localizedDescription)"
            }
        }
    }

    /// Starts an action on selected torrents, unless the filters now hide one of them. A poll can
    /// change the list while the user confirms the action.
    /// - Returns: Whether the action started.
    func startIfShown(_ action: TorrentAction, on torrents: [Torrent], in session: QBServerSession?) -> Bool {
        guard session === serverSession, browsing.showsAll(torrents.map(\.hash)) else { return false }
        start(action, on: torrents, in: session)
        return true
    }

    /// Runs an action and returns when the server has answered. The list then refreshes,
    /// and the torrents stay pending until that refresh ends.
    func perform(_ action: TorrentAction, on hashes: [String], in session: QBServerSession?) async throws {
        guard let session else { throw TorrentActionError.noServer }
        guard session === serverSession else { throw TorrentActionError.serverChanged }
        if !actionErrorHashes.isDisjoint(with: hashes) { dismissActionError() }
        for hash in Set(hashes) { pendingActions[hash, default: 0] += 1 }
        // After a failure too, because the server may have applied part of the action.
        defer { refreshPending(hashes, in: session) }
        for operation in action.operations(for: hashes) {
            try await session.run(operation)
        }
    }

    private func refreshPending(_ hashes: [String], in session: QBServerSession) {
        Task {
            guard serverSession === session else { return }
            await refreshAutomatically()
            // `follow` clears the pending torrents of the previous server.
            guard serverSession === session else { return }
            for hash in Set(hashes) {
                let remaining = (pendingActions[hash] ?? 0) - 1
                pendingActions[hash] = remaining > 0 ? remaining : nil
            }
        }
    }

    func dismissActionError() {
        actionError = nil
        actionErrorHashes = []
    }
}

enum TorrentActionError: LocalizedError {
    case noServer
    case serverChanged

    var errorDescription: String? {
        switch self {
        case .noServer:      return "No active server connection."
        case .serverChanged: return "The app now follows a different server. Open the torrent again."
        }
    }
}
