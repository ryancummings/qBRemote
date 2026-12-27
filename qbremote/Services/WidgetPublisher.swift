import Foundation
import WidgetKit

/// Hands the latest state of the active server to the Home Screen widget.
@MainActor
enum WidgetPublisher {

    static func publish(_ torrents: [Torrent], serverName: String, date: Date = .now) {
        WidgetSummary.save(summary(of: torrents, serverName: serverName, date: date))
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSummary.kind)
    }

    /// Removes the last state, because the app follows no server or a different one.
    static func clear() {
        guard WidgetSummary.load() != nil else { return }
        WidgetSummary.save(nil)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSummary.kind)
    }

    /// Whether the user has added a widget.
    static func isInUse() async -> Bool {
        let configurations = try? await WidgetCenter.shared.currentConfigurations()
        return configurations?.isEmpty == false
    }

    static func summary(of torrents: [Torrent], serverName: String, date: Date) -> WidgetSummary {
        let downloading = torrents.filter { $0.state.filter == .downloading }
        // The one that finishes first leads. The server reports an unknown time as a huge or negative one.
        let sorted = downloading.sorted { (left, right) in
            let times = [left, right].map { $0.eta > 0 ? $0.eta : .max }
            return times[0] == times[1] ? left.progress > right.progress : times[0] < times[1]
        }
        return WidgetSummary(
            serverName: serverName, date: date,
            downloadSpeed: torrents.map(\.downloadSpeed).reduce(0, +),
            uploadSpeed: torrents.map(\.uploadSpeed).reduce(0, +),
            downloadingCount: downloading.count,
            seedingCount: torrents.count { $0.state.filter == .seeding },
            downloads: sorted.prefix(WidgetSummary.maxDownloads).map {
                WidgetSummary.Download(id: $0.hash, name: $0.name, progress: $0.progressPercent, timeLeft: $0.etaDisplay)
            }
        )
    }
}
