//
//  SetTagsView.swift
//  qbremote
//

import SwiftUI

struct SetTagsView: View {
    private let onSuccess: () -> Void
    @State private var edit: TagEdit
    @State private var newTag = ""
    @State private var editor: TorrentEditor

    init(torrent: Torrent, session: QBServerSession?, activeServer: ActiveServer, onSuccess: @escaping () -> Void) {
        self.onSuccess = onSuccess
        self._edit = State(initialValue: TagEdit(tags: torrent.tagSet))
        self._editor = State(initialValue: TorrentEditor(activeServer: activeServer, session: session, torrentHash: torrent.hash))
    }

    private var isNewTagEmpty: Bool {
        newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var suggestions: [String] {
        editor.suggestions.filter { suggestion in
            !edit.tags.contains(suggestion)
                && (newTag.isEmpty || suggestion.localizedCaseInsensitiveContains(newTag))
        }
    }

    var body: some View {
        SubmissionSheet(
            title: "Manage Tags",
            successMessage: "Tags updated successfully!",
            state: editor.state,
            submit: { await editor.submit(edit.action) },
            onSuccess: onSuccess
        ) {
            // MARK: Current Tags
            Section("Current Tags") {
                if edit.tags.isEmpty {
                    Text("No tags set.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(edit.tags.sorted(), id: \.self) { tag in
                        HStack {
                            Text(tag)
                            Spacer()
                            Button {
                                edit.remove(tag)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundColor(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // MARK: Add Tag
            Section {
                HStack {
                    TextField("New Tag", text: $newTag)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { add(newTag) }

                    Button {
                        add(newTag)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .foregroundColor(isNewTagEmpty ? .secondary : .accentColor)
                    }
                    .disabled(isNewTagEmpty)
                    .buttonStyle(.plain)
                }

                SuggestionRows(suggestions: suggestions, icon: "plus.circle", onPick: add)
            } header: {
                Text("Add Tag")
            } footer: {
                Text("Select an existing tag or type a new one to assign it to the torrent.")
            }
        }
        .task { await editor.loadSuggestions(TorrentSuggestions.tags) }
    }

    private func add(_ tag: String) {
        edit.add(tag)
        newTag = ""
    }
}
