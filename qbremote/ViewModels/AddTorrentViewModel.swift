//
//  AddTorrentViewModel.swift
//  qbremote
//

import Foundation

enum AddTorrentMode: String, CaseIterable, Identifiable {
    case url  = "URL / Magnet"
    case file = ".torrent File"
    var id: String { rawValue }
}

@Observable
final class AddTorrentViewModel {

    var mode: AddTorrentMode = .url
    var magnetURL: String = ""
    var savePath: String = ""
    var category: String = ""
    private(set) var tagEdit = TagEdit(tags: [])
    /// A tag that the user is typing. It counts even without a tap on the plus button.
    var newTag = ""
    var startsPaused = false
    var selectedFileData: Data?
    var selectedFilename: String?
    var submissionState: SubmissionState = .idle
    private(set) var suggestions = TorrentSuggestions.NewTorrent()

    private var session: QBServerSession?

    func configure(session: QBServerSession, initialURL: URL? = nil) {
        self.session = session
        if let url = initialURL {
            if url.isFileURL {
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                
                mode = .file
                selectedFilename = url.lastPathComponent
                selectedFileData = try? Data(contentsOf: url)
            } else if url.scheme == "magnet" {
                mode = .url
                magnetURL = url.absoluteString
            }
        }
    }

    var canSubmit: Bool {
        switch mode {
        case .url:  return !magnetURL.trimmingCharacters(in: .whitespaces).isEmpty
        case .file: return selectedFileData != nil
        }
    }

    func loadSuggestions() async {
        guard let session else { return }
        suggestions = await TorrentSuggestions.newTorrent(from: session)
    }

    /// The server's tags and the ones that the user typed.
    var knownTags: [String] {
        suggestions.tags + tagEdit.tags.subtracting(suggestions.tags).sorted()
    }

    func toggleTag(_ tag: String) {
        if tagEdit.tags.contains(tag) { tagEdit.remove(tag) } else { tagEdit.add(tag) }
    }

    func addNewTag() {
        tagEdit.add(newTag)
        newTag = ""
    }

    private var options: AddTorrentOptions {
        AddTorrentOptions(
            savePath: savePath, category: category.trimmingCharacters(in: .whitespaces),
            tags: tagEdit.tags.sorted(), startsPaused: startsPaused
        )
    }

    /// Returns whether the server accepted the torrent.
    @discardableResult
    func submit() async -> Bool {
        guard let session else {
            submissionState = .failure("No active server connection.")
            return false
        }
        submissionState = .submitting
        addNewTag()
        do {
            switch mode {
            case .url:
                try await session.run(.addTorrentByURL(magnetURL.trimmingCharacters(in: .whitespaces), options: options))
            case .file:
                guard let data = selectedFileData, let name = selectedFilename else {
                    submissionState = .failure("No file selected.")
                    return false
                }
                try await session.run(.addTorrentByData(data, filename: name, options: options))
            }
            submissionState = .success
            return true
        } catch {
            submissionState = .failure(error.localizedDescription)
            return false
        }
    }
}
