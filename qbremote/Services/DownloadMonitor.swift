import Foundation
import SwiftData
import UserNotifications

/// Tells the user about downloads that finished while the app was closed.
///
/// The app records which torrents are complete after each refresh. A background refresh compares the
/// server's list with that record. iOS decides when background refreshes run.
@MainActor
final class DownloadMonitor {
    /// The app, its settings, and background refreshes share one record.
    static let shared = DownloadMonitor()

    static let taskIdentifier = "com.OneRadStudio.qbremote.refresh"
    static let enabledKey = "notifiesFinishedDownloads"

    /// What the app knew about one server at its last refresh.
    private struct Record: Codable, Equatable {
        let profileID: UUID
        /// The profile's `lastUpdated`, so that an edited password gets a new attempt.
        let revision: Date
        var finished: Set<String>
        /// The server refused the login in the background. Repeated bad logins can get the IP
        /// address banned, so background refreshes wait until the app connects again.
        var isLoginRejected = false
    }

    private static let recordKey = "downloadMonitorRecord"

    private let defaults: UserDefaults
    private let sessionFactory: QBServerSessionFactory
    private let notifier: any DownloadNotifier
    private var record: Record?

    init(
        defaults: UserDefaults = .standard,
        sessionFactory: QBServerSessionFactory = QBServerSessionFactory(),
        notifier: any DownloadNotifier = UserNotificationNotifier()
    ) {
        self.defaults = defaults
        self.sessionFactory = sessionFactory
        self.notifier = notifier
        self.record = defaults.data(forKey: Self.recordKey).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    var isEnabled: Bool { defaults.bool(forKey: Self.enabledKey) }

    /// Turns notifications on or off. Returns `false` if the user does not allow them.
    func setEnabled(_ isEnabled: Bool) async -> Bool {
        let isAllowed = isEnabled ? await notifier.requestPermission() : true
        defaults.set(isEnabled && isAllowed, forKey: Self.enabledKey)
        return isAllowed
    }

    /// Records what the user can already see in the app, so that it causes no notification later.
    func noteRefresh(of torrents: [Torrent], from profile: ServerProfile) {
        save(Record(
            profileID: profile.id, revision: profile.lastUpdated,
            finished: finished(in: torrents, before: knownFinished(for: profile) ?? [])
        ))
    }

    /// Fetches the torrents once. If notifications are on, reports the ones that finished since the
    /// last record.
    /// - Returns: The torrents, or `nil` if the app never connected to this server or cannot now.
    @discardableResult
    func refreshInBackground(_ profile: ServerProfile) async -> [Torrent]? {
        guard let known = knownFinished(for: profile) else { return nil }
        if record?.isLoginRejected == true, record?.revision == profile.lastUpdated { return nil }
        guard let session = try? sessionFactory.session(for: profile) else { return nil }
        do {
            let torrents = try await session.run(.torrents())
            let finished = finished(in: torrents, before: known)
            save(Record(profileID: profile.id, revision: profile.lastUpdated, finished: finished))
            let names = torrents.filter { finished.contains($0.hash) && !known.contains($0.hash) }.map(\.name)
            if isEnabled, !names.isEmpty { await notifier.post(names, server: profile.displayName) }
            return torrents
        } catch {
            guard session.isLoginRejected else { return nil }
            var rejected = Record(profileID: profile.id, revision: profile.lastUpdated, finished: known)
            rejected.isLoginRejected = true
            save(rejected)
            return nil
        }
    }

    // MARK: - Private Helpers

    private func knownFinished(for profile: ServerProfile) -> Set<String>? {
        record?.profileID == profile.id ? record?.finished : nil
    }

    private func finished(in torrents: [Torrent], before known: Set<String>) -> Set<String> {
        Set(torrents.filter { torrent in
            // A recheck lowers the progress of a complete torrent for a while.
            torrent.progress >= 1 || (torrent.state.filter == .checking && known.contains(torrent.hash))
        }.map(\.hash))
    }

    private func save(_ record: Record) {
        guard record != self.record else { return }
        self.record = record
        defaults.set(try? JSONEncoder().encode(record), forKey: Self.recordKey)
    }
}

// MARK: - Notifications

@MainActor
protocol DownloadNotifier {
    func requestPermission() async -> Bool
    func post(_ names: [String], server: String) async
}

struct UserNotificationNotifier: DownloadNotifier {
    func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(_ names: [String], server: String) async {
        let content = UNMutableNotificationContent()
        content.title = names.count == 1 ? "Download Finished" : "\(names.count) Downloads Finished"
        content.subtitle = server
        content.body = names.prefix(5).joined(separator: "\n")
        content.sound = .default
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }
}
