import Foundation

/// Values already in use on a server, offered while the user types.
enum TorrentSuggestions {

    /// The suggestions for a new torrent.
    struct NewTorrent {
        var savePaths: [String] = []
        var categories: [String] = []
        var tags: [String] = []
    }

    static func newTorrent(from session: QBServerSession) async -> NewTorrent {
        let defaultPath = await session.runUnlessRejected(.defaultSavePath) ?? ""
        let categories = await session.runUnlessRejected(.torrentCategories) ?? [:]
        let torrents = await session.runUnlessRejected(.torrents()) ?? []
        return NewTorrent(
            savePaths: unique([defaultPath] + categories.values.map(\.savePath) + torrents.map(\.savePath)),
            categories: unique(Array(categories.keys) + torrents.map(\.category)),
            tags: await tags(from: session)
        )
    }

    static func savePaths(from session: QBServerSession) async -> [String] {
        let defaultPath = await session.runUnlessRejected(.defaultSavePath) ?? ""
        let categories = await session.runUnlessRejected(.torrentCategories) ?? [:]
        let torrents = await session.runUnlessRejected(.torrents()) ?? []
        return unique([defaultPath] + categories.values.map(\.savePath) + torrents.map(\.savePath))
    }

    static func categories(from session: QBServerSession) async -> [String] {
        let categories = await session.runUnlessRejected(.torrentCategories) ?? [:]
        let torrents = await session.runUnlessRejected(.torrents()) ?? []
        return unique(Array(categories.keys) + torrents.map(\.category))
    }

    static func tags(from session: QBServerSession) async -> [String] {
        unique(await session.runUnlessRejected(.torrentTags) ?? [])
    }

    /// Puts the suggestions that contain `text` first.
    static func ranked(_ suggestions: [String], matching text: String) -> [String] {
        guard !text.isEmpty else { return suggestions }
        return suggestions.filter { $0.localizedCaseInsensitiveContains(text) }
            + suggestions.filter { !$0.localizedCaseInsensitiveContains(text) }
    }

    private static func unique(_ values: [String]) -> [String] {
        Set(values.filter { !$0.isEmpty })
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
