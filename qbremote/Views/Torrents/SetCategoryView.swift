//
//  SetCategoryView.swift
//  qbremote
//

import SwiftUI

struct SetCategoryView: View {
    private let original: String
    private let onSuccess: () -> Void
    @State private var category: String
    @State private var editor: TorrentEditor

    init(torrent: Torrent, session: QBServerSession?, activeServer: ActiveServer, onSuccess: @escaping () -> Void) {
        self.original = torrent.category
        self.onSuccess = onSuccess
        self._category = State(initialValue: torrent.category)
        self._editor = State(initialValue: TorrentEditor(activeServer: activeServer, session: session, torrentHash: torrent.hash))
    }

    var body: some View {
        SubmissionSheet(
            title: "Set Category",
            successMessage: "Category updated successfully!",
            state: editor.state,
            submit: { await editor.submit(.setCategory(category)) },
            onSuccess: onSuccess
        ) {
            Section {
                LabeledContent("Category") {
                    TextField("None", text: $category)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                SuggestionRows(suggestions: TorrentSuggestions.ranked(
                    editor.suggestions, matching: category == original ? "" : category
                )) { category = $0 }
            } footer: {
                Text("Select an existing category or type a new one to assign it to the torrent.")
            }
        }
        .task { await editor.loadSuggestions(TorrentSuggestions.categories) }
    }
}
