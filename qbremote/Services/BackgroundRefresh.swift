import BackgroundTasks
import Foundation
import SwiftData

/// Schedules and runs the app's background refresh.
@MainActor
enum BackgroundRefresh {

    /// Asks iOS for one refresh. iOS picks the time, at the earliest after 15 minutes.
    static func schedule() {
        guard DownloadMonitor.shared.isEnabled else {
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
        schedule()
        guard !DemoServer.isInUse else { return }
        let descriptor = FetchDescriptor<ServerProfile>(sortBy: [SortDescriptor(\.createdAt)])
        guard let profiles = try? container.mainContext.fetch(descriptor),
              let profile = ActiveServer.profile(in: profiles) else { return }
        await DownloadMonitor.shared.refreshInBackground(profile)
    }
}
