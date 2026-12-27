import SwiftUI
import WidgetKit

@main
struct TransfersWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSummary.kind, provider: TransfersProvider()) { entry in
            TransfersWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Transfers")
        .description("Speeds and downloads of your active server, from the last time the app connected.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct TransfersEntry: TimelineEntry {
    let date: Date
    let summary: WidgetSummary?

    /// Speeds change quickly, so old ones say nothing.
    var hasCurrentSpeeds: Bool {
        summary.map { date.timeIntervalSince($0.date) < TransfersProvider.speedLifetime } ?? false
    }
}

struct TransfersProvider: TimelineProvider {
    static let speedLifetime: TimeInterval = 30 * 60

    func placeholder(in context: Context) -> TransfersEntry {
        TransfersEntry(date: .now, summary: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (TransfersEntry) -> Void) {
        completion(TransfersEntry(date: .now, summary: WidgetSummary.load() ?? (context.isPreview ? .sample : nil)))
    }

    /// The app reloads the widget after each new summary.
    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<TransfersEntry>) -> Void) {
        let summary = WidgetSummary.load()
        var entries = [TransfersEntry(date: .now, summary: summary)]
        if let summary {
            let expiry = summary.date.addingTimeInterval(Self.speedLifetime)
            if expiry > .now { entries.append(TransfersEntry(date: expiry, summary: summary)) }
        }
        completion(Timeline(entries: entries, policy: .never))
    }
}

private extension WidgetSummary {
    static var sample: WidgetSummary {
        WidgetSummary(
            serverName: "Home Server", date: .now, downloadSpeed: 3_000_000, uploadSpeed: 800_000,
            downloadingCount: 2, seedingCount: 5,
            downloads: [
                Download(id: "1", name: "Ubuntu 24.04 Desktop", progress: 0.45, timeLeft: "18m 20s"),
                Download(id: "2", name: "Debian 12.5.0", progress: 0.12, timeLeft: "20m 0s")
            ]
        )
    }
}

// MARK: - Views

struct TransfersWidgetView: View {
    let entry: TransfersEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let summary = entry.summary {
            switch family {
            case .accessoryRectangular: lockScreen(summary)
            case .systemMedium:         medium(summary)
            default:                    small(summary)
            }
        } else {
            Text("Open qBRemote to connect to a server.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    // The Lock Screen shows no torrent names.
    private func lockScreen(_ summary: WidgetSummary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(summary.serverName).font(.headline).lineLimit(1)
            Text("\(summary.downloadingCount) downloading").font(.caption)
            if entry.hasCurrentSpeeds {
                Text("↓ \(summary.downloadSpeed.speedText)  ↑ \(summary.uploadSpeed.speedText)").font(.caption2)
            } else {
                updated(summary).font(.caption2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func small(_ summary: WidgetSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(summary.serverName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
            speeds(summary)
            Spacer(minLength: 0)
            Text("\(summary.downloadingCount) down · \(summary.seedingCount) seeding")
                .font(.caption)
                .foregroundStyle(.secondary)
            updated(summary)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func medium(_ summary: WidgetSummary) -> some View {
        HStack(alignment: .top, spacing: 16) {
            small(summary).frame(maxWidth: 130)
            VStack(alignment: .leading, spacing: 8) {
                if summary.downloads.isEmpty {
                    Text("Nothing is downloading.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ForEach(summary.downloads) { download in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(download.name)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .privacySensitive()
                        ProgressView(value: min(max(download.progress, 0), 1))
                            .tint(.blue)
                        Text("\(Int(download.progress * 100))% · \(download.timeLeft)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private func speeds(_ summary: WidgetSummary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(entry.hasCurrentSpeeds ? summary.downloadSpeed.speedText : "—", systemImage: "arrow.down")
                .foregroundStyle(.blue)
                .accessibilityLabel("Download speed")
                .accessibilityValue(entry.hasCurrentSpeeds ? summary.downloadSpeed.speedText : "Not current")
            Label(entry.hasCurrentSpeeds ? summary.uploadSpeed.speedText : "—", systemImage: "arrow.up")
                .foregroundStyle(.green)
                .accessibilityLabel("Upload speed")
                .accessibilityValue(entry.hasCurrentSpeeds ? summary.uploadSpeed.speedText : "Not current")
        }
        .font(.callout.weight(.semibold))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func updated(_ summary: WidgetSummary) -> Text {
        Calendar.current.isDate(summary.date, inSameDayAs: entry.date)
            ? Text("As of \(summary.date, style: .time)")
            : Text("As of \(summary.date, format: .dateTime.month().day())")
    }
}

private extension Int {
    var speedText: String { ByteCountFormatter.string(fromByteCount: Int64(self), countStyle: .binary) + "/s" }
}
