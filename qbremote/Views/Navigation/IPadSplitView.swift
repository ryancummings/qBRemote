//
//  IPadSplitView.swift
//  qbremote
//

import SwiftUI

struct IPadSplitView: View {
    @Binding var sidebarSelection: RootView.Tab?
    let activeServer: ActiveServer
    @Binding var showAddServer: Bool

    var body: some View {
        NavigationSplitView {
            List(RootView.Tab.allCases, id: \.self, selection: $sidebarSelection) { tab in
                tab.label
            }
            .navigationTitle("qBRemote")
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemBackground))
            .safeAreaInset(edge: .bottom) {
                SidebarFooterGraphic(activeServer: activeServer)
            }
        } detail: {
            switch sidebarSelection ?? .torrents {
            case .torrents:
                NavigationStack {
                    TorrentListView(activeServer: activeServer)
                }
            case .servers:
                NavigationStack {
                    ServerListView(activeServer: activeServer, isShowingAddServer: $showAddServer)
                }
            case .settings:
                NavigationStack {
                    SettingsView()
                }
            }
        }
        .sheet(isPresented: $showAddServer) {
            NavigationStack {
                ServerEditView(profile: nil, isNew: true)
            }
            .presentationDragIndicator(.visible)
        }
    }
}
