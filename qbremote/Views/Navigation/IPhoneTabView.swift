//
//  IPhoneTabView.swift
//  qbremote
//

import SwiftUI

struct IPhoneTabView: View {
    @Binding var selectedTab: RootView.Tab
    let activeServer: ActiveServer
    @Binding var showAddServer: Bool

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                TorrentListView(activeServer: activeServer)
            }
            .tag(RootView.Tab.torrents)
            .tabItem { RootView.Tab.torrents.label }

            NavigationStack {
                ServerListView(activeServer: activeServer, isShowingAddServer: $showAddServer)
            }
            .tag(RootView.Tab.servers)
            .tabItem { RootView.Tab.servers.label }

            NavigationStack {
                SettingsView()
            }
            .tag(RootView.Tab.settings)
            .tabItem { RootView.Tab.settings.label }
        }
        .sheet(isPresented: $showAddServer) {
            NavigationStack {
                ServerEditView(profile: nil, isNew: true)
            }
            .presentationDragIndicator(.visible)
        }
    }
}
