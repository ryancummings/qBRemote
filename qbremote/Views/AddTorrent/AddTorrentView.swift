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

            // MARK: Save Path
            Section {
                TextField("Save Path (e.g., /downloads)", text: $viewModel.savePath)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                
                SuggestionRows(suggestions: TorrentSuggestions.ranked(
                    viewModel.savePathSuggestions, matching: viewModel.savePath
                )) { viewModel.savePath = $0 }
            } footer: {
                Text("Leave blank to use the server's default download location.")
            }
        }
        .onAppear {
            if let session {
                viewModel.configure(session: session, initialURL: initialURL)
                Task {
                    await viewModel.loadSavePathSuggestions()
                }
            }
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
