import Foundation

/// The sample servers and sample data for Demo Mode and UI tests.
@MainActor
enum DemoServer {

    /// Never inserted into SwiftData. The fixed IDs keep the followed server, list rows, and
    /// screenshots stable. The addresses vary to show HTTPS, another port, and no port.
    static let profiles: [ServerProfile] = [
        ServerProfile(id: id(1), name: "Demo Server", host: "demo.local", port: 8080, username: "demo", isActive: true),
        ServerProfile(id: id(2), name: "Home NAS", host: "192.168.1.42", port: 8080),
        ServerProfile(id: id(3), name: "Seedbox", host: "seedbox.example.com", port: 443, useHTTPS: true),
        ServerProfile(id: id(4), name: "Office Rack", host: "10.0.0.15", port: 9091),
        ServerProfile(id: id(5), name: "Media Server", host: "media.lan", port: nil)
    ]

    /// One service for every session, so that each screen sees the same torrents and settings.
    /// The numbers move in Demo Mode and stay fixed in UI tests and store screenshots.
    static let service = MockQBittorrentAPIService(simulate: !isUITest)

    /// Whether new sessions use the sample data instead of the network.
    static var isInUse: Bool {
        UserDefaults.standard.bool(forKey: "isDemoMode") || isUITest
    }

    private static var isUITest: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-isUITest")
        #else
        return false
        #endif
    }

    private static func id(_ number: UInt8) -> UUID {
        UUID(uuid: (0xDE, 0x50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
    }
}
