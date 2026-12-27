//
//  SettingsView.swift
//  qbremote
//

import SwiftUI
import SwiftData

struct SettingsView: View {
    @AppStorage("themePreference") private var themePreference: AppTheme = .system
    @AppStorage("isDemoMode") private var isDemoMode: Bool = false
    @AppStorage("isDeveloperUnlocked") private var isDeveloperUnlocked: Bool = false
    @AppStorage("showTipJarPopup") private var showTipJarPopup: Bool = true
    @AppStorage(DownloadMonitor.enabledKey) private var notifiesFinishedDownloads: Bool = false
    @State private var isNotificationDenied = false
    @State private var versionTapCount: Int = 0
    @State private var showTipJarSheet = false

    var body: some View {
        List {
            Section("Appearance") {
                Picker("Theme", selection: $themePreference) {
                    ForEach(AppTheme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
            }

            Section {
                Toggle("Finished Downloads", isOn: Binding(
                    get: { notifiesFinishedDownloads },
                    set: { isOn in
                        notifiesFinishedDownloads = isOn
                        Task { isNotificationDenied = !(await DownloadMonitor.shared.setEnabled(isOn)) }
                    }
                ))
                .accessibilityIdentifier("finished_downloads_toggle")
                if isNotificationDenied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    Link("Allow Notifications in Settings", destination: url)
                }
            } header: {
                Text("Notifications")
            } footer: {
                Text("The app checks the active server in the background. iOS decides when, so a notification can arrive much later than the download, or not at all if you force-quit the app or turn off Background App Refresh.")
            }

            Section("Support") {
                Toggle("Show Tip Jar on Launch", isOn: $showTipJarPopup)
                Button("Tip Jar") {
                    showTipJarSheet = true
                }
            }

            Section("About") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                    .contentShape(Rectangle())
                    .onTapGesture {
                        versionTapCount += 1
                        if versionTapCount >= 5 {
                            withAnimation {
                                isDeveloperUnlocked = true
                            }
                        }
                    }
                
                if isDeveloperUnlocked || isDemoMode {
                    Toggle("Demo Mode", isOn: $isDemoMode)
                        .accessibilityIdentifier("demo_mode_toggle")
                }

                LabeledContent("API", value: "qBittorrent WebUI v5.0")
                Link("qBittorrent API Reference", destination: URL(string: "https://github.com/qbittorrent/qBittorrent/wiki/WebUI-API-(qBittorrent-5.0)")!)
            }
        }
        .navigationTitle("Settings")
        .preferredColorScheme(themePreference.colorScheme)
        .sheet(isPresented: $showTipJarSheet) {
            TipJarView()
                .presentationDragIndicator(.visible)
        }
    }
}
