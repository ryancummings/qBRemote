# AGENTS.md

This file defines implementation boundaries and test rules for coding agents.

## Project

Simple qBittorrent Remote is a SwiftUI client for qBittorrent Web API v2. The app has one iOS and iPadOS target and a widget extension. It has no backend and no third-party runtime dependencies.

The project uses Swift 6 concurrency checks. The build sets `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_APPROACHABLE_CONCURRENCY = YES`. By default, types run on the main actor.

Start with these files:

- `qbremote/Views/RootView.swift` chooses screens, handles incoming URLs, and tells `ActiveServer` which profile to follow.
- `qbremote/Services/QBServerSession.swift` defines the allowed `QBOperation` values and owns login recovery and connection status.
- `qbremote/Services/QBServerSessionFactory.swift` creates a session for each profile and tests unsaved connection values.
- `qbremote/Services/DemoServer.swift` holds the sample servers and the one demo service for Demo Mode and UI tests.
- `qbremote/Services/QBittorrentAPIService.swift` builds requests, decodes responses, and defines `QBError`. `QBittorrentTransport.swift` sends requests.
- `qbremote/ViewModels/ActiveServer.swift` follows the active server profile. It owns the profile choice, polling, retries, connection status, and torrent actions. Polling means fetching updates at regular intervals.
- `qbremote/ViewModels/TorrentAction.swift` lists every change to a torrent and its API operations. `ActiveServer.perform` runs them, and `TorrentEditor.swift` runs the edit sheets.
- `qbremote/ViewModels/ServerProfileDraft.swift` edits profile values, tests connections, and saves profiles and credentials together.
- `qbremote/ViewModels/ServerPreferencesDraft.swift` holds edits to qBittorrent's own settings and works out what changed.
- `qbremote/ViewModels/TorrentFiles.swift` holds the files of the torrent on the detail screen.
- `qbremote/Services/DownloadMonitor.swift` compares a background refresh with the last known list, and notifies about finished downloads. `BackgroundRefresh.swift` schedules it.
- `qbremoteWidget` shows the last `WidgetSummary`, which `WidgetPublisher` writes to the app group. The widget sends no requests and has no credentials. `qbremoteShared` holds the code that both targets compile.
- `qbremote/ViewModels/TorrentBrowsing.swift` applies search, filters, and sorting to the local torrent list.

The network data flow is:

```text
SwiftUI view
  -> @Observable view model
    -> QBServerSession.run(QBOperation)
      -> QBittorrentAPIService -> QBittorrentTransport
      -> MockQBittorrentAPIService (demo)
```

## Task guides

- Before issue, spec, or dependency work, read the [issue tracker guide](docs/agents/issue-tracker.md).
- Before triage, read the [label policy](docs/agents/triage-labels.md), including how to create missing labels.
- Before code exploration or domain-document changes, read the [domain guide](docs/agents/domain.md).

## Implementation rules

- Use `@Observable` final classes for view models.
- Use Swift concurrency. Cancel long-lived tasks when their owner is destroyed.
- Run network workflows through typed sessions. Keep login, logout, and cookie changes inside the session implementation and factory.
- Add each network capability to `QBOperation` and keep the operation protocol, production service, and demo adapter in sync.
- Keep each retryable operation to one API call. Keep refresh scheduling and action follow-up work outside the session module.
- Keep the rules for when to poll in `ActiveServer`. Views report events, such as a scene change or a tap on Retry, and read its state.
- Keep polling after a network failure. After a rejected login, wait for a retry, an app reopen, or a profile change, because repeated bad logins can make qBittorrent ban the IP address.
- Show the connection status of the active server from `ActiveServer`. Do not open a second session to check it.
- Obtain a session for the selected profile through `QBServerSessionFactory`. Create sessions for each workflow. Do not use a global session registry.
- Test profile drafts through the factory without reading or writing saved profiles or credentials. Save only through the draft's explicit save action.
- Send only the server preferences that the user changed. Change a saved profile only through `ServerProfileDraft.save`.
- If a profile save fails, restore the previous credentials. Build URLs through `QBServerURL` for saved profiles and connection tests.
- Run every torrent change through `ActiveServer.start` or `ActiveServer.perform`, so that it marks the torrent as pending, reports the error, and refreshes the list.
- Keep browsing rules in `TorrentBrowsing`. Preserve search, status, sorting, and tag-match mode when changing servers.
- Reset category, tags, location, and tracker only on an actual server change or explicit clear. Polling must retain selected values that disappear.
- Send the `Referer` header and the manual session cookie with authenticated requests.
- Keep `httpCookieAcceptPolicy` set to `.never` and `httpCookieStorage` set to `nil`, because the app owns cookie storage. The policy alone does not stop the system from storing cookies.
- Add network failure modes to `QBError` with user-facing descriptions.
- Put passwords and cookies in `KeychainService`, under the profile UUID.
- Give every new SwiftData model property a default value.
- Mark decoded value models `nonisolated` and `Sendable` when they cross into detached decoding work.
- Put networking and SwiftData access in a view model or service, not in a view.
- Keep the same actions available through iPhone and iPad navigation.
- Add no third-party runtime dependency without maintainer approval.

Keep these compatibility behaviors:

- The categories endpoint can return `[]` instead of `{}`.
- Login can return `Ok.` without an `SID` cookie.
- qBittorrent 5.2 and later answer a login with 204 and a cookie named `QBT_SID_<port>`. The port is the server's own, so keep the name with the value.
- Before 5.2, a refused torrent gets 200 and `Fails.`. Later versions answer 409.
- Unsupported or malformed tag responses can return an empty list. Authentication, transport, and cancellation errors must propagate.
- An explicit 401 or 403 starts one shared login and one retry. A second rejection fails without another retry.
- A session stops using the saved credentials after its profile's address, username, or certificate rule changes, so that a new password never goes to the old host.
- `QBServerSession.isLoginRejected` covers every workflow on the session. Automatic refreshes go through `ActiveServer.refreshAutomatically`, which respects it. Only a user request calls `refresh` directly.
- A login endpoint that answers with a server error is a network failure, not a rejected login.
- Transport and authentication failures set a failed connection status. Decoding and operation errors preserve the current status. Cancellation does not mark the connection as failed.

## Tests

Follow [Contributing](CONTRIBUTING.md#tests) for commands, simulator requirements, signing, and reference-image updates.
Run `fastlane test` after service or view-model changes.
Run `scripts/gate` on the pushed head of a pull request. It records the commit status `gate`; see [Merge gate](CONTRIBUTING.md#merge-gate). It does not run the visual tests.
A maintainer's pull request merges once the `gate` and `agent-review` commit statuses pass.
UI tests use `-isUITest YES` and usually `-isDemoMode YES` for fixed demo data.

Test the real network service with fixed transport responses.
After a change to login or to a request format, also run `LiveServerTests` against disposable qBittorrent servers, one before 5.2 and one current. Its comments give the settings.
Inject `MemorySessionCredentials` through the factory for workflow tests.

Seed snapshot view models from `SnapshotFixtures`. Use `MockQBittorrentAPIService(simulate: false)`. Keep suites inside `SnapshotSuite` because tests share UserDefaults and SwiftData containers.

Snapshot comparison uses `Diffing.lsbTolerantImage`. Change only `maxChannelDelta` and `allowedOutlierPixels` after you measure a stable renderer difference. Do not loosen these values to accept a visible UI change.

## Style

Match the existing `// MARK: -` sections and aligned switch cases. Handle optional values without force unwraps. Follow `.swiftlint.yml`, including the `explicit_self` analyzer rule.

New Swift files under the synchronized Xcode groups need no manual project-file entry.
