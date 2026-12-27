//
//  TorrentListView.swift
//  qbremote
//

import SwiftUI

struct TorrentListView: View {
    let activeServer: ActiveServer
    @State private var opened: OpenedTorrent?
    @State private var isSelecting = false
    @State private var selectedHashes: Set<String> = []
    /// Why a deletion did not start.
    @State private var selectionNotice: String?
    @State private var deletion: TorrentGroup?
    @State private var categoryChange: TorrentGroup?
    @State private var showAddTorrent = false
    @State private var showFilterSheet = false

    var body: some View {
        @Bindable var browsing = activeServer.browsing
        VStack(spacing: 0) {
            // Fixed Top Bar explicitly in layout instead of relying on safeAreaInset which is buggy with ScrollViews on iOS 17
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    selectionToggle
                    FilterPickerView(
                        activeFilter: $browsing.activeFilter,
                        connectionStateID: "\(activeServer.url)-\(activeServer.connectionStatus.label)"
                    )
                }
                Divider()
            }
            .background(.bar)

            mainContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isSelecting {
                TorrentSelectionBar(
                    torrents: selectedTorrents,
                    notice: selectionNotice,
                    perform: { action in
                        activeServer.start(action, on: selectedTorrents, in: activeServer.serverSession)
                        endSelection()
                    },
                    setCategory: { categoryChange = group(selectedTorrents, isSelection: true) },
                    delete: { deletion = group(selectedTorrents, isSelection: true) }
                )
            } else if UIDevice.current.userInterfaceIdiom != .pad, let stats = activeServer.stats {
                HStack(spacing: 16) {
                    Label("DL: \(stats.downloadSpeed.speedString)", systemImage: "arrow.down")
                        .foregroundStyle(.blue)
                    
                    Label("UP: \(stats.uploadSpeed.speedString)", systemImage: "arrow.up")
                        .foregroundStyle(.green)
                    
                    Text("•")
                        .foregroundStyle(.secondary)
                    
                    Text("\(activeServer.browsing.filteredTorrents.count) torrents")
                        .foregroundStyle(.secondary)
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial)
                .clipShape(Capsule())
                .shadow(color: .black.opacity(0.1), radius: 5, x: 0, y: 2)
                .padding(.bottom, 8)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $browsing.searchQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search torrents")
        .toolbar {
            // Connection status dot — top-left
            ToolbarItem(placement: .navigationBarLeading) {
                ConnectionStatusView(activeServer: activeServer)
            }

            // Primary Actions — top-right (Sort, Add)
            ToolbarItemGroup(placement: .primaryAction) {
                if isSelecting {
                    Button(isAllSelected ? "Select None" : "Select All") { toggleAll() }
                        .disabled(activeServer.browsing.filteredTorrents.isEmpty)
                        .accessibilityIdentifier("select_all_button")
                }
                Menu {
                    Picker("Sort By", selection: $browsing.activeSortOption) {
                        ForEach(TorrentSortOption.allCases) { option in
                            Label(option.rawValue, systemImage: option.icon)
                                .tag(option)
                        }
                    }
                    
                    Divider()
                    
                    Button {
                        activeServer.browsing.sortAscending.toggle()
                    } label: {
                        Label(activeServer.browsing.sortAscending ? "Ascending" : "Descending",
                              systemImage: activeServer.browsing.sortAscending ? "arrow.up" : "arrow.down")
                    }
                } label: {
                    Label("Sort Torrents", systemImage: "arrow.up.arrow.down")
                }
                
                Button { showFilterSheet = true } label: {
                    Label("Advanced Filters", systemImage: activeServer.browsing.hasActiveFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                
                Button { showAddTorrent = true } label: {
                    Label("Add Torrent", systemImage: "plus")
                }
            }
        }
        .onChange(of: activeServer.serverSession.map(ObjectIdentifier.init)) { _, _ in
            // The torrents belong to the previous session. Another window can switch servers.
            opened = nil
            deletion = nil
            categoryChange = nil
            endSelection()
        }
        .onChange(of: selectedHashes) { _, _ in selectionNotice = nil }
        .alert(
            deletion?.deletionTitle ?? "",
            isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
            presenting: deletion
        ) { group in
            Button(group.torrents.count == 1 ? "Delete Torrent Only" : "Delete Torrents Only", role: .destructive) {
                delete(group, files: false)
            }
            Button("Delete With Files", role: .destructive) { delete(group, files: true) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Deleted files cannot be restored.")
        }
        .sheet(item: $categoryChange) { group in
            SetCategoryView(torrents: group.torrents, session: group.session, activeServer: activeServer, isSelection: group.isSelection) {
                endSelection()
            }
        }
        .sheet(item: $opened) { opened in
            NavigationStack {
                TorrentDetailView(
                    torrent: opened.torrent, session: opened.session, activeServer: activeServer
                )
            }
            .presentationDragIndicator(.visible)
            .presentationSizing(.page)
        }
        .sheet(isPresented: $showAddTorrent) {
            NavigationStack {
                AddTorrentView(session: activeServer.serverSession, onAdded: {
                    Task { await activeServer.refresh() }
                })
            }
            .presentationDragIndicator(.visible)
            .presentationSizing(.form)
        }
        .sheet(isPresented: $showFilterSheet) {
            TorrentFilterSheetView(browsing: activeServer.browsing)
                .presentationDragIndicator(.visible)
                .presentationSizing(.form)
        }
    }

    // MARK: - Main Content Layout 

    @ViewBuilder
    private var mainContent: some View {
        ZStack {
            if (activeServer.isLoading || activeServer.connectionStatus == .connecting) && activeServer.error == nil {
                VStack(spacing: 16) {
                    ProgressView()
                        .scaleEffect(1.2)
                    
                    if activeServer.connectionStatus == .connecting {
                        Text("Connecting to \(activeServer.name.isEmpty ? "server" : activeServer.name)…")
                            .font(.headline)
                        Text("Establishing connection")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    } else {
                        Text("Loading torrents…")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemBackground))
                .zIndex(1)

            } else if let errorMsg = activeServer.error, activeServer.torrents.isEmpty {
                connectionErrorView(errorMsg)
                    .zIndex(2)

            } else if activeServer.browsing.filteredTorrents.isEmpty {
                // Empty state but filters still showed above
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: activeServer.browsing.searchQuery.isEmpty ? "tray" : "magnifyingglass")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                    Text(activeServer.browsing.searchQuery.isEmpty
                         ? "No \(activeServer.browsing.activeFilter == .all ? "" : activeServer.browsing.activeFilter.rawValue.lowercased() + " ")torrents"
                         : "No results for \"\(activeServer.browsing.searchQuery)\"")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)

            } else {
                torrentList
            }
        }
        .refreshable {
            await activeServer.refresh()
        }
    }

    // MARK: - Connection Error View

    @ViewBuilder
    private func connectionErrorView(_ message: String) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("Connection Error")
                .font(.title2)
                .fontWeight(.semibold)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                activeServer.retry()
            } label: {
                Label("Retry", systemImage: "arrow.clockwise")
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - List

    private var torrentList: some View {
        List {
            if let actionError = activeServer.actionError {
                ActionErrorRow(message: actionError) { activeServer.dismissActionError() }
            }

            // Non-fatal error banner (stale data still showing)
            if let errorMsg = activeServer.error {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMsg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Color.orange.opacity(0.1))
            }

            ForEach(activeServer.browsing.filteredTorrents) { torrent in
                row(torrent)
            }
        }
        .listStyle(.plain)
        .listRowSpacing(10)
        .contentMargins(.top, 10, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func row(_ torrent: Torrent) -> some View {
        TorrentRowView(
            torrent: torrent,
            isPending: activeServer.pendingHashes.contains(torrent.hash),
            isSelected: isSelecting ? selectedHashes.contains(torrent.hash) : nil,
            onTap: {
                if isSelecting {
                    selectedHashes.formSymmetricDifference([torrent.hash])
                } else {
                    opened = OpenedTorrent(torrent: torrent, session: activeServer.serverSession)
                }
            },
            perform: { activeServer.start($0, on: [torrent], in: activeServer.serverSession) }
        )
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if !isSelecting { pauseResumeButton(torrent).tint(torrent.state.isPaused ? .green : .orange) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // No destructive role, because that removes the row before the user confirms.
            if !isSelecting {
                Button("Delete", systemImage: "trash") { deletion = group([torrent]) }.tint(.red)
                Button("Category", systemImage: "folder") { categoryChange = group([torrent]) }.tint(.blue)
            }
        }
        .contextMenu {
            if !isSelecting {
                pauseResumeButton(torrent)
                Button("Set Category", systemImage: "folder") { categoryChange = group([torrent]) }
                Button("Select", systemImage: "checkmark.circle") {
                    isSelecting = true
                    selectedHashes = [torrent.hash]
                }
                Button("Delete", systemImage: "trash", role: .destructive) { deletion = group([torrent]) }
            }
        }
    }

    private func pauseResumeButton(_ torrent: Torrent) -> some View {
        let isPaused = torrent.state.isPaused
        return Button(isPaused ? "Resume" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill") {
            activeServer.start(isPaused ? .resume : .pause, on: [torrent], in: activeServer.serverSession)
        }
    }

    // MARK: - Selection

    /// Only torrents in view count, so that an action never reaches one that a filter hides.
    private var selectedTorrents: [Torrent] {
        activeServer.browsing.filteredTorrents.filter { selectedHashes.contains($0.hash) }
    }

    private var selectionToggle: some View {
        Button {
            if isSelecting { endSelection() } else { isSelecting = true }
        } label: {
            Label(isSelecting ? "Stop Selecting" : "Select Torrents",
                  systemImage: isSelecting ? "xmark.circle.fill" : "checklist")
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelecting ? Color.accentColor : Color.primary)
        .padding(.leading, 8)
        .accessibilityIdentifier("select_torrents_button")
    }

    private var isAllSelected: Bool {
        !selectedTorrents.isEmpty && selectedTorrents.count == activeServer.browsing.filteredTorrents.count
    }

    private func toggleAll() {
        selectedHashes = isAllSelected ? [] : Set(activeServer.browsing.filteredTorrents.map(\.hash))
    }

    private func endSelection() {
        isSelecting = false
        selectedHashes = []
        selectionNotice = nil
    }

    private func group(_ torrents: [Torrent], isSelection: Bool = false) -> TorrentGroup {
        TorrentGroup(torrents: torrents, session: activeServer.serverSession, isSelection: isSelection)
    }

    private func delete(_ group: TorrentGroup, files: Bool) {
        let action = TorrentAction.delete(files: files)
        if !group.isSelection {
            activeServer.start(action, on: group.torrents, in: group.session)
        } else if !activeServer.startIfShown(action, on: group.torrents, in: group.session) {
            selectionNotice = "Nothing deleted, because the list changed. Check your selection."
            return
        }
        endSelection()
    }
}

/// The torrent on the detail screen, with the session it came from.
private struct OpenedTorrent: Identifiable {
    let torrent: Torrent
    let session: QBServerSession?

    var id: String { torrent.id }
}

/// The torrents that an alert or a sheet is about, with the session they came from.
private struct TorrentGroup: Identifiable {
    let id = UUID()
    let torrents: [Torrent]
    let session: QBServerSession?
    /// The user selected the torrents in the list, instead of opening one torrent's menu.
    let isSelection: Bool

    var deletionTitle: String {
        if torrents.count == 1, let torrent = torrents.first { return "Delete \"\(torrent.name)\"?" }
        return "Delete \(torrents.count) torrents?"
    }
}
