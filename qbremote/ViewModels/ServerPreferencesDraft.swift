import Foundation

/// Unsaved edits to a server's preferences. `changes()` holds only what the user changed,
/// so that saving cannot overwrite other settings.
struct ServerPreferencesDraft {
    let original: ServerPreferences
    /// Edits to settings that are not text fields.
    var values: ServerPreferences

    // Text fields. Limits are in KB/s, and the server stores bytes/s.
    var listenPort: String
    var webUIPort: String
    var downloadLimit: String
    var uploadLimit: String
    var altDownloadLimit: String
    var altUploadLimit: String

    init(_ preferences: ServerPreferences) {
        original = preferences
        values = preferences
        listenPort = Self.text(preferences.listen_port)
        webUIPort = Self.text(preferences.web_ui_port)
        downloadLimit = Self.limitText(preferences.dl_limit)
        uploadLimit = Self.limitText(preferences.up_limit)
        altDownloadLimit = Self.limitText(preferences.alt_dl_limit)
        altUploadLimit = Self.limitText(preferences.alt_up_limit)
    }

    /// The changed settings. Every other setting is `nil`.
    func changes() throws -> ServerPreferences {
        let edited = try merged()
        var changes = ServerPreferences()
        func keep<Value: Equatable>(_ path: WritableKeyPath<ServerPreferences, Value?>) {
            if edited[keyPath: path] != original[keyPath: path] { changes[keyPath: path] = edited[keyPath: path] }
        }
        keep(\.listen_port)
        keep(\.upnp)
        keep(\.dl_limit)
        keep(\.up_limit)
        keep(\.alt_dl_limit)
        keep(\.alt_up_limit)
        keep(\.scheduler_enabled)
        // qBittorrent ignores an hour without its minute, and the reverse.
        if edited.schedule_from_hour != original.schedule_from_hour || edited.schedule_from_min != original.schedule_from_min {
            changes.schedule_from_hour = edited.schedule_from_hour ?? 0
            changes.schedule_from_min = edited.schedule_from_min ?? 0
        }
        if edited.schedule_to_hour != original.schedule_to_hour || edited.schedule_to_min != original.schedule_to_min {
            changes.schedule_to_hour = edited.schedule_to_hour ?? 0
            changes.schedule_to_min = edited.schedule_to_min ?? 0
        }
        keep(\.schedule_days)
        keep(\.web_ui_port)
        keep(\.use_https)
        keep(\.dht)
        keep(\.pex)
        keep(\.lpd)
        keep(\.encryption)
        keep(\.save_path)
        keep(\.append_extension)
        keep(\.preallocate_all)
        return changes
    }

    /// All settings, with the edits applied.
    func merged() throws -> ServerPreferences {
        var result = values
        result.listen_port = try Self.port(listenPort, original: original.listen_port, name: "Listen Port", minimum: 0)
        result.web_ui_port = try Self.port(webUIPort, original: original.web_ui_port, name: "Web UI Port", minimum: 1)
        result.dl_limit = try Self.limit(downloadLimit, original: original.dl_limit)
        result.up_limit = try Self.limit(uploadLimit, original: original.up_limit)
        result.alt_dl_limit = try Self.limit(altDownloadLimit, original: original.alt_dl_limit)
        result.alt_up_limit = try Self.limit(altUploadLimit, original: original.alt_up_limit)
        return result
    }

    // MARK: - Text Fields

    private static func text(_ port: Int?) -> String { port.map(String.init) ?? "" }
    private static func limitText(_ bytes: Int?) -> String { bytes.map { String($0 / 1024) } ?? "" }

    /// Unchanged text returns the original value, because KB/s text cannot hold every byte value.
    private static func limit(_ text: String, original: Int?) throws -> Int? {
        if text == limitText(original) { return original }
        // The empty field shows 0 or ∞, which both mean no limit.
        guard !text.isEmpty else { return 0 }
        guard let kilobytes = Int(text), (0...Int(Int32.max) / 1024).contains(kilobytes) else {
            throw PreferenceError(message: "Enter each speed limit as a whole number of KB/s, up to \(Int32.max / 1024).")
        }
        return kilobytes * 1024
    }

    private static func port(_ text: String, original: Int?, name: String, minimum: Int) throws -> Int? {
        if text == Self.text(original) { return original }
        guard let port = Int(text), (minimum...65535).contains(port) else {
            throw PreferenceError(message: "Enter a \(name) from \(minimum) to 65535.")
        }
        return port
    }
}

struct PreferenceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
