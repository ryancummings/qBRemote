import Foundation

@MainActor
final class MockQBittorrentAPIService: QBSessionAdapter {
    
    var baseURL: URL = URL(string: "http://localhost:8080")!
    
    var shouldFailLogin = false
    var requestError: (any Error)?
    
    var mockTorrents: [Torrent] = Torrent.mockData()
    var mockGlobalStats = GlobalStats(downloadSpeed: 3_000_000, uploadSpeed: 2_000_000, downloadedData: 10_000_000_000, uploadedData: 5_000_000_000)
    var mockCategories: [String: QBittorrentAPIService.TorrentCategory] = [
        "Movies": QBittorrentAPIService.TorrentCategory(name: "Movies", savePath: "/downloads/movies"),
        "Linux ISOs": QBittorrentAPIService.TorrentCategory(name: "Linux ISOs", savePath: "/downloads/iso"),
        "OS": QBittorrentAPIService.TorrentCategory(name: "OS", savePath: "/downloads/os")
    ]
    var mockTags: [String] = ["linux", "ubuntu", "debian", "arch", "pi", "4k", "creative commons"]
    
    private let simulate: Bool
    /// When the numbers last moved. Tests set it back to pass time.
    var lastTick = Date.now

    /// - Parameter simulate: When `true` (default), each read first moves speeds and progress
    ///   forward by the seconds since the last read. Tests pass `false` for fixed output.
    init(simulate: Bool = true) {
        self.simulate = simulate
    }

    private func advance() {
        guard simulate else { return }
        let ticks = Int(Date.now.timeIntervalSince(lastTick))
        guard ticks > 0 else { return }
        lastTick = .now
        // A long time in the background must not finish every download.
        for _ in 0..<min(ticks, 60) { simulateTick() }
    }

    private func simulateTick() {
        var totalDL = 0
        var totalUP = 0
        
        for i in 0..<mockTorrents.count {
            var torrent = mockTorrents[i]
            
            if torrent.state == .downloading {
                if torrent.downloadSpeed == 0 {
                    torrent.downloadSpeed = Int(Double.random(in: 500_000...2_000_000))
                }
                
                torrent.downloadSpeed = Self.fluctuate(torrent.downloadSpeed, in: 300_000...6_000_000)

                let bytesDownloaded = torrent.downloadSpeed
                torrent.completed += bytesDownloaded
                torrent.downloaded += bytesDownloaded
                
                // Update progress
                if torrent.size > 0 {
                    torrent.progress = Double(torrent.completed) / Double(torrent.size)
                }
                
                // Calculate ETA
                if torrent.downloadSpeed > 0 {
                    let remainingBytes = torrent.size - torrent.completed
                    torrent.eta = max(0, remainingBytes / torrent.downloadSpeed)
                }
                
                // Transition to seeding if completed
                if torrent.progress >= 1.0 {
                    torrent.progress = 1.0
                    torrent.completed = torrent.size
                    torrent.state = .uploading
                    torrent.downloadSpeed = 0
                    torrent.uploadSpeed = Int(Double.random(in: 100_000...500_000))
                    torrent.eta = 8640000 // Infinite
                }
                
            } else if torrent.state == .uploading {
                if torrent.uploadSpeed == 0 {
                    torrent.uploadSpeed = Int(Double.random(in: 50_000...300_000))
                }
                
                torrent.uploadSpeed = Self.fluctuate(torrent.uploadSpeed, in: 50_000...2_000_000)
                
                let bytesUploaded = torrent.uploadSpeed
                torrent.uploaded += bytesUploaded
                
                if torrent.size > 0 {
                    torrent.ratio = Double(torrent.uploaded) / Double(torrent.size)
                }
            }
            
            // Increment active duration if active
            if torrent.state == .downloading || torrent.state == .uploading {
                torrent.activeDuration += 1
            }
            
            totalDL += torrent.downloadSpeed
            totalUP += torrent.uploadSpeed
            
            mockTorrents[i] = torrent
        }
        
        mockGlobalStats = GlobalStats(
            downloadSpeed: totalDL,
            uploadSpeed: totalUP,
            downloadedData: mockGlobalStats.downloadedData + totalDL,
            uploadedData: mockGlobalStats.uploadedData + totalUP
        )
    }
    
    /// Varies a speed, and keeps it in a realistic range over time.
    private static func fluctuate(_ speed: Int, in range: ClosedRange<Int>) -> Int {
        let varied = Int(Double(speed) * Double.random(in: 0.8...1.2))
        return min(max(varied, range.lowerBound), range.upperBound)
    }

    func setSessionCookie(_ cookie: String?) {}
    
    func login(username: String, password: String) async throws -> String {
        if shouldFailLogin {
            throw QBError.loginFailed("Invalid username or password.")
        }
        return "mock_sid_12345"
    }
    
    func logout() async throws {}
    
    func getTorrents(filter: TorrentFilter) async throws -> [Torrent] {
        if let requestError { throw requestError }
        advance()
        switch filter {
        case .all: return mockTorrents
        case .active: return mockTorrents.filter { $0.uploadSpeed > 0 || $0.downloadSpeed > 0 }
        default: return mockTorrents.filter { $0.state.filter == filter }
        }
    }
    
    func getGlobalStats() async throws -> GlobalStats {
        if let requestError { throw requestError }
        advance()
        return mockGlobalStats
    }
    
    func getDefaultSavePath() async throws -> String {
        return "/downloads/default"
    }
    
    func getTorrentCategories() async throws -> [String: QBittorrentAPIService.TorrentCategory] {
        if let requestError { throw requestError }
        return mockCategories
    }
    
    var mockPreferences = ServerPreferences(
        listen_port: 6881, upnp: true, dl_limit: 0, up_limit: 0,
        alt_dl_limit: 10240, alt_up_limit: 10240, scheduler_enabled: false,
        schedule_from_hour: 8, schedule_from_min: 0,
        schedule_to_hour: 20, schedule_to_min: 0,
        schedule_days: 0,
        web_ui_port: 8080, use_https: false, dht: true, pex: true, lpd: true,
        encryption: 0, save_path: "/downloads", append_extension: true, preallocate_all: false
    )
    
    func getPreferences() async throws -> ServerPreferences {
        if let requestError { throw requestError }
        return mockPreferences
    }
    
    func setPreferences(_ preferences: ServerPreferences) async throws {
        if let requestError { throw requestError }
        // For the mock, just merge the updated values
        if let lp = preferences.listen_port { mockPreferences.listen_port = lp }
        if let upnp = preferences.upnp { mockPreferences.upnp = upnp }
        if let dl = preferences.dl_limit { mockPreferences.dl_limit = dl }
        if let up = preferences.up_limit { mockPreferences.up_limit = up }
        if let wp = preferences.web_ui_port { mockPreferences.web_ui_port = wp }
        if let uh = preferences.use_https { mockPreferences.use_https = uh }
    }
    
    func addTorrentByURL(_ magnetOrURL: String, options: AddTorrentOptions) async throws {
        try await add(name: URL(string: magnetOrURL)?.lastPathComponent ?? "New Torrent from URL", options: options)
    }

    func addTorrentByData(_ data: Data, filename: String, options: AddTorrentOptions) async throws {
        try await add(name: filename.isEmpty ? "Uploaded Torrent" : filename, options: options)
    }

    private func add(name: String, options: AddTorrentOptions) async throws {
        if let requestError { throw requestError }
        mockTorrents.append(Torrent(
            hash: UUID().uuidString.replacingOccurrences(of: "-", with: ""),
            name: name,
            state: options.startsPaused ? .stoppedDL : .downloading,
            progress: 0.0,
            downloadSpeed: options.startsPaused ? 0 : 100_000,
            size: 10_000_000,
            savePath: options.savePath.isEmpty ? "/downloads" : options.savePath,
            category: options.category,
            tags: options.tags.joined(separator: ","),
            eta: options.startsPaused ? 8_640_000 : 3600
        ))
        if !options.category.isEmpty { try await createCategory(options.category) }
        for tag in options.tags where !mockTags.contains(tag) { mockTags.append(tag) }
    }

    func pauseTorrents(hashes: [String]) async throws {
        if let requestError { throw requestError }
        for i in 0..<mockTorrents.count {
            if hashes.contains(mockTorrents[i].hash) {
                if mockTorrents[i].progress >= 1.0 {
                    mockTorrents[i].state = .pausedUP
                } else {
                    mockTorrents[i].state = .pausedDL
                }
                mockTorrents[i].downloadSpeed = 0
                mockTorrents[i].uploadSpeed = 0
                mockTorrents[i].eta = 8640000
            }
        }
    }
    
    func resumeTorrents(hashes: [String]) async throws {
        if let requestError { throw requestError }
        for i in 0..<mockTorrents.count {
            if hashes.contains(mockTorrents[i].hash) {
                if mockTorrents[i].progress >= 1.0 {
                    mockTorrents[i].state = .uploading
                    mockTorrents[i].uploadSpeed = Int(Double.random(in: 100_000...500_000))
                } else {
                    mockTorrents[i].state = .downloading
                    mockTorrents[i].downloadSpeed = Int(Double.random(in: 500_000...2_000_000))
                }
            }
        }
    }
    
    func deleteTorrents(hashes: [String], deleteFiles: Bool) async throws {
        if let requestError { throw requestError }
        mockTorrents.removeAll { hashes.contains($0.hash) }
    }
    
    func setTorrentLocation(hashes: [String], location: String) async throws {
        if let requestError { throw requestError }
        for i in 0..<mockTorrents.count {
            if hashes.contains(mockTorrents[i].hash) {
                mockTorrents[i].savePath = location
            }
        }
    }
    
    func setTorrentCategory(hashes: [String], category: String) async throws {
        if let requestError { throw requestError }
        guard category.isEmpty || mockCategories[category] != nil else { throw QBError.requestFailed(409) }
        for i in 0..<mockTorrents.count {
            if hashes.contains(mockTorrents[i].hash) {
                mockTorrents[i].category = category
            }
        }
        
    }

    func createCategory(_ category: String) async throws {
        if let requestError { throw requestError }
        guard mockCategories[category] == nil else { return }
        mockCategories[category] = QBittorrentAPIService.TorrentCategory(name: category, savePath: "/downloads/\(category.lowercased())")
    }
    
    func getTorrentTags() async throws -> [String] {
        if let requestError { throw requestError }
        return mockTags
    }
    
    func addTorrentTags(hashes: [String], tags: [String]) async throws {
        if let requestError { throw requestError }
        for i in 0..<mockTorrents.count {
            if hashes.contains(mockTorrents[i].hash) {
                var currentTags = mockTorrents[i].tags.split(separator: ",").map(String.init)
                for tag in tags {
                    if !currentTags.contains(tag) {
                        currentTags.append(tag)
                    }
                    if !mockTags.contains(tag) {
                        mockTags.append(tag)
                    }
                }
                mockTorrents[i].tags = currentTags.joined(separator: ",")
            }
        }
    }
    
    func removeTorrentTags(hashes: [String], tags: [String]) async throws {
        if let requestError { throw requestError }
        for i in 0..<mockTorrents.count {
            if hashes.contains(mockTorrents[i].hash) {
                var currentTags = mockTorrents[i].tags.split(separator: ",").map(String.init)
                currentTags.removeAll { tags.contains($0) }
                mockTorrents[i].tags = currentTags.joined(separator: ",")
            }
        }
    }

    // MARK: - Files

    private var filePriorities: [String: [Int: FilePriority]] = [:]

    /// Films get a subtitle and a text file, and everything else is a single file.
    func getTorrentFiles(hash: String) async throws -> [TorrentFile] {
        if let requestError { throw requestError }
        guard let torrent = mockTorrents.first(where: { $0.hash == hash }) else { throw QBError.requestFailed(404) }
        var parts = [(name: torrent.name, size: torrent.size)]
        if torrent.category == "Movies" {
            parts = [
                (name: "\(torrent.name)/\(torrent.name).mkv", size: torrent.size - 86_000),
                (name: "\(torrent.name)/Subtitles/English.srt", size: 82_000),
                (name: "\(torrent.name)/Read Me.txt", size: 4_000)
            ]
        }
        return parts.enumerated().map { index, part in
            TorrentFile(
                index: index, name: part.name, size: part.size, progress: torrent.progress,
                priority: filePriorities[hash]?[index] ?? .normal
            )
        }
    }

    func setFilePriority(hash: String, indexes: [Int], priority: FilePriority) async throws {
        if let requestError { throw requestError }
        for index in indexes { filePriorities[hash, default: [:]][index] = priority }
    }
}
