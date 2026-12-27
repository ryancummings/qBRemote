//
//  RootView.swift
//  qbremote
//

import SwiftUI
import SwiftData

struct IncomingURLAction: Identifiable {
    let id = UUID()
    let url: URL
}

struct RootView: View {
    @AppStorage("isDemoMode") private var isDemoMode: Bool = false
    @Query(sort: \ServerProfile.createdAt) private var profiles: [ServerProfile]
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    @State private var activeServer = ActiveServer()
    @State private var selectedTab: Tab = .torrents
    @State private var showAddServer = false
    @State private var showSettings = false
    @State private var showTipJarSheet = false
    @State private var incomingAction: IncomingURLAction?
    
    @AppStorage("showTipJarPopup") private var showTipJarPopup: Bool = true
    @AppStorage("appLaunchCount") private var appLaunchCount: Int = 0

    // iPad sidebar selection
    @State private var sidebarSelection: Tab? = .torrents

    enum Tab: String, CaseIterable {
        case torrents, servers, settings

        var label: some View {
            switch self {
            case .torrents: return Label("Torrents", systemImage: "arrow.down.circle.fill")
            case .servers:  return Label("Servers",  systemImage: "server.rack")
            case .settings: return Label("Settings", systemImage: "gear")
            }
        }
    }

    var activeProfile: ServerProfile? {
        ActiveServer.profile(in: isDemoMode ? DemoServer.profiles : profiles)
    }

    var body: some View {
        Group {
            if profiles.isEmpty && !isDemoMode {
                onboardingView
            } else {
                adaptiveNavigation
            }
        }
        .onChange(of: activeProfile?.id) { _, _ in
            activeServer.follow(activeProfile)
        }
        .onChange(of: activeProfile?.lastUpdated) { _, _ in
            activeServer.follow(activeProfile)
        }
        .onChange(of: isDemoMode) { _, newValue in
            if newValue {
                showSettings = false
            }
            activeServer.follow(activeProfile)
        }
        .onChange(of: scenePhase) { _, phase in
            activeServer.scenePhaseChanged(to: phase)
            if phase != .active, !isDemoMode, let lastUpdated = activeServer.lastUpdated {
                WidgetPublisher.publish(activeServer.torrents, serverName: activeServer.name, date: lastUpdated)
            }
            if phase == .background { Task { await BackgroundRefresh.schedule() } }
        }
        .onChange(of: activeServer.profileID) { previous, _ in
            if previous != nil { WidgetPublisher.clear() }
        }
        .onChange(of: activeServer.lastUpdated) { _, lastUpdated in
            guard lastUpdated != nil, !isDemoMode, let activeProfile, activeProfile.id == activeServer.profileID else { return }
            DownloadMonitor.shared.noteRefresh(of: activeServer.torrents, from: activeProfile)
        }
        .onAppear {
            activeServer.follow(activeProfile)
            
            let isUITest = ProcessInfo.processInfo.arguments.contains("-isUITest")
            if !isUITest && !isDemoMode {
                appLaunchCount += 1
                if showTipJarPopup && appLaunchCount >= 5 && appLaunchCount % 5 == 0 {
                    // Delay slightly to allow onOpenURL to trigger first
                    Task {
                        try? await Task.sleep(for: .seconds(0.5))
                        if incomingAction == nil {
                            showTipJarSheet = true
                        }
                    }
                }
            }
        }
        .onOpenURL { url in
            incomingAction = IncomingURLAction(url: url)
        }
        .sheet(item: $incomingAction) { action in
            NavigationStack {
                ExternalAddTorrentFlowView(
                    url: action.url,
                    profiles: profiles,
                    onDismiss: {
                        incomingAction = nil
                        Task { await activeServer.refreshAutomatically() }
                    }
                )
            }
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showTipJarSheet) {
            TipJarView()
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Onboarding

    private var onboardingView: some View {
        NavigationStack {
            ContentUnavailableView {
                Label {
                    Text("No Server Configured")
                } icon: {
                    Color.primary
                        .mask {
                            Image("AppLogo")
                                .resizable()
                                .scaledToFit()
                                .colorInvert()
                                .luminanceToAlpha()
                        }
                        .frame(width: 80, height: 80)
                }
            } description: {
                Text("Add your qBittorrent server to get started.")
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: { showSettings = true }) {
                        Image(systemName: "gear")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Server") { showAddServer = true }
                }
            }
        }
        .sheet(isPresented: $showAddServer) {
            NavigationStack {
                ServerEditView(profile: nil, isNew: true)
            }
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showSettings = false }
                        }
                    }
            }
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Adaptive Navigation (iPhone: TabView, iPad: NavigationSplitView)

    @ViewBuilder
    private var adaptiveNavigation: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            IPadSplitView(
                sidebarSelection: $sidebarSelection,
                activeServer: activeServer,
                showAddServer: $showAddServer
            )
        } else {
            IPhoneTabView(
                selectedTab: $selectedTab,
                activeServer: activeServer,
                showAddServer: $showAddServer
            )
        }
    }
}
