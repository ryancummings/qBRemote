import Foundation

enum SubmissionState: Equatable {
    case idle
    case submitting
    case success
    case failure(String)
}

/// Runs one edit sheet for one or more torrents: its suggestions and its submission state.
/// The sheet keeps only the user's input.
@Observable
final class TorrentEditor {
    private(set) var suggestions: [String] = []
    private(set) var state: SubmissionState = .idle

    private let activeServer: ActiveServer
    private let session: QBServerSession?
    private let hashes: [String]
    private let onlyIfShown: Bool

    /// - Parameter onlyIfShown: Refuse to submit when the filters hide one of the torrents by then.
    init(activeServer: ActiveServer, session: QBServerSession?, hashes: [String], onlyIfShown: Bool = false) {
        self.activeServer = activeServer
        self.session = session
        self.hashes = hashes
        self.onlyIfShown = onlyIfShown
    }

    func loadSuggestions(_ load: (QBServerSession) async -> [String]) async {
        guard let session else { return }
        suggestions = await load(session)
    }

    func submit(_ action: TorrentAction) async {
        guard !onlyIfShown || activeServer.browsing.showsAll(hashes) else {
            state = .failure("The list changed, and some selected torrents are no longer shown. Check your selection and try again.")
            return
        }
        state = .submitting
        do {
            try await activeServer.perform(action, on: hashes, in: session)
            state = .success
        } catch {
            state = .failure(error.localizedDescription)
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
