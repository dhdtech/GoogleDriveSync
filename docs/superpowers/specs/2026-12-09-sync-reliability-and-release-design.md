# Sync Reliability, Speed, Release & Auto-Update — Design

- **Date:** 2026-12-09
- **Status:** Approved for planning
- **App:** GoogleDriveSync — native SwiftUI menu bar app, macOS 14+, bundle `com.saihgupr.drivesync`
- **Scope:** two phases, one spec. Phase A is in-app reliability. Phase B is distribution.

---

## 1. Context

Current behaviour, verified in the tree:

| Concern | Today | Evidence |
|---|---|---|
| Sync engine | `rclone sync` / `rclone bisync`, one folder at a time | `SyncManager.swift:398-546`, `RcloneWrapper.swift:460-545` |
| Error detail | One string per folder (`lastError`), overwritten each run | `SyncFolder.swift:46`, `SyncManager.swift:523-525` |
| Per-file logging | None; progress line only | `RcloneWrapper.swift:484`, `ProcessRunner.swift:123-182` |
| Retry | None; one attempt per folder | `SyncManager.swift:430-527` |
| Intervals | Manual, 15 m, 30 m, hourly, daily | `AppSettings.swift:10-43` |
| Menu bar icon | SF Symbol, template-rendered, so it can never be red | `GoogleDriveSyncApp.swift:23`, `MenuBarView.swift:235-245` |
| Change preview | None | — |
| Update check | Hardcoded to `saihgupr/GoogleDriveSync`; notify-only, never installs | `SyncManager.swift:952-978` |
| Release pipeline | None; zero tags; CI absent | `.github/` contains only `FUNDING.yml` |
| Version source | Literal `1.2.0` / build `3` in two places | `Info.plist:19-22`, `project.pbxproj:338,352,368,382` |
| Local toolchain | No Xcode installed (`xcodebuild` errors; only Command Line Tools) | `xcodebuild -list` → "requires Xcode" |

A proven reference pipeline exists in the sibling repository `dhdtech.io-desktop-app`:
`.github/workflows/release.yml`. It derives the version from the newest `vX.Y.Z` tag, imports a
Developer ID certificate into a temporary keychain, notarizes and staples with `notarytool`, tags
through `gh release create --target main`, and passes an Apple ID + app-specific password. This
design reuses that structure and its secret names.

Turn-key facts established during design:

- Installed rclone is **v1.75.0**. `--use-json-log`, `--log-file`, `--transfers`, `--checkers`,
  `--dry-run`, and `--checksum` all exist; `--transfers` defaults to **4** and `--checkers` to **8**.
- A real JSON log line for a transfer:
  `{"level":"info","msg":"Copied (server-side copy)","size":5,"object":"a.txt",...}`
- A real JSON log line for a failure:
  `{"level":"error","msg":"Failed to copy: mkdir /System/nope: operation not permitted","object":"a.txt",...}`
- A real dry-run line:
  `{"level":"notice","msg":"Skipped copy as --dry-run is set (size 5)","skipped":"copy","size":5,"object":"a.txt",...}`
- A working `notarytool` keychain profile named `notarytool` exists on this Mac (a history call
  succeeded on 2026-12-08), and a valid identity `Developer ID Application: Diogo Dias (M8UU6956SQ)`
  is present.
- GitHub repository secrets are write-only: the reference repo proves the secret *names*, not their
  values.

---

## 2. Goals

1. A Sync History that shows every run, every transferred/deleted/failed file, and the exact reason
   each failure happened.
2. Intervals of 30 seconds, 1 minute, and 5 minutes, in addition to the existing ones.
3. Automatic retry: 3 retries after a failed attempt, with backoff.
4. A menu bar icon that turns red when syncing is failing and stays red until a run succeeds.
5. Faster transfers by running 10 files in parallel.
6. On-demand change detection that lists what would sync, locally and remotely, before applying it.
7. A release on every push to `main`, with an automatic patch version bump.
8. Self-updating: the app discovers, downloads, and installs new versions by itself.

## 3. Non-goals

- No background daemon or launch agent; timers run only while the app is open.
- No parallel syncing of multiple folders; folders stay sequential, files within a folder are parallel.
- No per-file history for rclone builds that lack `--use-json-log`; those fall back to run summaries.
- No AWS, S3, or GitHub Pages for update hosting; the appcast is a release asset.
- No redesign of account onboarding, bisync semantics, or the folder model.

---

## 4. Architecture

New units, each with one responsibility and a narrow interface:

| Unit | Responsibility | Interface |
|---|---|---|
| `RcloneLogParser` (pure struct) | Turn one JSON log file into `[SyncFileEvent]` + run counters | `parse(lines:) -> ParsedLog` |
| `SyncHistoryStore` (actor) | Persist summaries, details, raw logs; prune | `record(_:)`, `recent(limit:filter:)`, `prune()`, `logURL(for:)` |
| `RetryPolicy` (pure struct) | Decide retry/skip and backoff | `shouldRetry(error:attempt:) -> Bool`, `delay(beforeRetry:) -> Duration` |
| `MenuBarIconFactory` (pure) | Build the coloured status image | `image(for: StatusSnapshot) -> NSImage` |
| `AppRouter` (observable singleton) | Cross-surface navigation requests (History tab) | `openSettingsTab(_:)`, `pendingTab` |
| `UpdaterController` (Sparkle wrapper) | Automatic update lifecycle | `start()`, `checkForUpdates()` |
| `.github/scripts/version.sh` | Resolve next version and build number | stdout `VERSION BUILD` |

`SyncManager` keeps ownership of the sync loop; it delegates parsing, persistence, retry decisions,
and icon construction to these units. Parsers and retention logic are pure or actor-isolated so they
can be unit-tested without rclone.

---

## 5. Phase A — Sync reliability

### 5.1 Sync History store

**Location:** `~/Library/Application Support/GoogleDriveSync/`

```
History/runs.jsonl          one JSON object per attempt, append-only
History/details/<runID>.json per-file events, written only when non-empty
Logs/<runID>.log            raw rclone JSON log, written only when non-empty
```

`runs.jsonl` entry:

```json
{"id":"6F...","folderID":"9A...","folderName":"Documents","startedAt":"2026-12-09T10:00:00Z",
 "finishedAt":"2026-12-09T10:00:12Z","trigger":"scheduled","attempt":1,
 "outcome":"failed","filesTransferred":3,"bytesTransferred":1048576,
 "errorSummary":"Failed to sync with 1 error: ...","hasDetails":true,"logFile":"6F....log"}
```

`trigger` ∈ `scheduled | manual | retry | check`. A retry attempt records `trigger: "retry"`; its
`attempt` number preserves the original run's order. `outcome` ∈ `success | failed | cancelled | checkComplete`.

Details file:

```json
{"events":[{"path":"sub/b.txt","action":"failed","size":1,
            "message":"Failed to copy: mkdir /System/nope: operation not permitted"}]}
```

`action` ∈ `copied | deleted | renamed | failed | pendingUpload | pendingDelete | pendingRename`.
`pending*` is used only by checks.

**Retention:** 7 days, and at most 5,000 summary lines. Details and logs are deleted with their
summary. Logs have an additional 200 MB total cap, oldest deleted first. Pruning runs at launch and
after every recorded run; `runs.jsonl` is rewritten atomically only when something is dropped.

**Volume rationale:** at a 30-second interval a continuously running app produces 2,880 summaries per
day (~0.9 MB/day). 5,000 lines therefore holds ~41 hours at 30 s and ~7 days at 5 min. After parsing,
a run with no file events and no errors deletes its raw log and writes no details file, so an idle
folder costs one summary line per tick.

### 5.2 rclone logging

Add to every rclone invocation (`sync`, `bisync`, and `--dry-run` checks):

```
--use-json-log -v --log-file <logsDir>/<runID>.log
```

Existing `--progress --stats-one-line` and the stdout progress handler stay untouched; the log file is
a second, structured channel.

Capability detection: at launch, probe `rclone help flags` for `--use-json-log` once and cache the
result. If absent, run without the flag and record summary-only history (counters from stdout, no
per-file events). Do not gate on version numbers.

Event mapping from one JSON line:

| Condition | Result |
|---|---|
| `level="info"`, `msg` starts `Copied` | `copied`, `object`, `size` |
| `level="info"`, `msg` starts `Deleted` | `deleted` |
| `level="info"`, `msg` starts `Renamed` or `Moved` | `renamed` |
| `level="error"` and `object` present | `failed`, exact `msg` |
| `level="notice"`, `msg` starts `Failed to sync with` | run error summary |
| `skipped="copy"/"delete"/"move"` (dry-run) | `pendingUpload` / `pendingDelete` / `pendingRename` |
| `stats` object present | `bytes`, `transfers`, `deletes`, `errors` counters |

Malformed lines are skipped; parsing never throws into the sync path.

### 5.3 Transfer tuning (speed)

Every rclone run gets:

```
--transfers 10 --checkers 16
```

and, only when the folder's remote type is `drive` (`availableRemotes.first { $0.name == folder.remoteName }?.type`):

```
--drive-chunk-size 32M
```

Rationale and limits:

- rclone defaults are `--transfers 4`, `--checkers 8` (verified in v1.75.0), so this raises file
  concurrency from 4 to 10 and listing checks from 8 to 16.
- 32 MiB chunks bound memory at ~320 MiB for 10 concurrent uploads; 128 MiB would be ~1.3 GB and is
  rejected.
- No throughput multiplier is promised. rclone's Drive pacer (`--drive-pacer-min-sleep`,
  `--drive-pacer-burst`) throttles above the account's API quota. Actual gain is measured, not assumed.
- Measurement: the History summary already records duration, files, and bytes per run. The planning
  task must record one baseline run with defaults and one with the new flags on the same folder, and
  put both rows in the PR description.

### 5.4 Retry policy

- Attempt 1 is the normal run. On failure, retry **3 times** (attempts 2, 3, 4) after waiting
  **10 s, 30 s, 60 s** respectively.
- Every attempt is recorded as its own `runs.jsonl` line with its `attempt` number. The folder stays
  `.syncing` during attempts and backoff; `.error` is set only when attempt 4 fails.
- **Auth failures are not retried**: `RcloneError.isAuthorizationFailure` or a message matching
  `invalid_grant` / `invalid_client` skips straight to the failed state and the existing Reconnect
  banner. Retrying cannot succeed.
- Cancellation is honoured during the backoff wait: `cancelSync()` sets `syncCancelled`, the wait
  exits, and the run is recorded as `cancelled`.
- A timer tick that fires during attempts or backoff is ignored by the existing `isSyncing` guard.
- Notifications are sent once, after the retry sequence ends, never per attempt.

### 5.5 Intervals

Add to `SyncInterval`: `seconds30`, `minutes1`, `minutes5`.

`allCases` order becomes: Manual, Every 30 seconds, Every minute, Every 5 minutes, Every 15 minutes,
Every 30 minutes, Every Hour, Once a Day. Display names use the existing style. `intervalSeconds`
returns 30, 60, 300.

`scheduleSync()` keeps `Timer.scheduledTimer`; set `timer.tolerance = min(interval * 0.1, 2)` to
reduce wakeups. No other change: the `isSyncing` guard already prevents overlap.

### 5.6 Menu bar red state

`MenuBarExtra`'s label is currently `Image(systemName:)`, which macOS renders as a template image, so
`.foregroundStyle` has no effect in the menu bar. Replace it with a non-template `NSImage` built from
`NSImage(systemSymbolName:accessibilityDescription:)` plus
`NSImage.SymbolConfiguration(paletteColors:)`. A non-template image is drawn as-is and keeps its colour.

`StatusSnapshot` is a small value type (`rcloneInstalled`, `syncing`, `hasFolderError`,
`needsReconnect`) built from `SyncManager` state.

Precedence, evaluated from `SyncManager` state:

| Condition | Colour | Symbol |
|---|---|---|
| rclone not installed | red | `exclamationmark.icloud` |
| any enabled folder `lastSyncStatus == .error` | red | `xmark.icloud` |
| `accountsNeedingReconnect` non-empty | red | `xmark.icloud` |
| `isSyncing` | orange | `arrow.triangle.2.circlepath.icloud` |
| otherwise | green | `checkmark.icloud` |

Red clears only when a subsequent run succeeds for every failing folder and no account needs
reconnect. The existing `statusIcon`/`statusText` logic stays as the textual counterpart.

### 5.7 History UI

A fourth Settings tab, **History** (tag 3), and the Settings window grows from 500×450 to 640×540
(`SettingsView.swift:41`).

Layout:

- Left: run list, newest first, segmented filter **All | Failed | Changes** (Changes = a run with at
  least one file event, including a check with pending actions). Each row shows time,
  folder, trigger, attempt, outcome icon, files/bytes. Paginated by 200 with "Load more" so a 5,000-line
  history never renders at once.
- Right: detail. Header (folder, trigger, attempt, duration), an error box with the cleaned summary,
  then a file table: path, action, size, exact message. Buttons: **Retry**, **Copy Error**,
  **Open Log**, **Reveal Logs Folder**.
- Toolbar: **Check All** and **Sync All**.

Entry points:

- Menu bar action **Sync History…** opens Settings on the History tab.
- The notification action currently labelled "Show Logs" (`GoogleDriveSyncApp.swift:39`) is wired to
  the same route; today `didReceive` does nothing (`GoogleDriveSyncApp.swift:65-72`).
- A red folder row in the menu bar links to the same tab.

Navigation: `AppRouter` holds `pendingTab: Int?`. MenuBarView and AppDelegate call
`AppRouter.shared.openSettingsTab(3)`; `SettingsView` consumes and clears it on appear and on change,
mirroring the existing `requestedReconnectRemote` pattern. From the notification action, AppDelegate
first activates the app and sends the standard `showSettingsWindow:` action, then sets the pending tab;
the request survives until `SettingsView` appears.

### 5.8 On-demand change check

A per-folder **Check for Changes** action plus **Check All**. It runs the same command with `--dry-run`
and changes nothing:

- `sync` folders: `rclone sync <local> <remote> --dry-run ...`
- `bisync` folders: `rclone bisync <local> <remote> -n ...`, disabled with a tooltip when
  `bisyncState == .uninitialized` (there is no prior listing to compare).

Parsing produces `pendingUpload`, `pendingDelete`, `pendingRename` events. The result is stored as a
run with `trigger: "check"`, `outcome: "checkComplete"`, and its details file. The History detail shows:
"N files to upload, M to delete, X MB", the file list, and an **Apply Now** button that calls the real
sync. Checks are manual only; the timer never runs them. A check that cannot run (network, missing
remote, bisync state) is recorded with `outcome: "failed"` and the same error handling as a sync.

Change detection is rclone's, not ours: default comparison is size + modification time; `--checksum`
switches to size + hash when the backend provides one and falls back to size only (flag help, v1.75.0).
Two-way checks rely on bisync's own listing/state. No custom diff engine is written.

### 5.9 Error handling and partial failures

- rclone exit code 0 → success; non-zero → `RcloneError.syncFailed(stderr)` (existing behaviour).
- bisync exit code 7 → `bisyncNeedsResync`; the check action is disabled until a resync run completes.
- `cleanErrorMessage` (`RcloneWrapper.swift:681`) keeps its Google hints; history stores both the raw
  per-file `msg` and the cleaned summary.
- A run whose log cannot be written still succeeds; history then records `logFile: null` and
  `hasDetails: false`. History must never break syncing.

---

## 6. Phase B — Release and auto-update

### 6.1 Versioning and release workflow

Add `.github/workflows/release.yml`:

- Trigger: `push` to `main`, plus `workflow_dispatch`.
- `permissions: contents: write`; `concurrency: { group: release-main, cancel-in-progress: false }`.
- Runner: `macos-latest`.

Version resolution (tag-derived, no commit-back, so no `[skip ci]` loop):

1. `LATEST_TAG=$(git tag --list 'v[0-9]*' | sort -V | tail -1)` (checkout with `fetch-depth: 0`).
2. If a tag exists, base = tag without `v`; else base = `MARKETING_VERSION` from `project.pbxproj`
   (currently `1.2.0`).
3. `VERSION` = base with patch + 1. If `refs/tags/v$VERSION` already exists, patch + 1 again.
4. `BUILD_NUMBER=$(date +%s)` — epoch seconds, always increasing even when a release is re-run from
   the same commit (a commit-count build number would repeat and Sparkle would treat the two builds as
   the same version). Feeds Sparkle's `sparkle:version`.

Project changes that make CI stamping possible:

- `Info.plist`: `CFBundleShortVersionString` → `$(MARKETING_VERSION)`,
  `CFBundleVersion` → `$(CURRENT_PROJECT_VERSION)` (removes the literal `1.2.0` / `3`).
- Add a shared scheme `GoogleDriveSync.xcodeproj/xcshareddata/xcschemes/GoogleDriveSync.xcscheme`
  (none exists today), so `xcodebuild -scheme` works in CI and locally. The scheme includes a Test
  action for the new `GoogleDriveSyncTests` target; the release workflow runs `xcodebuild test`
  before packaging and fails the release on a red test.
- Update `README.md`'s release and update links (currently pointing at the upstream repository) and
  add the `CHANGELOG.md` entry in the same change.

Build:

```
xcodebuild -project GoogleDriveSync.xcodeproj -scheme GoogleDriveSync \
  -configuration Release -derivedDataPath build \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" ENABLE_HARDENED_RUNTIME=YES \
  OTHER_CODE_SIGN_FLAGS="--timestamp" build
```

Then:

1. **Bundle rclone:** download the pinned rclone `osx-arm64` and `osx-amd64` zips, `lipo -create` them
   into one `rclone`, copy to `GoogleDriveSync.app/Contents/Resources/rclone`, `chmod +x`, and sign it
   with `codesign --force --options runtime --timestamp --sign "Developer ID Application"`.
   `AppSettings.detectRclonePath()` already looks there via `Bundle.main.path(forResource: "rclone")`.
2. **Re-sign the app** after adding the resource (the resource addition invalidates the earlier
   signature), with the entitlements file and hardened runtime.
3. **DMG:** stage the app plus an `/Applications` symlink and `assets/dmg_background.png`; create with
   `hdiutil ... -format UDZO`; sign the DMG.
4. **Notarize:** `xcrun notarytool submit <dmg> --apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD"
   --team-id "$APPLE_TEAM_ID" --wait`; then `xcrun stapler staple` and `validate`.
5. **Appcast:** use the pinned Sparkle tools, `generate_appcast --ed-key-file <key>
   --download-url-prefix "https://github.com/$GITHUB_REPOSITORY/releases/download/v$VERSION/"` over a
   directory containing only the new DMG. One item is sufficient: Sparkle offers the highest version
   above the running one. The file must be named `appcast.xml`.
6. **Release:** `gh release create "v$VERSION" <dmg> appcast.xml --target main --title ... --notes-file ...`.
   Creating the tag through the release avoids a second push and a second workflow run.
7. **Cleanup:** delete the temporary keychain in an `if: always()` step.

`SUFeedURL` is `https://github.com/dhdtech/GoogleDriveSync/releases/latest/download/appcast.xml` — the
only hardcoded repository path in the app, because the app cannot discover its own feed. Everything in
the workflow uses `$GITHUB_REPOSITORY`.

First release: `v1.2.1` (no tags exist; `MARKETING_VERSION` is `1.2.0`).

### 6.2 Sparkle auto-update

- Add Sparkle 2 through Swift Package Manager (`https://github.com/sparkle-project/Sparkle`, pinned to
  the current release at implementation time; verify the release's tool layout before pinning) and link
  its `Sparkle` product to the app target.
- `Info.plist` additions:

| Key | Value |
|---|---|
| `SUFeedURL` | the release-asset URL above |
| `SUPublicEDKey` | the generated EdDSA public key |
| `SUEnableAutomaticChecks` | `true` |
| `SUAllowsAutomaticUpdates` | `true` |
| `SUScheduledCheckInterval` | `86400` |

- Runtime: hold one `SPUStandardUpdaterController(startingUpdater: true, ...)` for the app's lifetime
  (a small `UpdaterController` object created in `GoogleDriveSyncApp`/`AppDelegate`), and set
  `updater.automaticallyDownloadsUpdates = true`. Updates download silently and install when the app
  quits; Sparkle's standard UI appears only if the user opens "Check for Updates".
- Remove the old update code: `GitHubRelease`, `performAutomaticUpdateCheck`, `sendUpdateNotification`,
  `checkForUpdates`, `compareVersions` (`SyncManager.swift:919-995`) and the hardcoded
  `saihgupr` URL at line 954.
- `GeneralSettingsView` "Check for Updates" calls the Sparkle controller instead of the deleted method.
  The "Automatically check for updates" toggle maps to `updater.automaticallyChecksForUpdates`.
- Because the app is now signed and notarized, first manual installs no longer hit Gatekeeper; Sparkle
  updates are downloaded without the quarantine attribute and install cleanly.

### 6.3 Secrets and certificates

Add to `dhdtech/GoogleDriveSync` (same names as the reference repository):

| Secret | Value source | Provisioned by |
|---|---|---|
| `APPLE_CERTIFICATE_P12` | exported from this Mac's login keychain (`Developer ID Application: Diogo Dias (M8UU6956SQ)`) | me |
| `APPLE_CERTIFICATE_PASSWORD` | random password generated at export time | me |
| `APPLE_TEAM_ID` | `M8UU6956SQ` (present in the certificate's identity dump) | me |
| `APPLE_ID` | `diogo.hudson@gmail.com` (documented in the reference repo's README) | me |
| `APPLE_APP_PASSWORD` | existing Apple ID app-specific password; Apple shows it once and `security` cannot read the data-protection keychain item | **user, once, through a hidden prompt** |
| `SPARKLE_EDDSA_PRIVATE_KEY` | generated locally by Sparkle's `generate_keys`; public key written into `Info.plist` | me |

Provisioning commands (run at implementation time, values never printed):

```bash
REPO=dhdtech/GoogleDriveSync
P12_PASS=$(openssl rand -base64 24)
# Keychain prompts once for authorization; approve it. `-t identities` exports both identities on
# this Mac (Developer ID and Apple Development). CI selects Developer ID by identity name; if you
# prefer to export only the Developer ID identity, use Keychain Access → right-click the
# "Developer ID Application" identity → Export.
security export -k ~/Library/Keychains/login.keychain-db -t identities -f pkcs12 \
  -P "$P12_PASS" -o /tmp/developer_id.p12
base64 -i /tmp/developer_id.p12 | gh secret set APPLE_CERTIFICATE_P12 -R "$REPO"
printf '%s' "$P12_PASS" | gh secret set APPLE_CERTIFICATE_PASSWORD -R "$REPO"
printf '%s' "M8UU6956SQ" | gh secret set APPLE_TEAM_ID -R "$REPO"
printf '%s' "diogo.hudson@gmail.com" | gh secret set APPLE_ID -R "$REPO"
rm -f /tmp/developer_id.p12

# Sparkle key pair; the printed public key goes into Info.plist
./bin/generate_keys -x /tmp/sparkle_private.key
base64 -i /tmp/sparkle_private.key | gh secret set SPARKLE_EDDSA_PRIVATE_KEY -R "$REPO"
rm -f /tmp/sparkle_private.key
```

The user runs, exactly once:

```bash
gh secret set APPLE_APP_PASSWORD -R dhdtech/GoogleDriveSync
```

which prompts for the value without echoing it or writing it to shell history.

Verification after provisioning: `gh secret list -R dhdtech/GoogleDriveSync` shows all six names, and a
`workflow_dispatch` run completes.

---

## 7. Testing and verification

Automated (new `GoogleDriveSyncTests` target linked to the app target's pure units):

1. `RcloneLogParser` fixtures using the real lines captured in §1: copy → `copied`; failure → `failed`
   with the exact message; dry-run skip → `pendingUpload`; malformed line → skipped; stats → counters.
2. `SyncHistoryStore` retention: 5,001 summaries prunes to 5,000; entries older than 7 days are dropped;
   details and logs of dropped runs are deleted; the 200 MB log cap deletes oldest first.
3. `RetryPolicy`: auth failure → no retry; transient failure at attempt 4 → stop; attempts 2–4 → delays
   10/30/60 s.
4. `version.sh`: shell assertions run by the workflow — with no tag → patch+1 of `MARKETING_VERSION`;
   with `v1.2.1` → `1.2.2`; with an existing `v1.2.2` tag → `1.2.3`.

Manual end-to-end:

1. Force a failure (temporarily point a folder at a forbidden path): confirm 4 attempts, backoff timing,
   one notification, red menu bar icon, and one timeline in History with the exact error.
2. Fix it; confirm the icon returns to green and a later run is recorded as success.
3. Run Check for Changes, compare the list with the subsequent sync's transferred files, then Apply Now.
4. Set the interval to 30 seconds, let it run for several minutes, confirm no overlapping runs and that
   pruning keeps the history bounded.
5. Compare duration/files/bytes of a default-flag run against a tuned run on the same folder; record both
   in the PR.

Release verification:

1. `workflow_dispatch` on `main`: artifact is universal, signed, notarized, and stapled;
   `codesign --verify --deep --strict`, `spctl -a -vvv -t install`, `stapler validate` all pass.
2. Release `v1.2.1` exists with the DMG and `appcast.xml`; install it manually.
3. Push any change → `v1.2.2`; confirm the installed app detects, downloads, and installs it and reports
   the new version after relaunch.

Build-environment note: this Mac has only Command Line Tools, so `xcodebuild` and local test runs require
installing Xcode. CI is the authoritative build; local verification can start only after Xcode is installed.

---

## 8. Risks and explicit trade-offs

- **30-second syncs are expensive.** Every tick runs a full rclone comparison of the folder. This is the
  requested feature; the pacer protects the API quota, and history pruning bounds disk. Users who choose
  30 s accept the CPU/network cost.
- **Parallel transfers do not guarantee 10×.** rclone defaults to 4 concurrent transfers; the pacer and
  per-account quota decide the real ceiling. Measurement is part of the work.
- **Menu bar colouring** depends on a non-template `NSImage`; if macOS ever forces template rendering, the
  fallback is a red-tinted symbol plus the red error banner already in the popover.
- **Sparkle installs on quit.** Fully automatic updates cannot replace a running app; the user sees the new
  version on next launch.
- **Notarization is the only external dependency** in the release path; the first run validates the
  credentials end to end.

## 9. Rollout order

1. Phase A code and tests (history, logging, retry, intervals, icon, checks, UI).
2. Phase B project changes (Info.plist variables, shared scheme, Sparkle, removal of the old checker, workflow).
3. Provision secrets; the user supplies `APPLE_APP_PASSWORD`.
4. `workflow_dispatch` dry run.
5. First release `v1.2.1`; install manually.
6. Second release `v1.2.2`; verify automatic update from `v1.2.1`.
