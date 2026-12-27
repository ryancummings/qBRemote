import Foundation

/// One file in a torrent.
nonisolated struct TorrentFile: Identifiable, Decodable, Equatable, Sendable {
    let index: Int
    /// The path inside the torrent, such as `Show/Season 1/Episode 1.mkv`.
    let name: String
    let size: Int               // bytes
    var progress: Double        // 0.0–1.0
    var priority: FilePriority

    var id: Int { index }

    var filename: String { (name as NSString).lastPathComponent }

    /// The folder inside the torrent, or an empty string for a file at the top.
    var folder: String { (name as NSString).deletingLastPathComponent }

    var progressPercent: Double { min(max(progress, 0), 1) }
}

nonisolated enum FilePriority: Int, CaseIterable, Identifiable, Decodable, Sendable {
    case skip    = 0
    case normal  = 1
    case high    = 6
    case maximum = 7

    var id: Int { rawValue }

    init(from decoder: Decoder) throws {
        // The desktop app can store other values for a normal priority.
        self = FilePriority(rawValue: try decoder.singleValueContainer().decode(Int.self)) ?? .normal
    }

    var displayName: String {
        switch self {
        case .skip:    return "Do Not Download"
        case .normal:  return "Normal"
        case .high:    return "High"
        case .maximum: return "Maximum"
        }
    }

    var icon: String {
        switch self {
        case .skip:    return "nosign"
        case .normal:  return "equal.circle"
        case .high:    return "chevron.up.circle"
        case .maximum: return "chevron.up.2"
        }
    }
}
