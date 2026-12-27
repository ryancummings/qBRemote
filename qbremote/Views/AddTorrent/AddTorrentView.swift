//
//  AddTorrentView.swift
//  qbremote
//

import SwiftUI
import UniformTypeIdentifiers

struct AddTorrentView: View {
    let session: QBServerSession?
    let initialURL: URL?
    /// Runs after the server accepts the torrent, even if the user closed the sheet early.
    let onAdded: () -> Void
    /// Closes the screens behind the sheet. See `SubmissionSheet.onSuccess`.
    let onSuccess: () -> Void

    init(
        session: QBServerSession?, initialURL: URL? = nil,
        onAdded: @escaping () -> Void = {}, onSuccess: @escaping () -> Void = {}
    ) {
        self.session = session
        self.initialURL = initialURL
        self.onAdded = onAdded
        self.onSuccess = onSuccess
    }

    @State private var viewModel = AddTorrentViewModel()
    @State private var showFilePicker = false

    var body: some View {
        SubmissionSheet(
            title: "Add Torrent",
            confirmTitle: "Add",
            confirmIdentifier: "add_torrent_submit_button",
            successMessage: "Torrent added successfully!",
            state: viewModel.submissionState,
            canSubmit: viewModel.canSubmit,
            submit: { if await viewModel.submit() { onAdded() } },
            onSuccess: onSuccess
        ) {
            // MARK: Mode Picker
            Section {
                Picker("Add via", selection: $viewModel.mode) {
                    ForEach(AddTorrentMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))

            // MARK: URL / Magnet
            if viewModel.mode == .url {
                Section("Magnet Link or URL") {
                    TextField("magnet:?xt=urn:btih:…", text: $viewModel.magnetURL, axis: .vertical)
                        .accessibilityIdentifier("magnet_url_field")
                        .lineLimit(3...6)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
            }

            // MARK: File Picker
            if viewModel.mode == .file {
                Section(".torrent File") {
                    Button {
                        showFilePicker = true
                    } label: {
                        HStack {
                            Image(systemName: "doc.badge.plus")
                            if let name = viewModel.selectedFilename {
                                Text(name)
                                    .lineLimit(1)
                            } else {
                                Text("Choose .torrent File…")
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if viewModel.selectedFileData != nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                    .fileImporter(
                        isPresented: $showFilePicker,
                        allowedContentTypes: [UTType(filenameExtension: "torrent") ?? .data]
                    ) { result in
                        handleFilePick(result)
                    }
                }
            }

            // MARK: Options
            Section {
                categoryRow
                tagsRow
                newTagRow
                Toggle(isOn: $viewModel.startsPaused) {
                    Label("Start Paused", systemImage: "pause.circle")
                }
                .accessibilityIdentifier("start_paused_toggle")
            } header: {
                Text("Options")
            } footer: {
                Text("Start paused to choose the files of a .torrent file before the download begins. A magnet link shows its files only after it starts.")
            }

            // MARK: Save Path
            Section {
                TextField("Save Path (e.g., /downloads)", text: $viewModel.savePath)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                
                SuggestionRows(suggestions: TorrentSuggestions.ranked(
                    viewModel.suggestions.savePaths, matching: viewModel.savePath
                )) { viewModel.savePath = $0 }
            } footer: {
                Text("Leave blank to use the server's default download location.")
            }
        }
        .onAppear {
            if let session {
                viewModel.configure(session: session, initialURL: initialURL)
                Task {
                    await viewModel.loadSuggestions()
                }
            }
        }
    }

    // MARK: - Option Rows

    private var categoryRow: some View {
        HStack {
            Label("Category", systemImage: "square.grid.2x2")
            TextField("None", text: $viewModel.category)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("add_category_field")
            if !viewModel.suggestions.categories.isEmpty {
                Menu("Choose Category", systemImage: "chevron.up.chevron.down") {
                    Button("None") { viewModel.category = "" }
                    ForEach(viewModel.suggestions.categories, id: \.self) { category in
                        Button(category) { viewModel.category = category }
                    }
                }
                .labelStyle(.iconOnly)
            }
        }
    }

    private var tagsRow: some View {
        HStack {
            Label("Tags", systemImage: "tag")
            Spacer()
            Text(viewModel.tagEdit.tags.isEmpty ? "None" : viewModel.tagEdit.tags.sorted().joined(separator: ", "))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
            if !viewModel.knownTags.isEmpty {
                Menu("Choose Tags", systemImage: "chevron.up.chevron.down") {
                    ForEach(viewModel.knownTags, id: \.self) { tag in
                        Toggle(tag, isOn: Binding(
                            get: { viewModel.tagEdit.tags.contains(tag) },
                            set: { _ in viewModel.toggleTag(tag) }
                        ))
                    }
                }
                .menuActionDismissBehavior(.disabled)
                .labelStyle(.iconOnly)
            }
        }
    }

    private var newTagRow: some View {
        HStack {
            TextField("New Tag", text: $viewModel.newTag)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { viewModel.addNewTag() }
            Button("Add Tag", systemImage: "plus.circle.fill") { viewModel.addNewTag() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(viewModel.newTag.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    // MARK: - Helpers

    private func handleFilePick(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            guard url.startAccessingSecurityScopedResource() else { return }
            defer { url.stopAccessingSecurityScopedResource() }
            viewModel.selectedFilename = url.lastPathComponent
            viewModel.selectedFileData = try? Data(contentsOf: url)
        case .failure(let error):
            print("[AddTorrent] File pick error: \(error)")
        }
    }
}
