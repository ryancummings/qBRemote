import BackgroundTasks
import Foundation
import SwiftData

/// Schedules and runs the app's background refresh, for notifications and the widget.
@MainActor
enum BackgroundRefresh {

    /// Asks iOS for one refresh. iOS picks the time, at the earliest after 15 minutes.
    static func schedule() async {
        guard await isNeeded() else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: DownloadMonitor.taskIdentifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: DownloadMonitor.taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // The user can turn off Background App Refresh. The settings screen explains this.
            print("[BackgroundRefresh] Not scheduled: \(error.localizedDescription)")
        }
    }

    static func run(in container: ModelContainer) async {
        // Each run needs a new request.
        await schedule()
        guard await isNeeded() else { return }
        let descriptor = FetchDescriptor<ServerProfile>(sortBy: [SortDescriptor(\.createdAt)])
        guard let profiles = try? container.mainContext.fetch(descriptor),
              let profile = ActiveServer.profile(in: profiles) else { return }
        guard let torrents = await DownloadMonitor.shared.refreshInBackground(profile) else { return }
        WidgetPublisher.publish(torrents, serverName: profile.displayName)
    }

    private static func isNeeded() async -> Bool {
        guard !DemoServer.isInUse else { return false }
        if DownloadMonitor.shared.isEnabled { return true }
        return await WidgetPublisher.isInUse()
    }
}
