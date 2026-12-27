import Foundation

/// The user's choices for a torrent that is about to be added. Empty values use the server's defaults.
nonisolated struct AddTorrentOptions: Equatable, Sendable {
    var savePath = ""
    /// The server creates a category that does not exist yet.
    var category = ""
    var tags: [String] = []
    var startsPaused = false

    /// The form fields that qBittorrent 5.0 and later read, without the ones left at the default.
    var fields: [(name: String, value: String)] {
        var fields: [(name: String, value: String)] = []
        if !savePath.isEmpty { fields.append(("savepath", savePath)) }
        if !category.isEmpty { fields.append(("category", category)) }
        if !tags.isEmpty { fields.append(("tags", tags.joined(separator: ","))) }
        if startsPaused { fields.append(("stopped", "true")) }
        return fields
    }
}
