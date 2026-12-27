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
        // The user can open the app and change the server during the request, so the monitor asks again.
        let activeProfile = { () -> ServerProfile? in
            let descriptor = FetchDescriptor<ServerProfile>(sortBy: [SortDescriptor(\.createdAt)])
            return (try? container.mainContext.fetch(descriptor)).flatMap(ActiveServer.profile)
        }
        guard let torrents = await DownloadMonitor.shared.refreshInBackground(activeProfile),
              let profile = activeProfile() else { return }
        WidgetPublisher.publish(torrents, serverName: profile.displayName)
    }

    private static func isNeeded() async -> Bool {
        guard !DemoServer.isInUse else { return false }
        if DownloadMonitor.shared.isEnabled { return true }
        return await WidgetPublisher.isInUse()
    }
}
