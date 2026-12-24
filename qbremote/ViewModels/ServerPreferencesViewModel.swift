//
//  ServerPreferencesViewModel.swift
//  qbremote
//

import Foundation
import SwiftData
import OSLog

@Observable
final class ServerPreferencesViewModel {
    private let logger = Logger(subsystem: "com.ryancummings.qbremote", category: "ServerPreferencesViewModel")

    /// `nil` until the server's preferences load.
    var draft: ServerPreferencesDraft?
    private(set) var isLoading = false
    private(set) var isSaving = false
    var showError = false
    private(set) var errorMessage = ""

    var connectionStatus: ConnectionStatus { session?.connectionStatus ?? .connecting }

    private var profile: ServerProfile?
    private var session: QBServerSession?
    private var modelContext: ModelContext?
    private var credentials: any ServerProfileCredentials = KeychainProfileCredentials()

    func configure(
        with profile: ServerProfile, context: ModelContext,
        sessionFactory: QBServerSessionFactory = QBServerSessionFactory(),
        credentials: any ServerProfileCredentials = KeychainProfileCredentials()
    ) {
        self.profile = profile
        self.modelContext = context
        self.credentials = credentials
        do {
            session = try sessionFactory.session(for: profile)
        } catch {
            session = nil
            show(error)
        }
    }

    func loadPreferences() async {
        guard let session else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            draft = ServerPreferencesDraft(try await session.run(.preferences))
        } catch {
            logger.error("Failed to load preferences: \(error.localizedDescription)")
            show(error)
        }
    }

    // MARK: - Save

    /// Checks the edits before a save, and shows the first problem.
    func validate() -> Bool {
        do {
            _ = try draft?.changes()
            return draft != nil
        } catch {
            show(error)
            return false
        }
    }

    /// Whether the edits change how clients reach the server.
    var hasConnectionSettingsChanged: Bool {
        guard let changes = try? draft?.changes() else { return false }
        return changes.web_ui_port != nil || changes.use_https != nil
    }

    /// Sends only the changed settings.
    func savePreferences() async -> Bool {
        guard let session, let draft else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            let changes = try draft.changes()
            guard changes != ServerPreferences() else { return true }
            let merged = try draft.merged()
            try await session.run(.setPreferences(changes))
            // The server has these values now, so a second save must not send them again.
            self.draft = ServerPreferencesDraft(merged)
            try updateProfile(from: draft.original, changes: changes)
            return true
        } catch {
            logger.error("Failed to save preferences: \(error.localizedDescription)")
            show(error)
            return false
        }
    }

    /// Whether the saved profile points at the server itself, with the server's own port and
    /// HTTPS setting. If not, a reverse proxy or a port mapping is in between, and its address
    /// does not change with the server's settings.
    var isDirectConnection: Bool {
        guard let profile, let server = draft?.original else { return false }
        return Self.isDirect(profile, to: server)
    }

    private static func isDirect(_ profile: ServerProfile, to server: ServerPreferences) -> Bool {
        (profile.port ?? (profile.useHTTPS ? 443 : 80)) == server.web_ui_port
            && profile.useHTTPS == (server.use_https ?? false)
    }

    /// Follows a port or HTTPS change in the saved profile of a direct connection.
    private func updateProfile(from old: ServerPreferences, changes: ServerPreferences) throws {
        guard changes.web_ui_port != nil || changes.use_https != nil else { return }
        guard let profile, let modelContext, Self.isDirect(profile, to: old) else { return }

        let profileDraft = ServerProfileDraft(profile: profile, credentials: credentials)
        if profileDraft.error == nil {
            // Always write the port. An empty one would change its meaning with the HTTPS setting.
            if let port = changes.web_ui_port ?? old.web_ui_port { profileDraft.port = String(port) }
            if let useHTTPS = changes.use_https { profileDraft.useHTTPS = useHTTPS }
            if profileDraft.save(in: modelContext) { return }
        }
        throw PreferenceError(message: """
            The server has the new settings, but the app could not update its saved address. \
            Edit the server to change its port or HTTPS setting. \(profileDraft.error ?? "")
            """)
    }

    private func show(_ error: Error) {
        errorMessage = error.localizedDescription
        showError = true
    }
}
