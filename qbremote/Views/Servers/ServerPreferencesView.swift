//
//  ServerPreferencesView.swift
//  qbremote
//

import SwiftUI
import SwiftData

struct ServerPreferencesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    
    let profile: ServerProfile
    @State private var viewModel: ServerPreferencesViewModel
    @State private var showConnectivityWarning = false

    /// - Parameter viewModel: Injection seam for tests/previews. Pass a
    ///   pre-configured (already-loaded) view model to render a deterministic
    ///   state without waiting on the `onAppear` network load. Production call
    ///   sites omit it and get the default empty view model.
    init(profile: ServerProfile, viewModel: ServerPreferencesViewModel? = nil) {
        self.profile = profile
        self._viewModel = State(initialValue: viewModel ?? ServerPreferencesViewModel())
    }

    var body: some View {
        NavigationStack {
            Form {
                if viewModel.isLoading {
                    ProgressView("Loading preferences...")
                        .frame(maxWidth: .infinity, alignment: .center)
                } else if let draft = Binding($viewModel.draft) {
                    preferencesForm(draft)
                }
            }
            .navigationTitle("Server Config")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard viewModel.validate() else { return }
                        if viewModel.hasConnectionSettingsChanged {
                            showConnectivityWarning = true
                        } else {
                            performSave()
                        }
                    }
                    .disabled(viewModel.isSaving)
                }
            }
            .alert("Error", isPresented: $viewModel.showError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage)
            }
            .alert("Connectivity Warning", isPresented: $showConnectivityWarning) {
                Button("Cancel", role: .cancel) {}
                Button("Save and Reconnect", role: .destructive) {
                    performSave()
                }
            } message: {
                if viewModel.isDirectConnection {
                    Text("You have changed connection settings (Web UI Port or HTTPS). If these are incorrect, you may lose connection to the server. Continue?")
                } else {
                    Text("You have changed connection settings (Web UI Port or HTTPS). The app reaches this server at a different address, such as a reverse proxy, and will keep that address. You may lose connection until you update the proxy or edit the server. Continue?")
                }
            }
        }
        .onAppear {
            viewModel.configure(with: profile, context: modelContext)
            Task {
                await viewModel.loadPreferences()
            }
        }
        .presentationSizing(.form)
    }
    
    private func performSave() {
        Task {
            if await viewModel.savePreferences() {
                dismiss()
            }
        }
    }

    @ViewBuilder
    private func preferencesForm(_ draft: Binding<ServerPreferencesDraft>) -> some View {
        let values = draft.values
        // Connection
        Section("Connection") {
            TextField("Listen Port", text: draft.listenPort)
                .keyboardType(.numberPad)
            
            Toggle("Use UPnP / NAT-PMP port forwarding from my router", isOn: values.upnp.replacingNil(with: false))
        }
        
        // Speed Limits
        Section("Global Speed Limits (0 = ∞)") {
            HStack {
                Text("Download:")
                TextField("0", text: draft.downloadLimit)
                    .keyboardType(.numberPad)
                Text("KB/s")
            }
            HStack {
                Text("Upload:")
                TextField("0", text: draft.uploadLimit)
                    .keyboardType(.numberPad)
                Text("KB/s")
            }
        }
        
        // Alternative Rate Limits
        Section("Alternative Rate Limits") {
            Toggle("Schedule Alt Limits", isOn: values.scheduler_enabled.replacingNil(with: false))
            
            if values.scheduler_enabled.wrappedValue == true {
                DatePicker("From", selection: Self.time(values.schedule_from_hour, values.schedule_from_min, defaultHour: 8), displayedComponents: .hourAndMinute)
                
                DatePicker("To", selection: Self.time(values.schedule_to_hour, values.schedule_to_min, defaultHour: 20), displayedComponents: .hourAndMinute)
                
                Picker("Days", selection: values.schedule_days.replacingNil(with: 0)) {
                    Text("Everyday").tag(0)
                    Text("Weekday").tag(1)
                    Text("Weekend").tag(2)
                    Text("Monday").tag(3)
                    Text("Tuesday").tag(4)
                    Text("Wednesday").tag(5)
                    Text("Thursday").tag(6)
                    Text("Friday").tag(7)
                    Text("Saturday").tag(8)
                    Text("Sunday").tag(9)
                }
            }
            
            HStack {
                Text("Download:")
                TextField("∞", text: draft.altDownloadLimit)
                    .keyboardType(.numberPad)
                Text("KB/s")
            }
            HStack {
                Text("Upload:")
                TextField("∞", text: draft.altUploadLimit)
                    .keyboardType(.numberPad)
                Text("KB/s")
            }
        }
        
        // Web UI
        Section(content: {
            TextField("Web UI Port", text: draft.webUIPort)
                .keyboardType(.numberPad)
            
            Toggle("Use HTTPS instead of HTTP", isOn: values.use_https.replacingNil(with: false))
        }, header: {
            Text("Web UI")
        }, footer: {
            if profile.useHTTPS {
                Text("Note: You are currently connected using HTTPS. Disabling this option on the server may cause connection loss unless properly configured.")
            } else {
                Text("Note: You are currently connected using HTTP. Enabling this option on the server may cause connection loss unless your SSL certificates are properly set up.")
            }
        })
        
        // BitTorrent
        Section("BitTorrent") {
            Toggle("Enable DHT (decentralized network)", isOn: values.dht.replacingNil(with: false))
            Toggle("Enable PeX (Peer Exchange)", isOn: values.pex.replacingNil(with: false))
            Toggle("Enable Local Peer Discovery", isOn: values.lpd.replacingNil(with: false))
            
            Picker("Encryption Mode", selection: values.encryption.replacingNil(with: 0)) {
                Text("Prefer Encryption").tag(0)
                Text("Force on").tag(1)
                Text("Force off").tag(2)
            }
        }
        
        // Downloads
        Section("Downloads") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Downloads Directory").font(.caption).foregroundStyle(.secondary)
                TextField("Default Save Path", text: values.save_path.replacingNil(with: ""))
            }
            
            Toggle("Append .!qB extension to incomplete files", isOn: values.append_extension.replacingNil(with: false))
            
            Toggle("Pre-allocate disk space for all files", isOn: values.preallocate_all.replacingNil(with: false))
        }
    }
    /// Joins the server's separate hour and minute into one date for a picker.
    private static func time(_ hour: Binding<Int?>, _ minute: Binding<Int?>, defaultHour: Int) -> Binding<Date> {
        Binding(
            get: {
                let components = DateComponents(hour: hour.wrappedValue ?? defaultHour, minute: minute.wrappedValue ?? 0)
                return Calendar.current.date(from: components) ?? Date()
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                hour.wrappedValue = components.hour
                minute.wrappedValue = components.minute
            }
        )
    }
}

private extension Binding {
    /// Shows a setting that the server did not report as `value`, without changing it.
    func replacingNil<Wrapped: Sendable>(with value: Wrapped) -> Binding<Wrapped> where Value == Wrapped? {
        Binding<Wrapped>(get: { wrappedValue ?? value }, set: { wrappedValue = $0 })
    }
}
