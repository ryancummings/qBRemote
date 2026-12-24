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
    var selectedFileData: Data?
    var selectedFilename: String?
    var submissionState: SubmissionState = .idle
    var savePathSuggestions: [String] = []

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

    func loadSavePathSuggestions() async {
        guard let session else { return }
        savePathSuggestions = await TorrentSuggestions.savePaths(from: session)
    }

    /// Returns whether the server accepted the torrent.
    @discardableResult
    func submit() async -> Bool {
        guard let session else {
            submissionState = .failure("No active server connection.")
            return false
        }
        submissionState = .submitting
        do {
            switch mode {
            case .url:
                try await session.run(.addTorrentByURL(magnetURL.trimmingCharacters(in: .whitespaces), savePath: savePath))
            case .file:
                guard let data = selectedFileData, let name = selectedFilename else {
                    submissionState = .failure("No file selected.")
                    return false
                }
                try await session.run(.addTorrentByData(data, filename: name, savePath: savePath))
            }
            submissionState = .success
            return true
        } catch {
            submissionState = .failure(error.localizedDescription)
            return false
        }
    }

    func reset() {
        magnetURL = ""
        savePath = ""
        selectedFileData = nil
        selectedFilename = nil
        submissionState = .idle
    }
}
