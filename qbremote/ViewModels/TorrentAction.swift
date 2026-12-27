import Foundation

/// A change to one torrent on the active server.
enum TorrentAction: Equatable {
    case pause
    case resume
    case delete(files: Bool)
    case move(to: String)
    case setCategory(String)
    case changeTags(adding: [String], removing: [String])
    case setFilePriority(FilePriority, indexes: [Int])

    /// Each operation is one API call. They run in order and stop at the first failure.
    func operations(for hash: String) -> [QBOperation<Void>] {
        let hashes = [hash]
        switch self {
        case .pause:                     return [.pauseTorrents(hashes: hashes)]
        case .resume:                    return [.resumeTorrents(hashes: hashes)]
        case .delete(let files):         return [.deleteTorrents(hashes: hashes, deleteFiles: files)]
        case .move(let location):        return [.setTorrentLocation(hashes: hashes, location: location)]
        case .setCategory(let category):
            // The server refuses a category that does not exist.
            return (category.isEmpty ? [] : [.createCategory(category)])
                + [.setTorrentCategory(hashes: hashes, category: category)]
        case .changeTags(let added, let removed):
            return (added.isEmpty ? [] : [.addTorrentTags(hashes: hashes, tags: added)])
                + (removed.isEmpty ? [] : [.removeTorrentTags(hashes: hashes, tags: removed)])
        case .setFilePriority(let priority, let indexes):
            return indexes.isEmpty ? [] : [.setFilePriority(hash: hash, indexes: indexes, priority: priority)]
        }
    }

    /// The verb for a failure message, as in "Could not pause Ubuntu".
    var verb: String {
        switch self {
        case .pause:       return "pause"
        case .resume:      return "resume"
        case .delete:      return "delete"
        case .move:        return "move"
        case .setCategory: return "set the category of"
        case .changeTags:  return "change the tags of"
        case .setFilePriority: return "change the files of"
        }
    }
}
