import Foundation

/// What the app last knew about its active server. The app writes it, and the widget only reads it,
/// so the widget needs no password and sends no requests.
nonisolated struct WidgetSummary: Codable, Equatable, Sendable {
    struct Download: Codable, Equatable, Sendable, Identifiable {
        let id: String
        let name: String
        let progress: Double
        let timeLeft: String
    }

    static let kind = "TransfersWidget"
    static let maxDownloads = 3

    var serverName: String
    var date: Date
    var downloadSpeed: Int          // bytes/s
    var uploadSpeed: Int            // bytes/s
    var downloadingCount: Int
    var seedingCount: Int
    var downloads: [Download]

    // MARK: - Storage

    private static let key = "widgetSummary"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.OneRadStudio.qbremote") }

    static func load(from defaults: UserDefaults? = Self.defaults) -> WidgetSummary? {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(WidgetSummary.self, from: $0) }
    }

    /// Saves the summary, or removes it for `nil`.
    static func save(_ summary: WidgetSummary?, to defaults: UserDefaults? = Self.defaults) {
        defaults?.set(summary.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }
}
