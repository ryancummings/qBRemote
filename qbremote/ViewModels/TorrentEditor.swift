import Foundation

enum SubmissionState: Equatable {
    case idle
    case submitting
    case success
    case failure(String)
}

/// Runs one edit sheet for a torrent: its suggestions and its submission state.
/// The sheet keeps only the user's input.
@Observable
final class TorrentEditor {
    private(set) var suggestions: [String] = []
    private(set) var state: SubmissionState = .idle

    private let activeServer: ActiveServer
    private let session: QBServerSession?
    private let torrentHash: String

    init(activeServer: ActiveServer, session: QBServerSession?, torrentHash: String) {
        self.activeServer = activeServer
        self.session = session
        self.torrentHash = torrentHash
    }

    func loadSuggestions(_ load: (QBServerSession) async -> [String]) async {
        guard let session else { return }
        suggestions = await load(session)
    }

    /// Returns whether the server accepted the action.
    @discardableResult
    func submit(_ action: TorrentAction) async -> Bool {
        state = .submitting
        do {
            try await activeServer.perform(action, on: torrentHash, in: session)
            state = .success
            return true
        } catch {
            state = .failure(error.localizedDescription)
            return false
        }
    }
}

/// The user's changes to a torrent's tags.
struct TagEdit {
    private(set) var tags: Set<String>
    private let original: Set<String>

    init(tags: Set<String>) {
        self.tags = tags
        self.original = tags
    }

    mutating func add(_ tag: String) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { tags.insert(trimmed) }
    }

    mutating func remove(_ tag: String) {
        tags.remove(tag)
    }

    var action: TorrentAction {
        .changeTags(adding: tags.subtracting(original).sorted(), removing: original.subtracting(tags).sorted())
    }
}
