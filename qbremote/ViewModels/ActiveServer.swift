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
    private(set) var pendingHashes: Set<String> = []

    var connectionStatus: ConnectionStatus {
        if let fixtureStatus { return fixtureStatus }
        if let serverSession { return serverSession.connectionStatus }
        return error.map(ConnectionStatus.error) ?? .connecting
    }

    // MARK: - Lifecycle State

    private let sessionFactory: QBServerSessionFactory
    private var followedRevision: Date?
    private var pollingInterval = 5.0
    private var pollingTask: Task<Void, Never>?
    private var pollsAutomatically = true
    private var isAppActive = true
    /// Set after a rejected login. Repeated bad logins can make qBittorrent ban the IP address,
    /// so polling waits for a retry, an app reopen, or a profile change.
    private var isWaitingForRetry = false
    /// Static demo and snapshot data can provide a status without a running session.
    private var fixtureStatus: ConnectionStatus?

    init(sessionFactory: QBServerSessionFactory = QBServerSessionFactory()) {
        self.sessionFactory = sessionFactory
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
    /// - Parameter pollsAutomatically: `false` leaves refreshes to the caller, for fixed data.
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
        fixtureStatus = nil
        isWaitingForRetry = false
        browsing.torrents = []
        stats = nil
        lastUpdated = nil
        error = nil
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

    /// Shows fixed data for the followed server.
    func showFixture(torrents: [Torrent], stats: GlobalStats?, status: ConnectionStatus) {
        browsing.torrents = torrents
        self.stats = stats
        fixtureStatus = status
        if case .error(let message) = status { error = message } else { error = nil }
        isLoading = false
    }

    // MARK: - Polling

    /// Refreshes now and resumes polling, including after a rejected login.
    func retry() {
        isWaitingForRetry = false
        startPolling()
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .active:
            isAppActive = true
            if !isWaitingForRetry { startPolling() }
        case .inactive:
            isAppActive = false
            stopPolling()
        case .background:
            isAppActive = false
            // Reopening the app counts as a retry.
            isWaitingForRetry = false
            stopPolling()
        @unknown default:
            break
        }
    }

    private func startPolling(afterInterval: Bool = false) {
        stopPolling()
        guard pollsAutomatically, isAppActive, serverSession != nil else { return }
        let interval = pollingInterval
        pollingTask = Task { [weak self] in
            if afterInterval {
                do { try await Task.sleep(for: .seconds(interval)) } catch { return }
            }
            while !Task.isCancelled {
                await self?.refresh()
                do { try await Task.sleep(for: .seconds(interval)) } catch { return }
            }
        }
    }

    private func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    // MARK: - Refresh

    func refresh() async {
        guard let session = serverSession else { return }
        isLoading = lastUpdated == nil
        defer { if serverSession === session { isLoading = false } }
        do {
            // One after the other, so that a rejected login ends the refresh. Started together, the
            // second operation could log in again with the same rejected password.
            let result = (try await session.run(.torrents(filter: .all)), try await session.run(.globalStats))
            try Task.checkCancellation()
            guard serverSession === session else { return }
            (browsing.torrents, stats) = result
            error = nil
            lastUpdated = .now
            if isWaitingForRetry {
                // A manual refresh got through, so the login works again.
                isWaitingForRetry = false
                startPolling(afterInterval: true)
            }
        } catch is CancellationError {
            return
        } catch {
            guard serverSession === session else { return }
            self.error = error.localizedDescription
            if (error as? QBError)?.isLoginRejection == true {
                isWaitingForRetry = true
                stopPolling()
            }
        }
    }

    // MARK: - Torrent Actions

    func pause(torrent: Torrent) async {
        pendingHashes.insert(torrent.hash)
        defer { pendingHashes.remove(torrent.hash) }
        do {
            try await serverSession?.run(.pauseTorrents(hashes: [torrent.hash]))
        } catch {
            self.error = error.localizedDescription
        }
        await refresh()
    }

    func resume(torrent: Torrent) async {
        pendingHashes.insert(torrent.hash)
        defer { pendingHashes.remove(torrent.hash) }
        do {
            try await serverSession?.run(.resumeTorrents(hashes: [torrent.hash]))
        } catch {
            self.error = error.localizedDescription
        }
        await refresh()
    }

    func delete(torrent: Torrent, deleteFiles: Bool = false) async {
        pendingHashes.insert(torrent.hash)
        defer { pendingHashes.remove(torrent.hash) }
        do {
            try await serverSession?.run(.deleteTorrents(hashes: [torrent.hash], deleteFiles: deleteFiles))
        } catch {
            self.error = error.localizedDescription
        }
        await refresh()
    }

    func move(torrent: Torrent, to location: String) async {
        pendingHashes.insert(torrent.hash)
        defer { pendingHashes.remove(torrent.hash) }
        do {
            try await serverSession?.run(.setTorrentLocation(hashes: [torrent.hash], location: location))
        } catch {
            self.error = error.localizedDescription
        }
        await refresh()
    }

}
