import Foundation

/// The files of the torrent on the detail screen.
///
/// The screen asks for a reload after each refresh of the torrent list, so `ActiveServer` keeps
/// the rules for when to poll.
@Observable
final class TorrentFiles {
    /// `nil` until the first answer.
    private(set) var files: [TorrentFile]?
    private(set) var error: String?

    private let session: QBServerSession?
    private let torrentHash: String
    private var isLoading = false
    private var needsReload = false
    /// The server refused the last request, even after a login. Automatic reloads then stop,
    /// because each one would send the password again. The session itself records a refused login.
    private var isRefused = false

    init(session: QBServerSession?, torrentHash: String) {
        self.session = session
        self.torrentHash = torrentHash
    }

    /// Reloads, unless the server refused the login or the last request.
    func reload() async {
        guard let session, !isRefused, !session.isLoginRejected else { return }
        // A priority change can finish while an older answer is on its way.
        guard !isLoading else { needsReload = true; return }
        isLoading = true
        defer { isLoading = false }
        repeat {
            needsReload = false
            await load(from: session)
        } while needsReload && !isRefused && !session.isLoginRejected && !Task.isCancelled
    }

    private func load(from session: QBServerSession) async {
        do {
            files = try await session.run(.torrentFiles(hash: torrentHash))
            error = nil
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
            switch error as? QBError {
            case .unauthorized, .forbidden: isRefused = true
            default:                       break
            }
        }
    }
}
