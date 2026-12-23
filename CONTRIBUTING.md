# Contributing

Search the open issues before you report a bug or propose a feature.
For a large behavior or interface change, open an issue before you write code.
For security problems, follow [SECURITY.md](SECURITY.md).

## Development setup

Follow [Build from source](README.md#build-from-source) to open and run the app.
The app needs no build secrets. Use [demo mode](README.md#try-demo-mode) if you do not have a server.

Read [AGENTS.md](AGENTS.md) for implementation rules and [CONTEXT.md](CONTEXT.md) for project terms.

## Tests

Install the command-line tools:

```sh
brew install fastlane xcbeautify swiftlint gitleaks gh
```

Run commands from the repository root.
The [Fastfile](fastlane/Fastfile) defines these lanes, which are named Fastlane commands:

| Command | Purpose |
| --- | --- |
| `fastlane test` | Run unit and UI tests in the `qbremote` scheme. |
| `fastlane snapshot_tests` | Compare screens with saved reference images on iPhone and iPad simulators. |
| `fastlane record_snapshots` | Replace all reference images after an intentional UI change. |

You can also run the `qbremote` test action in Xcode.
Keep simulator signing enabled. Unsigned builds do not prove that Keychain access works.

If parallel simulator tests fail to launch, use one runner:

```sh
SCAN_PARALLEL_TESTING=false SCAN_MAX_CONCURRENT_SIMULATORS=1 SCAN_XCARGS='-jobs 2' fastlane test
```

### Merge gate

The repository has no hosted CI. `scripts/gate` is the merge check, run on a Mac with Xcode:

```sh
scripts/gate              # run the checks, then record the commit status `gate` on HEAD
scripts/gate --no-status  # run the checks only
```

It runs `swiftlint lint` (errors fail), a gitleaks secret scan of the commits after `origin/main`, and the unit and UI tests in the `qbremote` scheme on a new iPhone 17 Pro simulator with the newest installed iOS runtime.
It deletes that simulator when it exits, keeps simulator signing on, and uses only the package versions in `Package.resolved`.
To record a status, push the commit first.
The gate records nothing and exits with status 1 when it cannot judge the commit: a dirty working tree, a missing tool, a failed fetch, a tool error, or a commit that is not on GitHub.
Only one gate run tests at a time, and it waits while another `xcodebuild` or `fastlane` run is active on the same Mac.

The gate does not run the visual tests.
Their reference images were recorded on the iOS 26.5 runtime, so a comparison on another runtime does not show whether the interface changed.
They also need an iPhone and an iPad simulator and the `America/New_York` time zone.
Run `fastlane snapshot_tests` yourself for interface changes, as the table below requires.

### Visual tests

Install the iOS 26.5 simulator runtime in Xcode before running visual tests.
Use the `America/New_York` time zone on the Mac that runs them.
The date rows use the simulator's time zone. The lane does not set it for you.

The visual test lanes create these simulators when they are missing:

- `qbremote-VisualTests-17Pro`
- `qbremote-VisualTests-iPadPro13`

The tests render iPhone and iPad screen sizes in light and dark mode.
Keep both simulator runs because some layouts depend on the host device family.

Use `fastlane record_snapshots` only when the intended interface changes.
This command deletes the entire `qbremoteSnapshotTests/__Snapshots__` directory before it records replacements.
It continues after test failures, so its exit status alone does not prove success.
Review the output and every changed PNG, then run `fastlane snapshot_tests`.

Read the [snapshot rules](AGENTS.md#tests) before changing fixtures or image comparison limits.

## Pull requests

Keep each pull request focused on one change.
Add tests for new behavior and bug fixes when practical.
Use these checks for the files you change:

| Change | Required checks |
| --- | --- |
| App code or test code | Run `fastlane test`. |
| Swift source | Run `swiftlint lint`. |
| App interface | Also run `fastlane snapshot_tests`. |
| Documentation only | Make sure that links, commands, and claims match the source. Review the rendered Markdown. |

Before submission, remove secrets, private server data, and unrelated generated files from the diff.
Review every changed reference image. Demo torrent names in test fixtures can remain.
Describe the change, its reason, and the checks in the pull request.

The maintainer can ask for changes before merge.
A maintainer's pull request merges once the commit statuses `gate` and `agent-review` both pass on its head commit.
Contributions use the repository's [MIT License](LICENSE).
