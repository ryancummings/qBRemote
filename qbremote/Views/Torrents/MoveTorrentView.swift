//
//  MoveTorrentView.swift
//  qbremote
//

import SwiftUI

struct MoveTorrentView: View {
    private let original: String
    private let onSuccess: () -> Void
    @State private var savePath: String
    @State private var editor: TorrentEditor

    init(torrent: Torrent, session: QBServerSession?, activeServer: ActiveServer, onSuccess: @escaping () -> Void) {
        self.original = torrent.savePath
        self.onSuccess = onSuccess
        self._savePath = State(initialValue: torrent.savePath)
        self._editor = State(initialValue: TorrentEditor(activeServer: activeServer, session: session, torrentHash: torrent.hash))
    }

    var body: some View {
        SubmissionSheet(
            title: "Move Torrent",
            successMessage: "Location updated successfully!",
            state: editor.state,
            canSubmit: !savePath.trimmingCharacters(in: .whitespaces).isEmpty,
            submit: { await editor.submit(.move(to: savePath)) },
            onSuccess: onSuccess
        ) {
            Section {
                LabeledContent("Save Path") {
                    TextField("/downloads", text: $savePath)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                SuggestionRows(suggestions: TorrentSuggestions.ranked(
                    editor.suggestions, matching: savePath == original ? "" : savePath
                )) { savePath = $0 }
            } footer: {
                Text("The torrent data will be moved to this new location on the server.")
            }
        }
        .task { await editor.loadSuggestions(TorrentSuggestions.savePaths) }
    }
}
