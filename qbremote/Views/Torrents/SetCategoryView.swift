//
//  SetCategoryView.swift
//  qbremote
//

import SwiftUI

struct SetCategoryView: View {
    private let original: String
    /// The torrents have different categories, so an empty field must not clear them all.
    private let isMixed: Bool
    private let onSuccess: () -> Void
    @State private var category: String
    @State private var editor: TorrentEditor

    /// - Parameter isSelection: The torrents come from a selection, so the filters must still show them.
    init(
        torrents: [Torrent], session: QBServerSession?, activeServer: ActiveServer, isSelection: Bool = false,
        onSuccess: @escaping () -> Void
    ) {
        let categories = Set(torrents.map(\.category))
        let original = categories.count == 1 ? categories.first ?? "" : ""
        self.original = original
        self.isMixed = categories.count > 1
        self.onSuccess = onSuccess
        self._category = State(initialValue: original)
        self._editor = State(initialValue: TorrentEditor(
            activeServer: activeServer, session: session, hashes: torrents.map(\.hash), onlyIfShown: isSelection
        ))
    }

    var body: some View {
        SubmissionSheet(
            title: "Set Category",
            successMessage: "Category updated successfully!",
            state: editor.state,
            canSubmit: !isMixed || !category.trimmingCharacters(in: .whitespaces).isEmpty,
            submit: { await editor.submit(.setCategory(category.trimmingCharacters(in: .whitespaces))) },
            onSuccess: onSuccess
        ) {
            Section {
                LabeledContent("Category") {
                    TextField(isMixed ? "Mixed" : "None", text: $category)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                SuggestionRows(suggestions: TorrentSuggestions.ranked(
                    editor.suggestions, matching: category == original ? "" : category
                )) { category = $0 }
            } footer: {
                Text("Select an existing category or type a new one to assign it.")
            }
        }
        .task { await editor.loadSuggestions(TorrentSuggestions.categories) }
    }
}
