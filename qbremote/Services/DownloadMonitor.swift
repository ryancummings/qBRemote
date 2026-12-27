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

    /// One version of a server profile. An edit can change the host or the password.
    struct Source: Codable, Equatable {
        let profileID: UUID
        /// The profile's `lastUpdated`.
        let revision: Date
    }

    /// What the app knew about one server at its last refresh.
    private struct Record: Codable, Equatable {
        let source: Source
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
    /// Counts the reports from the app, so that a background answer never replaces newer news.
    private var reportCount = 0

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
    func noteRefresh(of torrents: [Torrent], from source: Source) {
        reportCount += 1
        save(Record(source: source, finished: finished(in: torrents, before: record(of: source)?.finished ?? [])))
    }

    /// Records that the server refused the login in the app. Background refreshes then wait too.
    func noteRejectedLogin(at source: Source) {
        reportCount += 1
        var rejected = record(of: source) ?? Record(source: source, finished: [])
        rejected.isLoginRejected = true
        save(rejected)
    }

    /// Fetches the torrents once. If notifications are on, reports the ones that finished since the
    /// last record. After an edit of the profile there is nothing to compare, because the host can be new.
    /// - Parameter activeProfile: Finds the active profile, before and after the request.
    /// - Returns: The torrents, or `nil` if the app never connected to this server, cannot connect
    ///   now, or got news from the server or the user during the request.
    @discardableResult
    func refreshInBackground(_ activeProfile: @escaping () -> ServerProfile?) async -> [Torrent]? {
        guard let profile = activeProfile(), record?.source.profileID == profile.id else { return nil }
        let source = Source(profile)
        let serverName = profile.displayName
        let known = record(of: source)
        if known?.isLoginRejected == true { return nil }
        guard let session = try? sessionFactory.session(for: profile) else { return nil }
        let startCount = reportCount
        let isCurrent = { self.reportCount == startCount && activeProfile().map(Source.init) == source }
        do {
            let torrents = try await session.run(.torrents())
            guard isCurrent() else { return nil }
            let finished = finished(in: torrents, before: known?.finished ?? [])
            save(Record(source: source, finished: finished))
            guard isEnabled, let known else { return torrents }
            let names = torrents.filter { finished.contains($0.hash) && !known.finished.contains($0.hash) }.map(\.name)
            if !names.isEmpty { await notifier.post(names, server: serverName) }
            return isCurrent() ? torrents : nil
        } catch {
            guard session.isLoginRejected, isCurrent() else { return nil }
            var rejected = known ?? Record(source: source, finished: [])
            rejected.isLoginRejected = true
            save(rejected)
            return nil
        }
    }

    // MARK: - Private Helpers

    private func record(of source: Source) -> Record? {
        record?.source == source ? record : nil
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

extension DownloadMonitor.Source {
    init(_ profile: ServerProfile) {
        self.init(profileID: profile.id, revision: profile.lastUpdated)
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
