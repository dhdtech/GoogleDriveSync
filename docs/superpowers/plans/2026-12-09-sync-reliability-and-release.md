# Sync Reliability, Speed, Release & Auto-Update Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give GoogleDriveSync a per-file sync history with exact failure reasons, fast parallel transfers, retries with a red menu bar signal, 30 s / 1 min / 5 min intervals, on-demand change checks, and a CI release pipeline that auto-versions, notarizes, and self-updates via Sparkle.

**Architecture:** Pure logic (log parsing, history storage, retry policy, rclone argument building) lives in `GoogleDriveSync/Core`, compiled both by the app target and by a SwiftPM package so it is testable with `swift test` on a machine without Xcode. `SyncManager` owns the retry/history orchestration. Phase B adds Sparkle, a shared Xcode scheme, a CI build workflow, and a tag-derived release workflow that signs, notarizes, and publishes an appcast.

**Tech Stack:** Swift 6.3 toolchain (Swift 5 language mode), SwiftUI/AppKit, rclone 1.75.0, Sparkle 2.10.1 (Swift Package Manager), GitHub Actions on `macos-latest`, `notarytool` with Apple ID + app-specific password.

**Spec:** `docs/superpowers/specs/2026-12-09-sync-reliability-and-release-design.md`

## Global Constraints

- App target: `macOSX_DEPLOYMENT_TARGET = 14.0`, `SWIFT_VERSION = 5.0`, bundle id `com.saihgupr.drivesync`.
- rclone bundled in releases: **1.75.0**, universal (`lipo` of `osx-arm64` + `osx-amd64`).
- Every rclone run: `--progress --stats-one-line --transfers 10 --checkers 16`; add `--drive-chunk-size 32M` only for `drive` remotes; add `--use-json-log -v --log-file <path>` only when the capability probe passes.
- Retry: 3 retries after the first failure (4 attempts total), delays 10 s, 30 s, 60 s; never retry authorization failures.
- History retention: 7 days, at most 5,000 summary lines, at most 200 MB of raw logs.
- History root: `~/Library/Application Support/GoogleDriveSync/` with `History/runs.jsonl`, `History/details/<uuid>.json`, `Logs/<uuid>.log`.
- New intervals: 30 s, 1 min, 5 min; `allCases` order Manual → 30 s → 1 min → 5 min → 15 min → 30 min → Hour → Day.
- Version: tag-derived patch bump; first release `v1.2.1`; build number `date +%s`.
- Sparkle 2.10.1; feed `https://github.com/dhdtech/GoogleDriveSync/releases/latest/download/appcast.xml`.
- Secrets: `APPLE_CERTIFICATE_P12`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`, `APPLE_ID`, `APPLE_APP_PASSWORD`, `SPARKLE_EDDSA_PRIVATE_KEY`.
- Do not add third-party dependencies other than Sparkle.
- Branch for all work: `sync-reliability-release` (created in Task 0). Never commit directly to `main`.

## Execution Mode — user directive (2026-12-09)

- **Do not run tests, builds, or CI checks after each task.** Implement the tasks in order and keep going.
- **Do not push, dispatch workflows, tag, merge, or release during task execution.**
- **After the final implementation task, run the checks once:** `swift test`, then one full app build/CI check on the branch.
- **Never auto-release.** Task 13 (merge to `main`) and Task 15 (release verification) require an explicit new instruction from the user. If reached, stop and ask.
- The per-task "run test / verify / push / watch CI" steps below are deferred to that single final check; the test code and verification commands are still written as specified.

## File Structure

**Create**

| Path | Responsibility |
|---|---|
| `Package.swift` | SwiftPM package compiling `GoogleDriveSync/Core` and tests |
| `GoogleDriveSync/Core/SyncHistoryModels.swift` | History value types, filters, `ParsedLog` |
| `GoogleDriveSync/Core/RcloneLogParser.swift` | JSON log line → events/counters |
| `GoogleDriveSync/Core/SyncHistoryStore.swift` | Persistence and retention |
| `GoogleDriveSync/Core/RetryPolicy.swift` | Retry decision and delays |
| `GoogleDriveSync/Core/RcloneArguments.swift` | Pure rclone argument builder + `BisyncMode` |
| `GoogleDriveSync/Core/SyncInterval.swift` | `SyncInterval` (moved out of `AppSettings.swift`) |
| `GoogleDriveSync/Managers/MenuBarIconFactory.swift` | Coloured non-template menu bar image |
| `GoogleDriveSync/Managers/AppRouter.swift` | Cross-surface settings-tab navigation |
| `GoogleDriveSync/Managers/UpdaterController.swift` | Sparkle lifecycle |
| `GoogleDriveSync/Views/HistoryView.swift` | History tab UI |
| `Tests/DriveSyncCoreTests/RcloneLogParserTests.swift` | Parser fixtures |
| `Tests/DriveSyncCoreTests/SyncHistoryStoreTests.swift` | Store/retention tests |
| `Tests/DriveSyncCoreTests/RetryPolicyTests.swift` | Retry tests |
| `Tests/DriveSyncCoreTests/RcloneArgumentsTests.swift` | Flags tests |
| `Tests/DriveSyncCoreTests/SyncIntervalTests.swift` | Interval tests |
| `GoogleDriveSync.xcodeproj/xcshareddata/xcschemes/GoogleDriveSync.xcscheme` | Shared scheme for CI |
| `.github/workflows/ci.yml` | Build + test on branches/PRs |
| `.github/workflows/release.yml` | Release on `main` |
| `.github/scripts/version.sh` | Tag-derived version + build number |

**Modify**

`GoogleDriveSync/Models/AppSettings.swift`, `GoogleDriveSync/Managers/RcloneWrapper.swift`, `GoogleDriveSync/Managers/SyncManager.swift`, `GoogleDriveSync/Views/MenuBarView.swift`, `GoogleDriveSync/Views/SettingsView.swift`, `GoogleDriveSync/GoogleDriveSyncApp.swift`, `GoogleDriveSync/Info.plist`, `GoogleDriveSync.xcodeproj/project.pbxproj`, `README.md`, `CHANGELOG.md`.

---

### Task 0: Branch and baseline

- [ ] **Step 1: Create the work branch**

```bash
cd /Volumes/2tb/github-archive/repos/dhdtech/GoogleDriveSync
git checkout -b sync-reliability-release
```

- [ ] **Step 2: Confirm the toolchain**

Run: `swift --version`
Expected: `Apple Swift version 6.3.3` or newer.

Run: `xcodebuild -version`
Expected: failure (`requires Xcode`) on this Mac. App builds are verified in CI from Task 4 onwards; do not block on it.

- [ ] **Step 3: Confirm the package test entry point is absent**

Run: `ls Package.swift`
Expected: `No such file or directory`.

---

### Task 1: Core package, models, and JSON log parser

**Files:**
- Create: `Package.swift`
- Create: `GoogleDriveSync/Core/SyncHistoryModels.swift`
- Create: `GoogleDriveSync/Core/RcloneLogParser.swift`
- Test: `Tests/DriveSyncCoreTests/RcloneLogParserTests.swift`

**Interfaces:**
- Produces: `SyncTrigger`, `SyncOutcome`, `SyncFileAction`, `SyncFileEvent`, `SyncRunSummary`, `HistoryFilter`, `ParsedLog`, `RcloneLogParser.parse(_:) -> ParsedLog`.

- [ ] **Step 1: Create the package manifest**

`Package.swift`:

```swift
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DriveSyncCore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "DriveSyncCore",
            path: "GoogleDriveSync/Core"
        ),
        .testTarget(
            name: "DriveSyncCoreTests",
            dependencies: ["DriveSyncCore"],
            path: "Tests/DriveSyncCoreTests"
        ),
    ]
)
```

- [ ] **Step 2: Create the models**

`GoogleDriveSync/Core/SyncHistoryModels.swift`:

```swift
import Foundation

enum SyncTrigger: String, Codable, CaseIterable, Sendable {
    case scheduled, manual, retry, check
}

enum SyncOutcome: String, Codable, CaseIterable, Sendable {
    case success, failed, cancelled, checkComplete
}

enum SyncFileAction: String, Codable, CaseIterable, Sendable {
    case copied, deleted, renamed, failed
    case pendingUpload, pendingDelete, pendingRename
}

struct SyncFileEvent: Codable, Equatable, Sendable {
    let path: String
    let action: SyncFileAction
    let size: Int64?
    let message: String?
}

struct SyncRunSummary: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let folderID: UUID
    let folderName: String
    let startedAt: Date
    let finishedAt: Date
    let trigger: SyncTrigger
    let attempt: Int
    let outcome: SyncOutcome
    let filesTransferred: Int
    let bytesTransferred: Int64
    let errorSummary: String?
    let hasDetails: Bool
    let logFile: String?
}

enum HistoryFilter: String, CaseIterable, Hashable, Sendable {
    case all, failed, changes
}

struct ParsedLog: Equatable, Sendable {
    var events: [SyncFileEvent] = []
    var bytes: Int64 = 0
    var transfers: Int = 0
    var deletes: Int = 0
    var errors: Int = 0
    var errorSummary: String?

    var hasMeaningfulEvents: Bool {
        !events.isEmpty || errorSummary != nil
    }
}
```

- [ ] **Step 3: Write the failing parser tests**

`Tests/DriveSyncCoreTests/RcloneLogParserTests.swift`:

```swift
import XCTest
@testable import DriveSyncCore

final class RcloneLogParserTests: XCTestCase {
    private let copiedLine = #"{"time":"2026-12-09T10:00:43.395995-03:00","level":"info","msg":"Copied (server-side copy)","size":5,"object":"a.txt","objectType":"*local.Object","source":"operations/copy.go:380"}"#
    private let deletedLine = #"{"time":"2026-12-09T10:00:43.400000-03:00","level":"info","msg":"Deleted","size":8,"object":"old.txt","objectType":"*local.Object","source":"operations/operations.go:1"}"#
    private let failedLine = #"{"time":"2026-12-09T10:00:47.348873-03:00","level":"error","msg":"Failed to copy: mkdir /System/nope: operation not permitted","object":"sub/b.txt","objectType":"*local.Object","source":"operations/copy.go:347"}"#
    private let summaryLine = #"{"time":"2026-12-09T10:00:47.350344-03:00","level":"notice","msg":"Failed to sync with 4 errors: last error was: permission denied","source":"cmd/cmd.go:336"}"#
    private let statsLine = #"{"time":"2026-12-09T10:00:43.396923-03:00","level":"info","msg":"6 B / 6 B, 100%, 0 B/s, ETA -","stats":{"bytes":6,"deletes":2,"errors":0,"transfers":3},"source":"accounting/stats.go:551"}"#
    private let dryCopyLine = #"{"time":"2026-12-09T10:03:29.442531-03:00","level":"notice","msg":"Skipped copy as --dry-run is set (size 5)","skipped":"copy","size":5,"object":"a.txt","objectType":"*local.Object","source":"operations/operations.go:2631"}"#
    private let dryDeleteLine = #"{"time":"2026-12-09T10:11:38.539380-03:00","level":"notice","msg":"Skipped delete as --dry-run is set (size 5)","skipped":"delete","size":5,"object":"extra.txt","objectType":"*local.Object","source":"operations/operations.go:2631"}"#

    func testCopiedEvent() {
        let parsed = RcloneLogParser.parse(copiedLine)
        XCTAssertEqual(parsed.events, [
            SyncFileEvent(path: "a.txt", action: .copied, size: 5, message: nil)
        ])
        XCTAssertEqual(parsed.transfers, 1)
    }

    func testDeletedEvent() {
        let parsed = RcloneLogParser.parse(deletedLine)
        XCTAssertEqual(parsed.events, [
            SyncFileEvent(path: "old.txt", action: .deleted, size: 8, message: nil)
        ])
        XCTAssertEqual(parsed.deletes, 1)
    }

    func testFailedEventKeepsExactReason() {
        let parsed = RcloneLogParser.parse(failedLine)
        XCTAssertEqual(parsed.events, [
            SyncFileEvent(
                path: "sub/b.txt",
                action: .failed,
                size: nil,
                message: "Failed to copy: mkdir /System/nope: operation not permitted"
            )
        ])
        XCTAssertEqual(parsed.errors, 1)
    }

    func testRunErrorSummary() {
        let parsed = RcloneLogParser.parse(summaryLine)
        XCTAssertEqual(
            parsed.errorSummary,
            "Failed to sync with 4 errors: last error was: permission denied"
        )
    }

    func testStatsSetCounters() {
        let parsed = RcloneLogParser.parse(statsLine)
        XCTAssertEqual(parsed.bytes, 6)
        XCTAssertEqual(parsed.transfers, 3)
        XCTAssertEqual(parsed.deletes, 2)
        XCTAssertEqual(parsed.errors, 0)
        XCTAssertTrue(parsed.events.isEmpty)
    }

    func testDryRunPendingActions() {
        let parsed = RcloneLogParser.parse(dryCopyLine + "\n" + dryDeleteLine)
        XCTAssertEqual(parsed.events, [
            SyncFileEvent(path: "a.txt", action: .pendingUpload, size: 5, message: nil),
            SyncFileEvent(path: "extra.txt", action: .pendingDelete, size: 5, message: nil),
        ])
    }

    func testStatsDoNotLowerEventCounts() {
        let parsed = RcloneLogParser.parse(copiedLine + "\n" + statsLine)
        XCTAssertEqual(parsed.transfers, 3)
        XCTAssertEqual(parsed.events.count, 1)
    }

    func testMalformedLineIsSkipped() {
        let parsed = RcloneLogParser.parse("{not json}\n" + copiedLine)
        XCTAssertEqual(parsed.events.count, 1)
    }
}
```

- [ ] **Step 4: Run the tests to verify they fail**

Run: `swift test --filter RcloneLogParserTests`
Expected: compile failure, `cannot find 'RcloneLogParser' in scope`.

- [ ] **Step 5: Implement the parser**

`GoogleDriveSync/Core/RcloneLogParser.swift`:

```swift
import Foundation

enum RcloneLogParser {
    private struct Line: Decodable {
        let level: String?
        let msg: String?
        let object: String?
        let size: Int64?
        let skipped: String?
        let stats: Stats?
    }

    private struct Stats: Decodable {
        let bytes: Int64?
        let transfers: Int?
        let deletes: Int?
        let errors: Int?
    }

    static func parse(_ text: String) -> ParsedLog {
        var parsed = ParsedLog()
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let data = rawLine.data(using: .utf8),
                  let line = try? JSONDecoder().decode(Line.self, from: data) else {
                continue
            }
            apply(line, to: &parsed)
        }
        return parsed
    }

    private static func apply(_ line: Line, to parsed: inout ParsedLog) {
        if let stats = line.stats {
            parsed.bytes = max(parsed.bytes, stats.bytes ?? 0)
            parsed.transfers = max(parsed.transfers, stats.transfers ?? 0)
            parsed.deletes = max(parsed.deletes, stats.deletes ?? 0)
            parsed.errors = max(parsed.errors, stats.errors ?? 0)
        }

        guard let msg = line.msg else { return }

        if let skipped = line.skipped, let object = line.object {
            let action: SyncFileAction
            switch skipped {
            case "copy": action = .pendingUpload
            case "delete": action = .pendingDelete
            case "move", "rename": action = .pendingRename
            default: return
            }
            parsed.events.append(
                SyncFileEvent(path: object, action: action, size: line.size, message: nil)
            )
            return
        }

        if line.level == "error", let object = line.object {
            parsed.errors += 1
            parsed.events.append(
                SyncFileEvent(path: object, action: .failed, size: line.size, message: msg)
            )
            return
        }

        if msg.hasPrefix("Failed to sync with") {
            parsed.errorSummary = msg
            return
        }

        guard let object = line.object else { return }

        if msg.hasPrefix("Copied") {
            parsed.transfers += 1
            parsed.events.append(
                SyncFileEvent(path: object, action: .copied, size: line.size, message: nil)
            )
        } else if msg.hasPrefix("Deleted") {
            parsed.deletes += 1
            parsed.events.append(
                SyncFileEvent(path: object, action: .deleted, size: line.size, message: nil)
            )
        } else if msg.hasPrefix("Renamed") || msg.hasPrefix("Moved") {
            parsed.events.append(
                SyncFileEvent(path: object, action: .renamed, size: line.size, message: nil)
            )
        }
    }
}
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `swift test --filter RcloneLogParserTests`
Expected: 8 tests pass.

- [ ] **Step 7: Commit**

```bash
git add Package.swift GoogleDriveSync/Core/SyncHistoryModels.swift GoogleDriveSync/Core/RcloneLogParser.swift Tests/DriveSyncCoreTests/RcloneLogParserTests.swift
git commit -m "Add pure sync history models and rclone JSON log parser"
```

---

### Task 2: Sync history store and retention

**Files:**
- Create: `GoogleDriveSync/Core/SyncHistoryStore.swift`
- Test: `Tests/DriveSyncCoreTests/SyncHistoryStoreTests.swift`

**Interfaces:**
- Consumes: `SyncRunSummary`, `SyncFileEvent`, `HistoryFilter` from Task 1.
- Produces: `SyncHistoryStore` actor with `init(baseDirectory:configuration:fileManager:now:)`, `record(_:events:rawLogText:)`, `recent(limit:filter:)`, `details(for:)`, `logURL(for:)`, `pruneIfNeeded()`, and nonisolated `historyDirectory`, `logsDirectory`.

- [ ] **Step 1: Write the failing store tests**

`Tests/DriveSyncCoreTests/SyncHistoryStoreTests.swift`:

```swift
import XCTest
@testable import DriveSyncCore

final class SyncHistoryStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DriveSyncHistoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

    private func summary(
        id: UUID = UUID(),
        date: Date,
        outcome: SyncOutcome = .success,
        hasDetails: Bool = false
    ) -> SyncRunSummary {
        SyncRunSummary(
            id: id,
            folderID: UUID(),
            folderName: "Documents",
            startedAt: date,
            finishedAt: date,
            trigger: .scheduled,
            attempt: 1,
            outcome: outcome,
            filesTransferred: hasDetails ? 1 : 0,
            bytesTransferred: hasDetails ? 10 : 0,
            errorSummary: outcome == .failed ? "Failed to sync" : nil,
            hasDetails: hasDetails,
            logFile: hasDetails ? "\(id.uuidString).log" : nil
        )
    }

    func testRecentReturnsNewestFirst() async throws {
        let store = SyncHistoryStore(baseDirectory: directory, now: { self.fixedNow })
        let older = summary(date: fixedNow.addingTimeInterval(-60))
        let newer = summary(date: fixedNow)
        try await store.record(older, events: [], rawLogText: nil)
        try await store.record(newer, events: [], rawLogText: nil)

        let runs = try await store.recent(limit: 10, filter: .all)
        XCTAssertEqual(runs.map(\.id), [newer.id, older.id])
    }

    func testFilterFailedAndChanges() async throws {
        let store = SyncHistoryStore(baseDirectory: directory, now: { self.fixedNow })
        let failed = summary(date: fixedNow, outcome: .failed)
        let changed = summary(date: fixedNow.addingTimeInterval(1), hasDetails: true)
        try await store.record(failed, events: [], rawLogText: nil)
        try await store.record(changed, events: [SyncFileEvent(path: "a.txt", action: .copied, size: 1, message: nil)], rawLogText: "{}")

        let failedRuns = try await store.recent(limit: 10, filter: .failed)
        XCTAssertEqual(failedRuns.map(\.id), [failed.id])

        let changedRuns = try await store.recent(limit: 10, filter: .changes)
        XCTAssertEqual(changedRuns.map(\.id), [changed.id])
    }

    func testPrunesByCount() async throws {
        let configuration = SyncHistoryStore.Configuration(maxSummaries: 2, maxAge: 86_400, maxLogBytes: 1_000)
        let store = SyncHistoryStore(baseDirectory: directory, configuration: configuration, now: { self.fixedNow })
        for offset in 0..<3 {
            try await store.record(
                summary(date: fixedNow.addingTimeInterval(Double(offset))),
                events: [],
                rawLogText: nil
            )
        }

        let runs = try await store.recent(limit: 10, filter: .all)
        XCTAssertEqual(runs.count, 2)
    }

    func testPrunesByAge() async throws {
        let store = SyncHistoryStore(baseDirectory: directory, now: { self.fixedNow })
        let old = summary(date: fixedNow.addingTimeInterval(-8 * 24 * 60 * 60))
        let fresh = summary(date: fixedNow)
        try await store.record(old, events: [], rawLogText: nil)
        try await store.record(fresh, events: [], rawLogText: nil)

        let runs = try await store.recent(limit: 10, filter: .all)
        XCTAssertEqual(runs.map(\.id), [fresh.id])
    }

    func testPrunedRunDeletesDetailsAndLog() async throws {
        let configuration = SyncHistoryStore.Configuration(maxSummaries: 1, maxAge: 86_400, maxLogBytes: 1_000)
        let store = SyncHistoryStore(baseDirectory: directory, configuration: configuration, now: { self.fixedNow })
        let prunedID = UUID()
        let pruned = summary(id: prunedID, date: fixedNow.addingTimeInterval(-1), hasDetails: true)
        try await store.record(
            pruned,
            events: [SyncFileEvent(path: "a.txt", action: .copied, size: 1, message: nil)],
            rawLogText: "{\"msg\":\"Copied\"}"
        )
        let detailsURL = directory
            .appendingPathComponent("History/details/\(prunedID.uuidString).json")
        let logURL = directory.appendingPathComponent("Logs/\(prunedID.uuidString).log")
        XCTAssertTrue(FileManager.default.fileExists(atPath: detailsURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: logURL.path))

        try await store.record(summary(date: fixedNow), events: [], rawLogText: nil)

        XCTAssertFalse(FileManager.default.fileExists(atPath: detailsURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: logURL.path))
    }

    func testLogByteCapDeletesOldest() async throws {
        let configuration = SyncHistoryStore.Configuration(maxSummaries: 100, maxAge: 86_400, maxLogBytes: 10)
        let store = SyncHistoryStore(baseDirectory: directory, now: { self.fixedNow })
        let firstID = UUID()
        let secondID = UUID()
        try await store.record(
            summary(id: firstID, date: fixedNow.addingTimeInterval(-1), hasDetails: true),
            events: [SyncFileEvent(path: "a", action: .copied, size: 1, message: nil)],
            rawLogText: "12345678"
        )
        try await store.record(
            summary(id: secondID, date: fixedNow, hasDetails: true),
            events: [SyncFileEvent(path: "b", action: .copied, size: 1, message: nil)],
            rawLogText: "abcdefgh"
        )

        let firstLog = directory.appendingPathComponent("Logs/\(firstID.uuidString).log")
        let secondLog = directory.appendingPathComponent("Logs/\(secondID.uuidString).log")
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstLog.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondLog.path))
    }

    func testEmptyRunWritesNoDetailsOrLog() async throws {
        let store = SyncHistoryStore(baseDirectory: directory, now: { self.fixedNow })
        let run = summary(date: fixedNow)
        try await store.record(run, events: [], rawLogText: "{\"msg\":\"nothing\"}")

        let detailsURL = directory.appendingPathComponent("History/details/\(run.id.uuidString).json")
        let logURL = directory.appendingPathComponent("Logs/\(run.id.uuidString).log")
        XCTAssertFalse(FileManager.default.fileExists(atPath: detailsURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: logURL.path))
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter SyncHistoryStoreTests`
Expected: compile failure, `cannot find 'SyncHistoryStore' in scope`.

- [ ] **Step 3: Implement the store**

`GoogleDriveSync/Core/SyncHistoryStore.swift`:

```swift
import Foundation

actor SyncHistoryStore {
    struct Configuration: Sendable {
        var maxSummaries: Int = 5_000
        var maxAge: TimeInterval = 7 * 24 * 60 * 60
        var maxLogBytes: Int64 = 200 * 1024 * 1024
    }

    nonisolated let baseDirectory: URL
    nonisolated let historyDirectory: URL
    nonisolated let logsDirectory: URL

    private let detailsDirectory: URL
    private let runsFile: URL
    private let fileManager: FileManager
    private let now: () -> Date
    private let configuration: Configuration

    init(
        baseDirectory: URL? = nil,
        configuration: Configuration = Configuration(),
        fileManager: FileManager = .default,
        now: @escaping () -> Date = Date.init
    ) {
        let root = baseDirectory ?? Self.defaultBaseDirectory(fileManager: fileManager)
        self.baseDirectory = root
        self.historyDirectory = root.appendingPathComponent("History", isDirectory: true)
        self.logsDirectory = root.appendingPathComponent("Logs", isDirectory: true)
        self.detailsDirectory = self.historyDirectory.appendingPathComponent("details", isDirectory: true)
        self.runsFile = self.historyDirectory.appendingPathComponent("runs.jsonl")
        self.fileManager = fileManager
        self.now = now
        self.configuration = configuration
    }

    private static func defaultBaseDirectory(fileManager: FileManager) -> URL {
        let appSupport = fileManager
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("GoogleDriveSync", isDirectory: true)
    }

    nonisolated func logURL(for runID: UUID) -> URL? {
        let url = logsDirectory.appendingPathComponent("\(runID.uuidString).log")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func record(
        _ summary: SyncRunSummary,
        events: [SyncFileEvent],
        rawLogText: String?
    ) throws {
        try ensureDirectories()

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var line = try encoder.encode(summary)
        line.append(0x0A)

        if fileManager.fileExists(atPath: runsFile.path) {
            let handle = try FileHandle(forWritingTo: runsFile)
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.close()
        } else {
            try line.write(to: runsFile)
        }

        if !events.isEmpty {
            let details = DetailsFile(events: events)
            let detailsURL = detailsDirectory
                .appendingPathComponent("\(summary.id.uuidString).json")
            try encoder.encode(details).write(to: detailsURL, options: .atomic)

            if let rawLogText, !rawLogText.isEmpty {
                let logURL = logsDirectory
                    .appendingPathComponent("\(summary.id.uuidString).log")
                try rawLogText.write(to: logURL, atomically: true, encoding: .utf8)
            }
        }

        try prune()
    }

    func recent(limit: Int, filter: HistoryFilter = .all) throws -> [SyncRunSummary] {
        let summaries = try readSummaries()
        let filtered = summaries.filter { summary in
            switch filter {
            case .all: return true
            case .failed: return summary.outcome == .failed
            case .changes: return summary.hasDetails
            }
        }
        return Array(filtered.suffix(limit).reversed())
    }

    func details(for runID: UUID) throws -> [SyncFileEvent] {
        let url = detailsDirectory.appendingPathComponent("\(runID.uuidString).json")
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DetailsFile.self, from: Data(contentsOf: url)).events
    }

    func pruneIfNeeded() throws {
        try prune()
    }

    private struct DetailsFile: Codable {
        let events: [SyncFileEvent]
    }

    private func ensureDirectories() throws {
        try fileManager.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: detailsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
    }

    private func readSummaries() throws -> [SyncRunSummary] {
        guard fileManager.fileExists(atPath: runsFile.path) else { return [] }
        let data = try Data(contentsOf: runsFile)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data
            .split(separator: 0x0A)
            .compactMap { try? decoder.decode(SyncRunSummary.self, from: Data($0)) }
    }

    private func prune() throws {
        try ensureDirectories()
        let all = try readSummaries()
        let cutoff = now().addingTimeInterval(-configuration.maxAge)
        var kept = all.filter { $0.finishedAt >= cutoff }
        if kept.count > configuration.maxSummaries {
            kept = Array(kept.suffix(configuration.maxSummaries))
        }

        if kept.count != all.count {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            var data = Data()
            for summary in kept {
                data.append(try encoder.encode(summary))
                data.append(0x0A)
            }
            try data.write(to: runsFile, options: .atomic)
        }

        let keptIDs = Set(kept.map { $0.id.uuidString })

        let detailFiles = (try? fileManager.contentsOfDirectory(
            at: detailsDirectory,
            includingPropertiesForKeys: nil
        )) ?? []
        for url in detailFiles {
            let id = url.deletingPathExtension().lastPathComponent
            if !keptIDs.contains(id) {
                try? fileManager.removeItem(at: url)
            }
        }

        let logFiles = (try? fileManager.contentsOfDirectory(
            at: logsDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        )) ?? []
        var keptLogs: [(url: URL, size: Int64, date: Date)] = []
        for url in logFiles {
            let id = url.deletingPathExtension().lastPathComponent
            if !keptIDs.contains(id) {
                try? fileManager.removeItem(at: url)
                continue
            }
            let values = try? url.resourceValues(
                forKeys: [.fileSizeKey, .contentModificationDateKey]
            )
            keptLogs.append((
                url,
                Int64(values?.fileSize ?? 0),
                values?.contentModificationDate ?? .distantPast
            ))
        }

        var total = keptLogs.reduce(Int64(0)) { $0 + $1.size }
        for log in keptLogs.sorted(by: { $0.date < $1.date }) where total > configuration.maxLogBytes {
            try? fileManager.removeItem(at: log.url)
            total -= log.size
        }
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter SyncHistoryStoreTests`
Expected: 8 tests pass.

- [ ] **Step 5: Commit**

```bash
git add GoogleDriveSync/Core/SyncHistoryStore.swift Tests/DriveSyncCoreTests/SyncHistoryStoreTests.swift
git commit -m "Add sync history store with age, count, and log-size retention"
```

---

### Task 3: Retry policy, rclone arguments, and intervals

**Files:**
- Create: `GoogleDriveSync/Core/RetryPolicy.swift`
- Create: `GoogleDriveSync/Core/RcloneArguments.swift`
- Create: `GoogleDriveSync/Core/SyncInterval.swift`
- Modify: `GoogleDriveSync/Models/AppSettings.swift` (remove the enum)
- Test: `Tests/DriveSyncCoreTests/RetryPolicyTests.swift`
- Test: `Tests/DriveSyncCoreTests/RcloneArgumentsTests.swift`
- Test: `Tests/DriveSyncCoreTests/SyncIntervalTests.swift`

**Interfaces:**
- Produces: `RetryPolicy.shouldRetry(isAuthorizationFailure:attempt:)`, `RetryPolicy.delay(afterAttempt:)`; `BisyncMode`; `RcloneOperation`; `RcloneArguments.build(...) -> [String]`; `SyncInterval` with new cases.

- [ ] **Step 1: Write the failing retry tests**

`Tests/DriveSyncCoreTests/RetryPolicyTests.swift`:

```swift
import XCTest
@testable import DriveSyncCore

final class RetryPolicyTests: XCTestCase {
    func testAuthorizationFailureNeverRetries() {
        XCTAssertFalse(
            RetryPolicy.shouldRetry(isAuthorizationFailure: true, attempt: 1)
        )
    }

    func testTransientFailureRetriesUntilMaxAttempts() {
        XCTAssertTrue(RetryPolicy.shouldRetry(isAuthorizationFailure: false, attempt: 1))
        XCTAssertTrue(RetryPolicy.shouldRetry(isAuthorizationFailure: false, attempt: 2))
        XCTAssertTrue(RetryPolicy.shouldRetry(isAuthorizationFailure: false, attempt: 3))
        XCTAssertFalse(RetryPolicy.shouldRetry(isAuthorizationFailure: false, attempt: 4))
    }

    func testBackoffDelays() {
        XCTAssertEqual(RetryPolicy.delay(afterAttempt: 1), 10)
        XCTAssertEqual(RetryPolicy.delay(afterAttempt: 2), 30)
        XCTAssertEqual(RetryPolicy.delay(afterAttempt: 3), 60)
        XCTAssertNil(RetryPolicy.delay(afterAttempt: 4))
        XCTAssertNil(RetryPolicy.delay(afterAttempt: 0))
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter RetryPolicyTests`
Expected: compile failure, `cannot find 'RetryPolicy' in scope`.

- [ ] **Step 3: Implement the retry policy**

`GoogleDriveSync/Core/RetryPolicy.swift`:

```swift
import Foundation

enum RetryPolicy {
    static let maxAttempts = 4
    static let backoffSeconds: [TimeInterval] = [10, 30, 60]

    static func shouldRetry(isAuthorizationFailure: Bool, attempt: Int) -> Bool {
        !isAuthorizationFailure && attempt < maxAttempts
    }

    static func delay(afterAttempt attempt: Int) -> TimeInterval? {
        guard attempt >= 1, attempt <= backoffSeconds.count else { return nil }
        return backoffSeconds[attempt - 1]
    }
}
```

- [ ] **Step 4: Write the failing argument tests**

`Tests/DriveSyncCoreTests/RcloneArgumentsTests.swift`:

```swift
import XCTest
@testable import DriveSyncCore

final class RcloneArgumentsTests: XCTestCase {
    func testOneWaySyncFlags() {
        let args = RcloneArguments.build(
            operation: .sync(dryRun: false),
            source: "/local",
            destination: "gdrive:backup",
            ignoredPatterns: [],
            logFile: "/tmp/run.log",
            supportsJSONLog: true,
            isDrive: true
        )

        XCTAssertEqual(Array(args.prefix(5)), [
            "sync", "/local", "gdrive:backup", "--progress", "--stats-one-line",
        ])
        XCTAssertTrue(args.containsPair("--transfers", "10"))
        XCTAssertTrue(args.containsPair("--checkers", "16"))
        XCTAssertTrue(args.containsPair("--drive-chunk-size", "32M"))
        XCTAssertTrue(args.containsPair("--use-json-log", nil))
        XCTAssertTrue(args.containsPair("-v", nil))
        XCTAssertTrue(args.containsPair("--log-file", "/tmp/run.log"))
        XCTAssertFalse(args.contains("--dry-run"))
    }

    func testNonDriveOmitsChunkSize() {
        let args = RcloneArguments.build(
            operation: .sync(dryRun: false),
            source: "/local",
            destination: "dropbox:backup",
            ignoredPatterns: [],
            logFile: nil,
            supportsJSONLog: false,
            isDrive: false
        )

        XCTAssertFalse(args.contains("--drive-chunk-size"))
        XCTAssertFalse(args.contains("--use-json-log"))
        XCTAssertFalse(args.contains("--log-file"))
    }

    func testDryRunUsesDryRunFlag() {
        let args = RcloneArguments.build(
            operation: .sync(dryRun: true),
            source: "/local",
            destination: "gdrive:backup",
            ignoredPatterns: [],
            logFile: "/tmp/check.log",
            supportsJSONLog: true,
            isDrive: false
        )

        XCTAssertEqual(args.last, "--dry-run")
    }

    func testBisyncFlags() {
        let args = RcloneArguments.build(
            operation: .bisync(mode: .initial, dryRun: false),
            source: "/local",
            destination: "gdrive:backup",
            ignoredPatterns: [],
            logFile: nil,
            supportsJSONLog: false,
            isDrive: false
        )

        XCTAssertEqual(Array(args.prefix(3)), ["bisync", "/local", "gdrive:backup"])
        XCTAssertTrue(args.containsPair("--resilient", nil))
        XCTAssertTrue(args.containsPair("--recover", nil))
        XCTAssertTrue(args.containsPair("--max-lock", "2m"))
        XCTAssertTrue(args.containsPair("--conflict-resolve", "newer"))
        XCTAssertTrue(args.containsPair("--resync-mode", "newer"))
    }

    func testBisyncNormalHasNoResyncMode() {
        let args = RcloneArguments.build(
            operation: .bisync(mode: .normal, dryRun: true),
            source: "/local",
            destination: "gdrive:backup",
            ignoredPatterns: [],
            logFile: nil,
            supportsJSONLog: false,
            isDrive: false
        )

        XCTAssertFalse(args.contains("--resync-mode"))
        XCTAssertEqual(args.last, "--dry-run")
    }

    func testExcludesSkipBlanksAndComments() {
        let args = RcloneArguments.build(
            operation: .sync(dryRun: false),
            source: "/local",
            destination: "gdrive:backup",
            ignoredPatterns: ["node_modules", "  ", "# comment", " *.tmp "],
            logFile: nil,
            supportsJSONLog: false,
            isDrive: false
        )

        XCTAssertTrue(args.containsPair("--exclude", "node_modules"))
        XCTAssertTrue(args.containsPair("--exclude", "*.tmp"))
        XCTAssertEqual(args.filter { $0 == "--exclude" }.count, 2)
    }
}

private extension Array where Element == String {
    func containsPair(_ flag: String, _ value: String?) -> Bool {
        guard let index = firstIndex(of: flag) else { return false }
        guard let value else { return true }
        return index + 1 < count && self[index + 1] == value
    }
}
```

- [ ] **Step 5: Run to verify failure**

Run: `swift test --filter RcloneArgumentsTests`
Expected: compile failure, `cannot find 'RcloneArguments' in scope`.

- [ ] **Step 6: Implement the argument builder**

`GoogleDriveSync/Core/RcloneArguments.swift`:

```swift
import Foundation

enum BisyncMode: Equatable {
    case normal
    case initial
    case resync
}

enum RcloneOperation: Equatable {
    case sync(dryRun: Bool)
    case bisync(mode: BisyncMode, dryRun: Bool)
}

enum RcloneArguments {
    static let transfers = 10
    static let checkers = 16
    static let driveChunkSize = "32M"

    static func build(
        operation: RcloneOperation,
        source: String,
        destination: String,
        ignoredPatterns: [String],
        logFile: String?,
        supportsJSONLog: Bool,
        isDrive: Bool
    ) -> [String] {
        var arguments: [String]
        var dryRun = false

        switch operation {
        case .sync(let isDryRun):
            dryRun = isDryRun
            arguments = ["sync", source, destination, "--progress", "--stats-one-line"]

        case .bisync(let mode, let isDryRun):
            dryRun = isDryRun
            arguments = [
                "bisync", source, destination,
                "--progress", "--stats-one-line",
                "--resilient", "--recover",
                "--max-lock", "2m",
                "--conflict-resolve", "newer",
            ]
            if mode == .initial {
                arguments += ["--resync-mode", "newer"]
            }
        }

        arguments += ["--transfers", String(transfers)]
        arguments += ["--checkers", String(checkers)]

        if isDrive {
            arguments += ["--drive-chunk-size", driveChunkSize]
        }

        if supportsJSONLog, let logFile {
            arguments += ["--use-json-log", "-v", "--log-file", logFile]
        }

        for pattern in ignoredPatterns {
            let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !trimmed.hasPrefix("#") {
                arguments += ["--exclude", trimmed]
            }
        }

        if dryRun {
            arguments.append("--dry-run")
        }

        return arguments
    }
}
```

- [ ] **Step 7: Write the interval tests**

`Tests/DriveSyncCoreTests/SyncIntervalTests.swift`:

```swift
import XCTest
@testable import DriveSyncCore

final class SyncIntervalTests: XCTestCase {
    func testNewCasesAreListedInOrder() {
        XCTAssertEqual(SyncInterval.allCases, [
            .manual, .seconds30, .minutes1, .minutes5,
            .minutes15, .minutes30, .hourly, .daily,
        ])
    }

    func testNewIntervalSeconds() {
        XCTAssertNil(SyncInterval.manual.intervalSeconds)
        XCTAssertEqual(SyncInterval.seconds30.intervalSeconds, 30)
        XCTAssertEqual(SyncInterval.minutes1.intervalSeconds, 60)
        XCTAssertEqual(SyncInterval.minutes5.intervalSeconds, 300)
    }

    func testNewDisplayNames() {
        XCTAssertEqual(SyncInterval.seconds30.displayName, "Every 30 seconds")
        XCTAssertEqual(SyncInterval.minutes1.displayName, "Every minute")
        XCTAssertEqual(SyncInterval.minutes5.displayName, "Every 5 minutes")
    }
}
```

- [ ] **Step 8: Move `SyncInterval` into the package and add the cases**

Create `GoogleDriveSync/Core/SyncInterval.swift`:

```swift
import Foundation

enum SyncInterval: Codable, Equatable, Hashable, CaseIterable {
    case manual
    case seconds30
    case minutes1
    case minutes5
    case minutes15
    case minutes30
    case hourly
    case daily
    case custom(minutes: Int)

    static var allCases: [SyncInterval] {
        [
            .manual, .seconds30, .minutes1, .minutes5,
            .minutes15, .minutes30, .hourly, .daily,
        ]
    }

    var displayName: String {
        switch self {
        case .manual: return "Manual Only"
        case .seconds30: return "Every 30 seconds"
        case .minutes1: return "Every minute"
        case .minutes5: return "Every 5 minutes"
        case .minutes15: return "Every 15 minutes"
        case .minutes30: return "Every 30 minutes"
        case .hourly: return "Every Hour"
        case .daily: return "Once a Day"
        case .custom(let minutes): return "Every \(minutes) minutes"
        }
    }

    var intervalSeconds: TimeInterval? {
        switch self {
        case .manual: return nil
        case .seconds30: return 30
        case .minutes1: return 60
        case .minutes5: return 300
        case .minutes15: return 15 * 60
        case .minutes30: return 30 * 60
        case .hourly: return 60 * 60
        case .daily: return 24 * 60 * 60
        case .custom(let minutes): return TimeInterval(minutes * 60)
        }
    }
}
```

Delete the `enum SyncInterval { ... }` block from `GoogleDriveSync/Models/AppSettings.swift` (currently lines 10-43) and leave the file starting with `import Foundation` followed by `struct AppSettings`.

- [ ] **Step 9: Run all core tests**

Run: `swift test`
Expected: all tests pass (parser 8, store 8, retry 3, arguments 6, intervals 3).

- [ ] **Step 10: Commit**

```bash
git add GoogleDriveSync/Core/RetryPolicy.swift GoogleDriveSync/Core/RcloneArguments.swift GoogleDriveSync/Core/SyncInterval.swift GoogleDriveSync/Models/AppSettings.swift Tests/DriveSyncCoreTests
git commit -m "Add retry policy, rclone argument builder, and fast sync intervals"
```

---

### Task 4: Wire Core into the app target, add the shared scheme and CI

**Files:**
- Modify: `GoogleDriveSync.xcodeproj/project.pbxproj`
- Create: `GoogleDriveSync.xcodeproj/xcshareddata/xcschemes/GoogleDriveSync.xcscheme`
- Create: `.github/workflows/ci.yml`

**Interfaces:**
- Produces: a buildable app target that compiles the six Core files; CI build verification for every later task.

- [ ] **Step 1: Add the Core build files**

In `project.pbxproj`, in the `PBXBuildFile` section, insert after the `Assets.xcassets in Resources` line:

```
		4A1234560010 /* SyncHistoryModels.swift in Sources */ = {isa = PBXBuildFile; fileRef = 4A1234550010 /* SyncHistoryModels.swift */; };
		4A1234560011 /* RcloneLogParser.swift in Sources */ = {isa = PBXBuildFile; fileRef = 4A1234550011 /* RcloneLogParser.swift */; };
		4A1234560012 /* SyncHistoryStore.swift in Sources */ = {isa = PBXBuildFile; fileRef = 4A1234550012 /* SyncHistoryStore.swift */; };
		4A1234560013 /* RetryPolicy.swift in Sources */ = {isa = PBXBuildFile; fileRef = 4A1234550013 /* RetryPolicy.swift */; };
		4A1234560014 /* RcloneArguments.swift in Sources */ = {isa = PBXBuildFile; fileRef = 4A1234550014 /* RcloneArguments.swift */; };
		4A1234560015 /* SyncInterval.swift in Sources */ = {isa = PBXBuildFile; fileRef = 4A1234550015 /* SyncInterval.swift */; };
```

- [ ] **Step 2: Add the file references**

In the `PBXFileReference` section, insert after the entitlements reference:

```
		4A1234550010 /* SyncHistoryModels.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = SyncHistoryModels.swift; sourceTree = "<group>"; };
		4A1234550011 /* RcloneLogParser.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = RcloneLogParser.swift; sourceTree = "<group>"; };
		4A1234550012 /* SyncHistoryStore.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = SyncHistoryStore.swift; sourceTree = "<group>"; };
		4A1234550013 /* RetryPolicy.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = RetryPolicy.swift; sourceTree = "<group>"; };
		4A1234550014 /* RcloneArguments.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = RcloneArguments.swift; sourceTree = "<group>"; };
		4A1234550015 /* SyncInterval.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = SyncInterval.swift; sourceTree = "<group>"; };
```

- [ ] **Step 3: Add the Core group**

In the `PBXGroup` section, insert a new group before the `Utilities` group:

```
		4A1234520007 /* Core */ = {
			isa = PBXGroup;
			children = (
				4A1234550010 /* SyncHistoryModels.swift */,
				4A1234550011 /* RcloneLogParser.swift */,
				4A1234550012 /* SyncHistoryStore.swift */,
				4A1234550013 /* RetryPolicy.swift */,
				4A1234550014 /* RcloneArguments.swift */,
				4A1234550015 /* SyncInterval.swift */,
			);
			path = Core;
			sourceTree = "<group>";
		};
```

Add `4A1234520007 /* Core */,` to the `GoogleDriveSync` group's `children` list, after the `Models` group line.

- [ ] **Step 4: Add the files to the Sources phase**

In the `PBXSourcesBuildPhase` `files` list, append:

```
				4A1234560010 /* SyncHistoryModels.swift in Sources */,
				4A1234560011 /* RcloneLogParser.swift in Sources */,
				4A1234560012 /* SyncHistoryStore.swift in Sources */,
				4A1234560013 /* RetryPolicy.swift in Sources */,
				4A1234560014 /* RcloneArguments.swift in Sources */,
				4A1234560015 /* SyncInterval.swift in Sources */,
```

- [ ] **Step 5: Validate the project file syntax**

Run: `plutil -lint GoogleDriveSync.xcodeproj/project.pbxproj`
Expected: `OK`.

- [ ] **Step 6: Create the shared scheme**

`GoogleDriveSync.xcodeproj/xcshareddata/xcschemes/GoogleDriveSync.xcscheme`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "2660"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "4A1234530002"
               BuildableName = "GoogleDriveSync.app"
               BlueprintName = "GoogleDriveSync"
               ReferencedContainer = "container:GoogleDriveSync.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "4A1234530002"
            BuildableName = "GoogleDriveSync.app"
            BlueprintName = "GoogleDriveSync"
            ReferencedContainer = "container:GoogleDriveSync.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "4A1234530002"
            BuildableName = "GoogleDriveSync.app"
            BlueprintName = "GoogleDriveSync"
            ReferencedContainer = "container:GoogleDriveSync.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
```

- [ ] **Step 7: Create the CI workflow**

`.github/workflows/ci.yml`:

```yaml
name: CI

on:
  push:
    branches-ignore: [ main ]
  pull_request:
  workflow_dispatch: {}

permissions:
  contents: read

jobs:
  build:
    runs-on: macos-latest
    steps:
      - name: Checkout
        uses: actions/checkout@v4
        with:
          fetch-depth: 0

      - name: Run core tests
        run: swift test

      - name: Build app
        run: |
          xcodebuild -project GoogleDriveSync.xcodeproj -scheme GoogleDriveSync \
            -configuration Debug -derivedDataPath build \
            CODE_SIGNING_ALLOWED=NO build
```

- [ ] **Step 8: Push the branch and watch CI**

```bash
git add GoogleDriveSync.xcodeproj/project.pbxproj GoogleDriveSync.xcodeproj/xcshareddata/xcschemes/GoogleDriveSync.xcscheme .github/workflows/ci.yml
git commit -m "Wire core sources into the app target and add CI build"
git push -u origin sync-reliability-release
gh run list --branch sync-reliability-release --limit 3
```

Expected: the CI run succeeds. If it fails, fix the pbxproj or scheme before continuing.

---

### Task 5: rclone logging and parallel transfer flags

**Files:**
- Modify: `GoogleDriveSync/Managers/RcloneWrapper.swift`
- Modify: `GoogleDriveSync/Managers/SyncManager.swift` (call-site parameters only)

**Interfaces:**
- Consumes: `RcloneArguments.build(...)`, `BisyncMode` from Task 3.
- Produces: `RcloneWrapper.sync(..., dryRun:isDrive:logFileURL:onProgress:)`, `RcloneWrapper.bidirectionalSync(..., isDrive:logFileURL:onProgress:)`, `RcloneWrapper.supportsJSONLog() async -> Bool`.

- [ ] **Step 1: Remove `BisyncMode` from the wrapper**

Delete this block at the top of `GoogleDriveSync/Managers/RcloneWrapper.swift`:

```swift
enum BisyncMode {
    case normal
    case initial
    case resync
}
```

The type now comes from `GoogleDriveSync/Core/RcloneArguments.swift`.

- [ ] **Step 2: Add the capability probe**

Inside `actor RcloneWrapper`, after `private let runner = ProcessRunner.shared`, add:

```swift
    private var cachedJSONLogSupport: Bool?

    /// True when this rclone build accepts `--use-json-log`.
    /// Probed once from `rclone help flags`; never inferred from a version number.
    func supportsJSONLog() async -> Bool {
        if let cachedJSONLogSupport { return cachedJSONLogSupport }
        let result = try? await runner.run(rclonePath, arguments: ["help", "flags"])
        let supported = result?.stdout.contains("--use-json-log") ?? false
        cachedJSONLogSupport = supported
        return supported
    }
```

- [ ] **Step 3: Replace `sync` with the argument-builder version**

Replace the whole `func sync(...)` body (currently `RcloneWrapper.swift:460-501`) with:

```swift
    func sync(
        source: String,
        destination: String,
        ignoredPatterns: [String] = [],
        dryRun: Bool = false,
        isDrive: Bool = false,
        logFileURL: URL? = nil,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> SyncResult {
        let arguments = RcloneArguments.build(
            operation: .sync(dryRun: dryRun),
            source: source,
            destination: destination,
            ignoredPatterns: ignoredPatterns,
            logFile: logFileURL?.path,
            supportsJSONLog: await supportsJSONLog(),
            isDrive: isDrive
        )

        let startTime = Date()
        let result: ProcessResult
        if let progressHandler = onProgress {
            result = try await runner.runWithProgress(rclonePath, arguments: arguments) { output in
                progressHandler(output)
            }
        } else {
            result = try await runner.run(rclonePath, arguments: arguments)
        }
        let duration = Date().timeIntervalSince(startTime)

        if result.isSuccess {
            return SyncResult(
                success: true,
                filesTransferred: parseFileCount(from: result.stdout),
                bytesTransferred: parseByteCount(from: result.stdout),
                duration: duration,
                error: nil
            )
        }

        let message = result.stderr.isEmpty ? result.stdout : result.stderr
        throw RcloneError.syncFailed(message)
    }
```

- [ ] **Step 4: Replace `bidirectionalSync` with the argument-builder version**

Replace the whole `func bidirectionalSync(...)` (currently `RcloneWrapper.swift:547-...)` with:

```swift
    func bidirectionalSync(
        local: String,
        remote: String,
        ignoredPatterns: [String] = [],
        mode: BisyncMode,
        dryRun: Bool = false,
        isDrive: Bool = false,
        logFileURL: URL? = nil,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> SyncResult {
        let arguments = RcloneArguments.build(
            operation: .bisync(mode: mode, dryRun: dryRun),
            source: local,
            destination: remote,
            ignoredPatterns: ignoredPatterns,
            logFile: logFileURL?.path,
            supportsJSONLog: await supportsJSONLog(),
            isDrive: isDrive
        )

        let startTime = Date()
        let result: ProcessResult
        if let progressHandler = onProgress {
            result = try await runner.runWithProgress(rclonePath, arguments: arguments) { output in
                progressHandler(output)
            }
        } else {
            result = try await runner.run(rclonePath, arguments: arguments)
        }
        let duration = Date().timeIntervalSince(startTime)

        guard result.isSuccess else {
            let message = result.stderr.isEmpty ? result.stdout : result.stderr
            if result.exitCode == 7 {
                throw RcloneError.bisyncNeedsResync(message)
            }
            throw RcloneError.syncFailed(message)
        }

        return SyncResult(
            success: true,
            filesTransferred: parseFileCount(from: result.stdout),
            bytesTransferred: parseByteCount(from: result.stdout),
            duration: duration,
            error: nil
        )
    }
```

- [ ] **Step 5: Compile-check in CI**

```bash
git add GoogleDriveSync/Managers/RcloneWrapper.swift
git commit -m "Add JSON logging, parallel transfers, and drive chunk tuning to rclone calls"
git push
gh run watch --branch sync-reliability-release
```

Expected: CI builds. Type errors at the `SyncManager` call sites are expected only if the old calls pass no new labels; the new parameters all have defaults, so existing calls compile unchanged.

---

### Task 6: Retry loop and history recording in SyncManager

**Files:**
- Modify: `GoogleDriveSync/Managers/SyncManager.swift`

**Interfaces:**
- Consumes: `SyncHistoryStore`, `RcloneLogParser`, `RetryPolicy`, `SyncRunSummary`, `ParsedLog`.
- Produces: `SyncManager.syncAll(trigger:)`, `syncFolder(_:trigger:)`, `loadHistory(limit:)`, `setHistoryFilter(_:)`, `historyDetails(for:)`, `historyLogURL(for:)`, `menuBarImage`.

- [ ] **Step 1: Add state and the store**

After `private let settingsKey = "DriveSync.Settings"` (`SyncManager.swift:108`), add:

```swift
    private let historyStore = SyncHistoryStore()
    @Published var recentRuns: [SyncRunSummary] = []
    @Published var historyFilter: HistoryFilter = .all
```

- [ ] **Step 2: Add the attempt type and execution helpers**

Insert before `// MARK: - Timer` (`SyncManager.swift:791`):

```swift
    // MARK: - Sync execution

    private struct Attempt {
        let runID: UUID
        let attemptNumber: Int
        let startedAt: Date
        let finishedAt: Date
        let syncResult: SyncResult?
        let error: Error?
        let parsed: ParsedLog
        let logText: String?
        let outcome: SyncOutcome
        let errorSummary: String?
    }

    private func executeAttempt(
        folderID: UUID,
        attemptNumber: Int,
        dryRun: Bool
    ) async -> Attempt? {
        guard let folder = folders.first(where: { $0.id == folderID }) else { return nil }
        if !dryRun, let index = folders.firstIndex(where: { $0.id == folderID }) {
            folders[index].lastSyncStatus = .syncing
        }

        let runID = UUID()
        let startedAt = Date()
        let resolvedPath = resolveLocalPath(folder.localPath)
        let isDrive = availableRemotes
            .first(where: { $0.name == folder.remoteName })?
            .type == "drive"
        let logURL = historyStore.logsDirectory
            .appendingPathComponent("\(runID.uuidString).log")
        try? FileManager.default.createDirectory(
            at: historyStore.logsDirectory,
            withIntermediateDirectories: true
        )

        var syncResult: SyncResult?
        var thrown: Error?
        do {
            switch folder.syncMode {
            case .sync:
                syncResult = try await rclone.sync(
                    source: resolvedPath,
                    destination: folder.fullRemotePath,
                    ignoredPatterns: folder.ignoredPatterns,
                    dryRun: dryRun,
                    isDrive: isDrive,
                    logFileURL: logURL
                ) { [weak self] progress in
                    Task { @MainActor in
                        self?.syncProgress = self?.simplifyProgress(progress) ?? progress
                        self?.syncProgressPercent = self?.parseProgressPercent(from: progress)
                    }
                }

            case .bisync:
                let mode: BisyncMode
                switch folder.bisyncState {
                case .uninitialized: mode = .initial
                case .ready: mode = .normal
                case .needsResync: mode = .resync
                }

                syncResult = try await rclone.bidirectionalSync(
                    local: resolvedPath,
                    remote: folder.fullRemotePath,
                    ignoredPatterns: folder.ignoredPatterns,
                    mode: mode,
                    dryRun: dryRun,
                    isDrive: isDrive,
                    logFileURL: logURL
                ) { [weak self] progress in
                    Task { @MainActor in
                        self?.syncProgress = self?.simplifyProgress(progress) ?? progress
                        self?.syncProgressPercent = self?.parseProgressPercent(from: progress)
                    }
                }
            }
        } catch {
            thrown = error
        }

        let logText = try? String(contentsOf: logURL, encoding: .utf8)
        let parsed = logText.map(RcloneLogParser.parse) ?? ParsedLog()
        let finishedAt = Date()

        let outcome: SyncOutcome
        if thrown != nil {
            outcome = syncCancelled ? .cancelled : .failed
        } else if dryRun {
            outcome = .checkComplete
        } else {
            outcome = .success
        }

        let cleanedError = thrown.map {
            RcloneError.cleanErrorMessage($0.localizedDescription)
        }
        let errorSummary = parsed.errorSummary ?? cleanedError

        return Attempt(
            runID: runID,
            attemptNumber: attemptNumber,
            startedAt: startedAt,
            finishedAt: finishedAt,
            syncResult: syncResult,
            error: thrown,
            parsed: parsed,
            logText: logText,
            outcome: outcome,
            errorSummary: errorSummary
        )
    }

    private func record(
        _ attempt: Attempt,
        folderID: UUID,
        trigger: SyncTrigger
    ) async {
        let folderName = folders
            .first(where: { $0.id == folderID })?
            .displayName ?? "Folder"

        let summary = SyncRunSummary(
            id: attempt.runID,
            folderID: folderID,
            folderName: folderName,
            startedAt: attempt.startedAt,
            finishedAt: attempt.finishedAt,
            trigger: trigger,
            attempt: attempt.attemptNumber,
            outcome: attempt.outcome,
            filesTransferred: attempt.parsed.transfers > 0
                ? attempt.parsed.transfers
                : (attempt.syncResult?.filesTransferred ?? 0),
            bytesTransferred: attempt.parsed.bytes > 0
                ? attempt.parsed.bytes
                : (attempt.syncResult?.bytesTransferred ?? 0),
            errorSummary: attempt.errorSummary,
            hasDetails: !attempt.parsed.events.isEmpty,
            logFile: attempt.parsed.events.isEmpty
                ? nil
                : "\(attempt.runID.uuidString).log"
        )

        try? await historyStore.record(
            summary,
            events: attempt.parsed.events,
            rawLogText: attempt.logText
        )
        await loadHistory()
    }

    private func waitDuringBackoff(seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if syncCancelled { return false }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return !syncCancelled
    }

    private func runFolder(folderID: UUID, trigger: SyncTrigger) async {
        var attemptNumber = 1

        while true {
            guard !syncCancelled else { return }

            // The folder may be edited while rclone runs; only trust a bisync
            // success when the configuration the run started with is unchanged.
            let captured = folders
                .first(where: { $0.id == folderID })
                .map {
                    (
                        localPath: $0.localPath,
                        remotePath: $0.fullRemotePath,
                        ignored: $0.ignoredPatterns,
                        mode: $0.syncMode
                    )
                }

            guard let attempt = await executeAttempt(
                folderID: folderID,
                attemptNumber: attemptNumber,
                dryRun: false
            ) else { return }

            await record(
                attempt,
                folderID: folderID,
                trigger: attemptNumber == 1 ? trigger : .retry
            )

            let isAuthFailure = (attempt.error as? RcloneError)?
                .isAuthorizationFailure ?? false
            let willRetry = attempt.outcome == .failed
                && RetryPolicy.shouldRetry(
                    isAuthorizationFailure: isAuthFailure,
                    attempt: attemptNumber
                )

            if let index = folders.firstIndex(where: { $0.id == folderID }) {
                switch attempt.outcome {
                case .success:
                    let unchanged = captured?.localPath == folders[index].localPath
                        && captured?.remotePath == folders[index].fullRemotePath
                        && captured?.ignored == folders[index].ignoredPatterns
                        && captured?.mode == folders[index].syncMode

                    folders[index].lastSyncDate = Date()
                    folders[index].lastSyncStatus = .success
                    folders[index].lastError = nil
                    accountsNeedingReconnect.remove(folders[index].remoteName)
                    if unchanged, folders[index].syncMode == .bisync {
                        folders[index].bisyncState = .ready
                    }

                case .cancelled:
                    folders[index].lastSyncStatus = .idle
                    folders[index].lastError = nil

                case .failed:
                    if folders[index].syncMode == .bisync,
                       let rcloneError = attempt.error as? RcloneError,
                       case .bisyncNeedsResync = rcloneError {
                        folders[index].bisyncState = .needsResync
                    }
                    if !willRetry {
                        folders[index].lastSyncStatus = .error
                        folders[index].lastError = attempt.errorSummary
                        if let error = attempt.error {
                            noteSyncFailure(error, remoteName: folders[index].remoteName)
                        }
                    }

                case .checkComplete:
                    break
                }
            }
            saveFolders()

            guard willRetry,
                  let delay = RetryPolicy.delay(afterAttempt: attemptNumber) else {
                return
            }
            attemptNumber += 1
            guard await waitDuringBackoff(seconds: delay) else { return }
        }
    }

    private func finishSync(notify: Bool = true) {
        let wasCancelled = syncCancelled
        currentSyncFolder = nil
        syncProgress = ""
        syncProgressPercent = nil
        syncCancelled = false
        isSyncing = false

        if !wasCancelled {
            lastSyncDate = Date()
        }

        saveFolders()

        if notify && !wasCancelled {
            Task { await sendSyncNotification(folders) }
        }
    }

    func loadHistory(limit: Int = 500) async {
        recentRuns = (try? await historyStore.recent(
            limit: limit,
            filter: historyFilter
        )) ?? []
    }

    func setHistoryFilter(_ filter: HistoryFilter, limit: Int = 500) async {
        historyFilter = filter
        await loadHistory(limit: limit)
    }

    func historyDetails(for runID: UUID) async -> [SyncFileEvent] {
        (try? await historyStore.details(for: runID)) ?? []
    }

    func historyLogURL(for runID: UUID) -> URL? {
        historyStore.logURL(for: runID)
    }
```

`Attempt.attemptNumber` is set by `executeAttempt` and consumed by `record`; both blocks above already include it.

- [ ] **Step 3: Replace `syncAll`**

Replace the entire `func syncAll() async { ... }` (`SyncManager.swift:398-546`) with:

```swift
    func syncAll(trigger: SyncTrigger = .manual) async {
        guard !isSyncing else { return }
        syncCancelled = false
        isSyncing = true

        let folderIDs = folders
            .filter { $0.isEnabled }
            .map { $0.id }

        for folderID in folderIDs {
            guard !syncCancelled else { break }
            currentSyncFolder = folders.first(where: { $0.id == folderID })
            await runFolder(folderID: folderID, trigger: trigger)
        }

        finishSync()
    }
```

- [ ] **Step 4: Replace `syncFolder`**

Replace the entire `func syncFolder(_ folder: SyncFolder) async { ... }` (`SyncManager.swift:560-679`) with:

```swift
    func syncFolder(_ folder: SyncFolder, trigger: SyncTrigger = .manual) async {
        guard !isSyncing else { return }
        guard folders.contains(where: { $0.id == folder.id }) else { return }

        syncCancelled = false
        isSyncing = true
        currentSyncFolder = folder
        await runFolder(folderID: folder.id, trigger: trigger)
        finishSync(notify: false)
    }
```

- [ ] **Step 5: Update the launch and timer calls**

In `init`, change `await syncAll()` to `await syncAll(trigger: .manual)`.

In `scheduleSync`, set the timer tolerance after creating it and change the timer body:

```swift
        syncTimer?.tolerance = min(interval * 0.1, 2)
```

```swift
                await self?.syncAll(trigger: .scheduled)
```

In `scheduleDailySync`, change the timer body `await self?.syncAll()` to `await self?.syncAll(trigger: .scheduled)`.

- [ ] **Step 6: Add the menu bar image property**

Next to `statusIcon` (`SyncManager.swift:65`), add:

```swift
    var menuBarImage: NSImage {
        MenuBarIconFactory.image(
            rcloneInstalled: isRcloneInstalled,
            isSyncing: isSyncing,
            hasFolderError: enabledFolders.contains { $0.lastSyncStatus == .error },
            needsReconnect: !accountsNeedingReconnect.isEmpty
        )
    }
```

`MenuBarIconFactory` is created in Task 7; this reference intentionally fails to compile until then.

- [ ] **Step 7: Commit**

```bash
git add GoogleDriveSync/Managers/SyncManager.swift
git commit -m "Add retry loop and sync history recording to SyncManager"
```

Do not push yet: the next task adds `MenuBarIconFactory`, which this task references.

---

### Task 7: Coloured menu bar icon

**Files:**
- Create: `GoogleDriveSync/Managers/MenuBarIconFactory.swift`
- Modify: `GoogleDriveSync/GoogleDriveSyncApp.swift`
- Modify: `GoogleDriveSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `MenuBarIconFactory.image(rcloneInstalled:isSyncing:hasFolderError:needsReconnect:) -> NSImage`; `SyncManager.menuBarImage` (Task 6).

- [ ] **Step 1: Create the factory**

`GoogleDriveSync/Managers/MenuBarIconFactory.swift`:

```swift
import AppKit

enum MenuBarIconFactory {
    static func image(
        rcloneInstalled: Bool,
        isSyncing: Bool,
        hasFolderError: Bool,
        needsReconnect: Bool
    ) -> NSImage {
        let symbol: String
        let color: NSColor

        if !rcloneInstalled {
            symbol = "exclamationmark.icloud"
            color = .systemRed
        } else if hasFolderError || needsReconnect {
            symbol = "xmark.icloud"
            color = .systemRed
        } else if isSyncing {
            symbol = "arrow.triangle.2.circlepath.icloud"
            color = .systemOrange
        } else {
            symbol = "checkmark.icloud"
            color = .systemGreen
        }

        let configuration = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))

        guard let image = NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: "GoogleDriveSync"
        )?.withSymbolConfiguration(configuration) else {
            return NSImage(size: NSSize(width: 16, height: 16))
        }

        // A template image is recoloured by the menu bar; a non-template image keeps its colour.
        image.isTemplate = false
        return image
    }
}
```

- [ ] **Step 2: Use it in the app's menu bar label**

In `GoogleDriveSyncApp.swift`, replace:

```swift
            Image(systemName: syncManager.statusIcon)
```

with:

```swift
            Image(nsImage: syncManager.menuBarImage)
```

- [ ] **Step 3: Add the file to the project**

In `project.pbxproj`:

1. `PBXBuildFile`:
```
		4A1234560016 /* MenuBarIconFactory.swift in Sources */ = {isa = PBXBuildFile; fileRef = 4A1234550016 /* MenuBarIconFactory.swift */; };
```

2. `PBXFileReference`:
```
		4A1234550016 /* MenuBarIconFactory.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = MenuBarIconFactory.swift; sourceTree = "<group>"; };
```

3. `Managers` group children, after `DriveAccountConnector.swift`:
```
				4A1234550016 /* MenuBarIconFactory.swift */,
```

4. Sources phase, after `DriveAccountConnector.swift in Sources`:
```
				4A1234560016 /* MenuBarIconFactory.swift in Sources */,
```

- [ ] **Step 4: Validate and push**

```bash
plutil -lint GoogleDriveSync.xcodeproj/project.pbxproj
git add GoogleDriveSync/Managers/MenuBarIconFactory.swift GoogleDriveSync/GoogleDriveSyncApp.swift GoogleDriveSync.xcodeproj/project.pbxproj
git commit -m "Show a coloured red or green menu bar icon"
git push
gh run watch --branch sync-reliability-release
```

Expected: CI builds and tests pass.

---

### Task 8: History router, History tab, and notification routing

**Files:**
- Create: `GoogleDriveSync/Managers/AppRouter.swift`
- Create: `GoogleDriveSync/Views/HistoryView.swift`
- Modify: `GoogleDriveSync/Views/SettingsView.swift`
- Modify: `GoogleDriveSync/Views/MenuBarView.swift`
- Modify: `GoogleDriveSync/GoogleDriveSyncApp.swift`
- Modify: `GoogleDriveSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Consumes: `SyncManager.recentRuns`, `loadHistory`, `setHistoryFilter`, `historyDetails(for:)`, `historyLogURL(for:)`, `syncFolder(_:)`.
- Produces: History tab (tag 3), menu bar entry, notification action.

- [ ] **Step 1: Create the router**

`GoogleDriveSync/Managers/AppRouter.swift`:

```swift
import Combine
import Foundation

@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    @Published var pendingTab: Int?

    private init() {}

    func openSettingsTab(_ tab: Int) {
        pendingTab = tab
    }

    func takePendingTab() -> Int? {
        defer { pendingTab = nil }
        return pendingTab
    }
}
```

- [ ] **Step 2: Create the History view**

`GoogleDriveSync/Views/HistoryView.swift`:

```swift
import AppKit
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var syncManager: SyncManager
    @State private var selectedRunID: UUID?
    @State private var details: [SyncFileEvent] = []
    @State private var filter: HistoryFilter = .all
    @State private var limit = 200

    private var selectedRun: SyncRunSummary? {
        syncManager.recentRuns.first { $0.id == selectedRunID }
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                Picker("Filter", selection: $filter) {
                    Text("All").tag(HistoryFilter.all)
                    Text("Failed").tag(HistoryFilter.failed)
                    Text("Changes").tag(HistoryFilter.changes)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(8)

                List(syncManager.recentRuns, selection: $selectedRunID) { run in
                    HistoryRow(run: run)
                        .tag(run.id)
                }
                .listStyle(.inset)
            }
            .frame(minWidth: 240, idealWidth: 280, maxWidth: 340)

            Group {
                if let run = selectedRun {
                    detail(for: run)
                } else {
                    ContentUnavailableView(
                        "Select a Run",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Sync results and file-level errors appear here.")
                    )
                }
            }
            .frame(minWidth: 360)
        }
        .task { await syncManager.loadHistory(limit: limit) }
        .onChange(of: filter) { _, newValue in
            Task { await syncManager.setHistoryFilter(newValue, limit: limit) }
        }
        .onChange(of: selectedRunID) { _, _ in
            Task {
                guard let id = selectedRunID else {
                    details = []
                    return
                }
                details = await syncManager.historyDetails(for: id)
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Sync All") {
                    Task { await syncManager.syncAll() }
                }
                .disabled(syncManager.isSyncing)

                Button("Load More") {
                    limit += 200
                    Task { await syncManager.loadHistory(limit: limit) }
                }
                .disabled(syncManager.recentRuns.count < limit)

                Spacer()
            }
            .padding(8)
        }
    }

    private func detail(for run: SyncRunSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(run.folderName)
                        .font(.headline)
                    Text("\(run.trigger.rawValue.capitalized) · attempt \(run.attempt) · \(run.startedAt.formatted(date: .abbreviated, time: .standard))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(run.outcome.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(run.outcome == .failed ? .red : .secondary)
            }

            if let error = run.errorSummary {
                Text(error)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08))
                    .cornerRadius(6)
            }

            HStack(spacing: 12) {
                Label("\(run.filesTransferred) files", systemImage: "doc")
                Label(ByteCountFormatter.string(fromByteCount: run.bytesTransferred, countStyle: .file), systemImage: "arrow.up.arrow.down")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if details.isEmpty {
                Text("No file-level events recorded for this run.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Table(details) {
                    TableColumn("File", value: \.path)
                    TableColumn("Action") { event in
                        Text(event.action.rawValue)
                    }
                    TableColumn("Size") { event in
                        Text(event.size.map {
                            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                        } ?? "")
                    }
                    TableColumn("Reason") { event in
                        Text(event.message ?? "")
                            .textSelection(.enabled)
                    }
                }
            }

            HStack {
                if run.trigger == .check {
                    Button("Apply Now") {
                        guard let folder = syncManager.folders.first(where: { $0.id == run.folderID }) else { return }
                        Task { await syncManager.syncFolder(folder) }
                    }
                    .disabled(syncManager.isSyncing)
                }

                Button("Retry") {
                    guard let folder = syncManager.folders.first(where: { $0.id == run.folderID }) else { return }
                    Task { await syncManager.syncFolder(folder) }
                }
                .disabled(syncManager.isSyncing)

                Button("Copy Error") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copyText(for: run), forType: .string)
                }
                .disabled(run.errorSummary == nil && details.allSatisfy { $0.message == nil })

                if let url = syncManager.historyLogURL(for: run.id) {
                    Button("Open Log") {
                        NSWorkspace.shared.open(url)
                    }
                }

                Button("Reveal Logs Folder") {
                    NSWorkspace.shared.open(syncManager.historyRootURL)
                }

                Spacer()
            }
            .controlSize(.small)
        }
        .padding()
    }

    private func copyText(for run: SyncRunSummary) -> String {
        var lines: [String] = []
        if let error = run.errorSummary {
            lines.append(error)
        }
        for event in details where event.message != nil {
            lines.append("\(event.path): \(event.message ?? "")")
        }
        return lines.joined(separator: "\n")
    }
}

private struct HistoryRow: View {
    let run: SyncRunSummary

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(run.folderName)
                    .font(.callout)
                    .lineLimit(1)
                Text("\(run.startedAt.formatted(date: .omitted, time: .shortened)) · \(run.trigger.rawValue)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if run.hasDetails {
                Text("\(run.filesTransferred)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        switch run.outcome {
        case .success: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .cancelled: return "minus.circle"
        case .checkComplete: return "magnifyingglass.circle"
        }
    }

    private var color: Color {
        switch run.outcome {
        case .success: return .green
        case .failed: return .red
        case .cancelled: return .secondary
        case .checkComplete: return .blue
        }
    }
}
```

- [ ] **Step 3: Add the history root URL to SyncManager**

In `SyncManager`, next to the history helpers from Task 6, add:

```swift
    var historyRootURL: URL {
        historyStore.baseDirectory
    }
```

- [ ] **Step 4: Add the History tab and consume pending tabs**

In `SettingsView.swift`:

1. Add at the top of the struct:
```swift
    @ObservedObject private var router = AppRouter.shared
```

2. Add a fourth tab after `GeneralSettingsView`:
```swift
            HistoryView()
                .tabItem {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .tag(3)
```

3. Change `.frame(width: 500, height: 450)` to `.frame(width: 640, height: 540)`.

4. Extend the existing `.onAppear` and `.onChange` blocks with:
```swift
            if let tab = router.takePendingTab() {
                selectedTab = tab
            }
```
and
```swift
        .onChange(of: router.pendingTab) { _, _ in
            if let tab = router.takePendingTab() {
                selectedTab = tab
            }
        }
```

- [ ] **Step 5: Add the menu bar entry**

In `MenuBarView.swift`'s `actionsSection`, insert before the Settings button:

```swift
            Button {
                AppRouter.shared.openSettingsTab(3)
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            } label: {
                Label("Sync History...", systemImage: "clock.arrow.circlepath")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
```

Also, inside `errorBanner`'s `if !foldersWithErrors.isEmpty` block, after the `ForEach(foldersWithErrors)`, add:

```swift
                    Button("View in History") {
                        AppRouter.shared.openSettingsTab(3)
                        NSApp.activate(ignoringOtherApps: true)
                        openSettings()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .pointingHandCursor()
```

- [ ] **Step 6: Route the notification action**

In `GoogleDriveSyncApp.swift`, replace the empty `didReceive` body with:

```swift
        if response.notification.request.content.categoryIdentifier == "SYNC_ERROR" {
            AppRouter.shared.openSettingsTab(3)
            NSApp.activate(ignoringOtherApps: true)
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
        completionHandler()
```

- [ ] **Step 7: Add the new files to the project**

`project.pbxproj`:

1. `PBXBuildFile`:
```
		4A1234560017 /* AppRouter.swift in Sources */ = {isa = PBXBuildFile; fileRef = 4A1234550017 /* AppRouter.swift */; };
		4A1234560018 /* HistoryView.swift in Sources */ = {isa = PBXBuildFile; fileRef = 4A1234550018 /* HistoryView.swift */; };
```

2. `PBXFileReference`:
```
		4A1234550017 /* AppRouter.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = AppRouter.swift; sourceTree = "<group>"; };
		4A1234550018 /* HistoryView.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = HistoryView.swift; sourceTree = "<group>"; };
```

3. `Managers` group children, after `MenuBarIconFactory.swift`:
```
				4A1234550017 /* AppRouter.swift */,
```

4. `Views` group children, after `AddAccountSheet.swift`:
```
				4A1234550018 /* HistoryView.swift */,
```

5. Sources phase, after `MenuBarIconFactory.swift in Sources` and after `AddAccountSheet.swift in Sources` respectively:
```
				4A1234560017 /* AppRouter.swift in Sources */,
				4A1234560018 /* HistoryView.swift in Sources */,
```

- [ ] **Step 8: Build in CI**

```bash
plutil -lint GoogleDriveSync.xcodeproj/project.pbxproj
git add GoogleDriveSync/Managers/AppRouter.swift GoogleDriveSync/Views/HistoryView.swift GoogleDriveSync/Views/SettingsView.swift GoogleDriveSync/Views/MenuBarView.swift GoogleDriveSync/GoogleDriveSyncApp.swift GoogleDriveSync/Managers/SyncManager.swift GoogleDriveSync.xcodeproj/project.pbxproj
git commit -m "Add sync history tab, menu bar entry, and notification routing"
git push
gh run watch --branch sync-reliability-release
```

Expected: CI builds.

---

### Task 9: On-demand change check

**Files:**
- Modify: `GoogleDriveSync/Managers/SyncManager.swift`
- Modify: `GoogleDriveSync/Views/MenuBarView.swift`

**Interfaces:**
- Consumes: `executeAttempt(dryRun: true)`, `record(_:folderID:trigger:)`.
- Produces: `SyncManager.checkForChanges(_:)`, `SyncManager.checkAll()`.

- [ ] **Step 1: Add the check methods**

In `SyncManager`, after `historyLogURL(for:)`, add:

```swift
    private func canCheck(_ folder: SyncFolder) -> Bool {
        folder.syncMode == .sync || folder.bisyncState != .uninitialized
    }

    func checkForChanges(_ folder: SyncFolder) async {
        guard !isSyncing, canCheck(folder) else { return }
        syncCancelled = false
        isSyncing = true
        currentSyncFolder = folder
        await performCheck(folderID: folder.id)
        finishSync(notify: false)
    }

    func checkAll() async {
        guard !isSyncing else { return }
        syncCancelled = false
        isSyncing = true

        for folder in folders.filter({ $0.isEnabled && canCheck($0) }) {
            guard !syncCancelled else { break }
            currentSyncFolder = folder
            await performCheck(folderID: folder.id)
        }

        finishSync(notify: false)
    }

    private func performCheck(folderID: UUID) async {
        guard let attempt = await executeAttempt(
            folderID: folderID,
            attemptNumber: 1,
            dryRun: true
        ) else { return }

        await record(attempt, folderID: folderID, trigger: .check)
    }
```

- [ ] **Step 2: Add Check All to the History tab**

In `HistoryView.swift`'s bottom bar, insert before the Sync All button:

```swift
                Button("Check All") {
                    Task { await syncManager.checkAll() }
                }
                .disabled(syncManager.isSyncing)
```

- [ ] **Step 3: Add the folder-menu action**

In `MenuBarView.swift`'s `FolderRowView` menu, insert after "Sync Now":

```swift
                Button("Check for Changes") {
                    Task {
                        await syncManager.checkForChanges(folder)
                    }
                }
                .disabled(
                    syncManager.isSyncing
                    || (folder.syncMode == .bisync && folder.bisyncState == .uninitialized)
                )
```

- [ ] **Step 4: Commit and verify**

```bash
git add GoogleDriveSync/Managers/SyncManager.swift GoogleDriveSync/Views/MenuBarView.swift GoogleDriveSync/Views/HistoryView.swift
git commit -m "Add on-demand change check using rclone dry-run"
git push
gh run watch --branch sync-reliability-release
```

Expected: CI builds.

---

### Task 10: Version variables in Info.plist

**Files:**
- Modify: `GoogleDriveSync/Info.plist`

- [ ] **Step 1: Replace the literal versions**

Change:

```xml
	<key>CFBundleShortVersionString</key>
	<string>1.2.0</string>
	<key>CFBundleVersion</key>
	<string>3</string>
```

to:

```xml
	<key>CFBundleShortVersionString</key>
	<string>$(MARKETING_VERSION)</string>
	<key>CFBundleVersion</key>
	<string>$(CURRENT_PROJECT_VERSION)</string>
```

- [ ] **Step 2: Verify the placeholders are correct**

Run: `plutil -lint GoogleDriveSync/Info.plist`
Expected: `OK`.

Run: `grep -n "MARKETING_VERSION\|CURRENT_PROJECT_VERSION" GoogleDriveSync/Info.plist`
Expected: both substitution lines.

- [ ] **Step 3: Commit**

```bash
git add GoogleDriveSync/Info.plist
git commit -m "Read app version from build settings instead of literal plist values"
```

---

### Task 11: Sparkle auto-update and removal of the old checker

**Files:**
- Create: `GoogleDriveSync/Managers/UpdaterController.swift`
- Modify: `GoogleDriveSync/GoogleDriveSyncApp.swift`
- Modify: `GoogleDriveSync/Views/SettingsView.swift`
- Modify: `GoogleDriveSync/Managers/SyncManager.swift`
- Modify: `GoogleDriveSync/Info.plist`
- Modify: `GoogleDriveSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `UpdaterController` with `checkForUpdates()` and `updater`; Info.plist Sparkle keys; removal of `checkForUpdates`, `compareVersions`, `performAutomaticUpdateCheck`, `sendUpdateNotification`, `GitHubRelease`.

- [ ] **Step 1: Generate the Sparkle key pair and store the private key**

This step writes a GitHub secret. Ask the user to confirm before running it.

```bash
cd /tmp/sparkle-check
./bin/generate_keys                   # generates the key pair in the login Keychain and prints the public key
PUBLIC_KEY=$(./bin/generate_keys -p | grep -oE '[A-Za-z0-9+/=]{40,}' | head -1)
test -n "$PUBLIC_KEY"
echo "Public key: $PUBLIC_KEY"
./bin/generate_keys -x /tmp/sparkle_private.key
base64 -i /tmp/sparkle_private.key | gh secret set SPARKLE_EDDSA_PRIVATE_KEY -R dhdtech/GoogleDriveSync
rm -f /tmp/sparkle_private.key
```

Expected: the Keychain may ask permission; approve it. A base64 public key is printed; the secret is set. Record the public key for Step 4.

- [ ] **Step 2: Create the updater controller**

`GoogleDriveSync/Managers/UpdaterController.swift`:

```swift
import Combine
import Sparkle

@MainActor
final class UpdaterController: ObservableObject {
    private let controller: SPUStandardUpdaterController

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        controller.updater.automaticallyDownloadsUpdates = true
    }

    var updater: SPUUpdater {
        controller.updater
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}
```

- [ ] **Step 3: Wire the updater into the app**

In `GoogleDriveSyncApp.swift`, add:

```swift
    @StateObject private var updater = UpdaterController()
```

and attach `.environmentObject(updater)` to both `MenuBarView()` and `SettingsView()`:

```swift
        MenuBarExtra {
            MenuBarView()
                .environmentObject(syncManager)
                .environmentObject(updater)
        } label: {
            Image(nsImage: syncManager.menuBarImage)
        }
```

```swift
        Settings {
            SettingsView()
                .environmentObject(syncManager)
                .environmentObject(updater)
        }
```

- [ ] **Step 4: Add the Sparkle keys to Info.plist**

Insert inside the top-level `<dict>`:

```xml
	<key>SUFeedURL</key>
	<string>https://github.com/dhdtech/GoogleDriveSync/releases/latest/download/appcast.xml</string>
	<key>SUPublicEDKey</key>
	<string>REPLACE_WITH_SPARKLE_PUBLIC_KEY</string>
	<key>SUEnableAutomaticChecks</key>
	<true/>
	<key>SUAllowsAutomaticUpdates</key>
	<true/>
	<key>SUScheduledCheckInterval</key>
	<integer>86400</integer>
```

Replace `REPLACE_WITH_SPARKLE_PUBLIC_KEY` with the public key printed in Step 1.

Verify:

```bash
grep -c "REPLACE_WITH_SPARKLE_PUBLIC_KEY" GoogleDriveSync/Info.plist
```

Expected: `0`.

- [ ] **Step 5: Replace the Settings update button**

In `GeneralSettingsView` (`SettingsView.swift`), add at the top:

```swift
    @EnvironmentObject var updater: UpdaterController
```

Replace the "Check for Updates" button action and the `checkForUpdates()` private method with:

```swift
                Button {
                    updater.checkForUpdates()
                } label: {
                    Text("Check for Updates")
                }
                .pointingHandCursor()
```

Delete the `isCheckingForUpdates`, `showingUpdateAlert`, `updateAlertTitle`, `updateAlertMessage`, `updateURL` state variables, the `.alert(...)` modifier, and the entire `private func checkForUpdates()` method.

Replace the automatic-update toggle with:

```swift
                Toggle(
                    "Automatically check for updates",
                    isOn: Binding(
                        get: { syncManager.settings.checkUpdatesAutomatically },
                        set: { newValue in
                            syncManager.settings.checkUpdatesAutomatically = newValue
                            syncManager.saveSettings()
                            updater.updater.automaticallyChecksForUpdates = newValue
                        }
                    )
                )
```

- [ ] **Step 6: Remove the old GitHub release checker from SyncManager**

Delete:

- `struct GitHubRelease` (`SyncManager.swift:17-25`)
- `performAutomaticUpdateCheck()` (`:921-932`)
- `sendUpdateNotification(version:)` (`:934-948`)
- `checkForUpdates()` (`:950-978`)
- `compareVersions(latest:current:)` (`:980-995`)
- The init block `if settings.checkUpdatesAutomatically { performAutomaticUpdateCheck() }` (`:162-164`)
- The `// MARK: - Updates` section header.

Keep `checkUpdatesAutomatically` in `AppSettings`; it now drives Sparkle.

- [ ] **Step 7: Add the Sparkle package to the Xcode project**

In `project.pbxproj`:

1. `PBXBuildFile`, after the last build file:
```
		4A123456001A /* Sparkle in Frameworks */ = {isa = PBXBuildFile; productRef = 4A12345B0001 /* Sparkle */; };
```

2. `PBXFrameworksBuildPhase` `files` list:
```
				4A123456001A /* Sparkle in Frameworks */,
```

3. Add `UpdaterController.swift` references and build file:
```
		4A1234560019 /* UpdaterController.swift in Sources */ = {isa = PBXBuildFile; fileRef = 4A1234550019 /* UpdaterController.swift */; };
```
```
		4A1234550019 /* UpdaterController.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = UpdaterController.swift; sourceTree = "<group>"; };
```
Add `4A1234550019 /* UpdaterController.swift */,` to the `Managers` group and `4A1234560019 /* UpdaterController.swift in Sources */,` to the Sources phase.

4. In `PBXProject`, after `mainGroup = ...;`, add:
```
			packageReferences = (
				4A12345A0001 /* XCRemoteSwiftPackageReference "Sparkle" */,
			);
```

5. Add these sections before `/* Begin XCBuildConfiguration section */`:
```
/* Begin XCRemoteSwiftPackageReference section */
		4A12345A0001 /* XCRemoteSwiftPackageReference "Sparkle" */ = {
			isa = XCRemoteSwiftPackageReference;
			repositoryURL = "https://github.com/sparkle-project/Sparkle";
			requirement = {
				kind = upToNextMajorVersion;
				minimumVersion = 2.10.1;
			};
		};
/* End XCRemoteSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
		4A12345B0001 /* Sparkle */ = {
			isa = XCSwiftPackageProductDependency;
			package = 4A12345A0001 /* XCRemoteSwiftPackageReference "Sparkle" */;
			productName = Sparkle;
		};
/* End XCSwiftPackageProductDependency section */
```

- [ ] **Step 8: Build in CI**

```bash
plutil -lint GoogleDriveSync.xcodeproj/project.pbxproj
plutil -lint GoogleDriveSync/Info.plist
git add GoogleDriveSync/Managers/UpdaterController.swift GoogleDriveSync/Managers/SyncManager.swift GoogleDriveSync/Views/SettingsView.swift GoogleDriveSync/GoogleDriveSyncApp.swift GoogleDriveSync/Info.plist GoogleDriveSync.xcodeproj/project.pbxproj
git commit -m "Replace the GitHub update checker with Sparkle automatic updates"
git push
gh run watch --branch sync-reliability-release
```

Expected: CI resolves the Sparkle package and builds. Note the first run is slower while SPM fetches Sparkle.

---

### Task 12: Version script, release workflow, and CI guard

**Files:**
- Create: `.github/scripts/version.sh`
- Create: `.github/workflows/release.yml`

- [ ] **Step 1: Create the version script**

`.github/scripts/version.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

LATEST_TAG=$(git tag --list 'v[0-9]*' | sort -V | tail -1)

if [ -n "$LATEST_TAG" ]; then
  BASE="${LATEST_TAG#v}"
else
  BASE=$(grep -m1 'MARKETING_VERSION = ' GoogleDriveSync.xcodeproj/project.pbxproj \
    | sed 's/.*= //; s/;//')
fi

MAJOR="${BASE%%.*}"
REST="${BASE#*.}"
MINOR="${REST%%.*}"
PATCH="${REST#*.}"

VERSION="$MAJOR.$MINOR.$((PATCH + 1))"
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
  VERSION="$MAJOR.$MINOR.$((PATCH + 2))"
fi

echo "$VERSION $(date +%s)"
```

- [ ] **Step 2: Make it executable and test the three cases**

```bash
chmod +x .github/scripts/version.sh

TMP=$(mktemp -d)
git init -q "$TMP"
git -C "$TMP" config user.email test@example.com
git -C "$TMP" config user.name Test
mkdir -p "$TMP/.github/scripts" "$TMP/GoogleDriveSync.xcodeproj"
cp .github/scripts/version.sh "$TMP/.github/scripts/"
grep -m1 'MARKETING_VERSION = ' GoogleDriveSync.xcodeproj/project.pbxproj > "$TMP/GoogleDriveSync.xcodeproj/project.pbxproj"
git -C "$TMP" add -A && git -C "$TMP" commit -qm init

echo "no tag: $(cd "$TMP" && .github/scripts/version.sh)"
git -C "$TMP" tag v1.2.1
echo "tag 1.2.1: $(cd "$TMP" && .github/scripts/version.sh)"
git -C "$TMP" tag v1.2.2
echo "tags 1.2.1+1.2.2: $(cd "$TMP" && .github/scripts/version.sh)"
rm -rf "$TMP"
```

Expected:
- no tag: `1.2.1 <epoch>`
- tag 1.2.1: `1.2.2 <epoch>`
- tags 1.2.1 + 1.2.2: `1.2.3 <epoch>`

- [ ] **Step 3: Create the release workflow**

`.github/workflows/release.yml`:

```yaml
name: Release

on:
  push:
    branches: [ main ]
  workflow_dispatch:
    inputs:
      dry_run:
        description: "Build and notarize without creating a release"
        type: boolean
        default: false

permissions:
  contents: write

concurrency:
  group: release-main
  cancel-in-progress: false

jobs:
  release:
    runs-on: macos-latest
    steps:
      - name: Checkout
        uses: actions/checkout@v4
        with:
          fetch-depth: 0

      - name: Verify Sparkle public key
        run: |
          if grep -q "REPLACE_WITH_SPARKLE_PUBLIC_KEY" GoogleDriveSync/Info.plist; then
            echo "SUPublicEDKey is still the placeholder"; exit 1
          fi

      - name: Run core tests
        run: swift test

      - name: Resolve version
        id: version
        run: |
          read -r VERSION BUILD_NUMBER < <(bash .github/scripts/version.sh)
          echo "VERSION=$VERSION" >> "$GITHUB_OUTPUT"
          echo "BUILD_NUMBER=$BUILD_NUMBER" >> "$GITHUB_OUTPUT"
          echo "Version $VERSION build $BUILD_NUMBER"

      - name: Import Developer ID certificate
        env:
          APPLE_CERTIFICATE_P12: ${{ secrets.APPLE_CERTIFICATE_P12 }}
          APPLE_CERTIFICATE_PASSWORD: ${{ secrets.APPLE_CERTIFICATE_PASSWORD }}
        run: |
          KEYCHAIN_PATH=$RUNNER_TEMP/build.keychain
          CERT_PATH=$RUNNER_TEMP/developer_id.p12
          echo "$APPLE_CERTIFICATE_P12" | base64 --decode -o "$CERT_PATH"
          security create-keychain -p "temp_keychain_password" "$KEYCHAIN_PATH"
          security set-keychain-settings -lut 21600 "$KEYCHAIN_PATH"
          security unlock-keychain -p "temp_keychain_password" "$KEYCHAIN_PATH"
          security import "$CERT_PATH" -k "$KEYCHAIN_PATH" \
            -P "$APPLE_CERTIFICATE_PASSWORD" \
            -T /usr/bin/codesign -T /usr/bin/productsign
          security set-key-partition-list -S apple-tool:,apple: \
            -s -k "temp_keychain_password" "$KEYCHAIN_PATH"
          security list-keychains -d user -s "$KEYCHAIN_PATH" login.keychain
          security find-identity -v -p codesigning "$KEYCHAIN_PATH"

      - name: Build app
        env:
          APPLE_TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}
          VERSION: ${{ steps.version.outputs.VERSION }}
          BUILD_NUMBER: ${{ steps.version.outputs.BUILD_NUMBER }}
        run: |
          xcodebuild -project GoogleDriveSync.xcodeproj -scheme GoogleDriveSync \
            -configuration Release -derivedDataPath build \
            ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
            MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
            CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
            DEVELOPMENT_TEAM="$APPLE_TEAM_ID" ENABLE_HARDENED_RUNTIME=YES \
            OTHER_CODE_SIGN_FLAGS="--timestamp" build

      - name: Bundle rclone and re-sign the app
        env:
          APPLE_TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}
        run: |
          set -euo pipefail
          APP=$(find build/Build/Products/Release -maxdepth 1 -name 'GoogleDriveSync.app' | head -1)
          test -n "$APP"
          mkdir -p "$RUNNER_TEMP/rclone"
          curl -sL -o "$RUNNER_TEMP/rclone/arm64.zip" \
            https://downloads.rclone.org/v1.75.0/rclone-v1.75.0-osx-arm64.zip
          curl -sL -o "$RUNNER_TEMP/rclone/amd64.zip" \
            https://downloads.rclone.org/v1.75.0/rclone-v1.75.0-osx-amd64.zip
          unzip -q "$RUNNER_TEMP/rclone/arm64.zip" -d "$RUNNER_TEMP/rclone/arm64"
          unzip -q "$RUNNER_TEMP/rclone/amd64.zip" -d "$RUNNER_TEMP/rclone/amd64"
          lipo -create \
            "$RUNNER_TEMP/rclone/arm64/rclone-v1.75.0-osx-arm64/rclone" \
            "$RUNNER_TEMP/rclone/amd64/rclone-v1.75.0-osx-amd64/rclone" \
            -output "$APP/Contents/Resources/rclone"
          chmod +x "$APP/Contents/Resources/rclone"
          codesign --force --options runtime --timestamp \
            --sign "Developer ID Application" "$APP/Contents/Resources/rclone"
          codesign --force --options runtime --timestamp \
            --entitlements GoogleDriveSync/GoogleDriveSync.entitlements \
            --sign "Developer ID Application" "$APP"
          codesign --verify --deep --strict --verbose=2 "$APP"
          spctl -a -vvv -t exec "$APP" || true

      - name: Create and sign DMG
        env:
          APPLE_TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}
          VERSION: ${{ steps.version.outputs.VERSION }}
        run: |
          set -euo pipefail
          APP=$(find build/Build/Products/Release -maxdepth 1 -name 'GoogleDriveSync.app' | head -1)
          mkdir -p dist/dmg
          cp -R "$APP" dist/dmg/
          ln -sf /Applications dist/dmg/Applications
          cp assets/dmg_background.png dist/dmg/background.png
          hdiutil create -volname "GoogleDriveSync" -srcfolder dist/dmg \
            -ov -format UDZO "dist/GoogleDriveSync-v$VERSION.dmg"
          codesign --force --timestamp --sign "Developer ID Application" \
            "dist/GoogleDriveSync-v$VERSION.dmg"

      - name: Notarize and staple
        env:
          APPLE_ID: ${{ secrets.APPLE_ID }}
          APPLE_APP_PASSWORD: ${{ secrets.APPLE_APP_PASSWORD }}
          APPLE_TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}
          VERSION: ${{ steps.version.outputs.VERSION }}
        run: |
          set -euo pipefail
          DMG="dist/GoogleDriveSync-v$VERSION.dmg"
          xcrun notarytool submit "$DMG" \
            --apple-id "$APPLE_ID" \
            --password "$APPLE_APP_PASSWORD" \
            --team-id "$APPLE_TEAM_ID" \
            --wait
          xcrun stapler staple "$DMG"
          xcrun stapler validate "$DMG"

      - name: Generate appcast
        env:
          SPARKLE_EDDSA_PRIVATE_KEY: ${{ secrets.SPARKLE_EDDSA_PRIVATE_KEY }}
          VERSION: ${{ steps.version.outputs.VERSION }}
        run: |
          set -euo pipefail
          curl -sL -o "$RUNNER_TEMP/Sparkle.tar.xz" \
            https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-2.10.1.tar.xz
          mkdir -p "$RUNNER_TEMP/sparkle"
          tar -xf "$RUNNER_TEMP/Sparkle.tar.xz" -C "$RUNNER_TEMP/sparkle"
          echo "$SPARKLE_EDDSA_PRIVATE_KEY" | base64 --decode -o "$RUNNER_TEMP/sparkle.key"
          mkdir -p dist/appcast
          cp "dist/GoogleDriveSync-v$VERSION.dmg" dist/appcast/
          "$RUNNER_TEMP/sparkle/bin/generate_appcast" \
            --ed-key-file "$RUNNER_TEMP/sparkle.key" \
            --download-url-prefix \
            "https://github.com/$GITHUB_REPOSITORY/releases/download/v$VERSION/" \
            -o dist/appcast/appcast.xml \
            dist/appcast
          grep -q "<item>" dist/appcast/appcast.xml

      - name: Create GitHub Release
        if: ${{ github.event_name != 'workflow_dispatch' || inputs.dry_run == false }}
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          VERSION: ${{ steps.version.outputs.VERSION }}
        run: |
          set -euo pipefail
          TAG="v$VERSION"
          if git ls-remote --tags origin "$TAG" | grep -q .; then
            echo "Tag $TAG already exists — skipping."
            exit 0
          fi
          cat > "$RUNNER_TEMP/notes.md" <<'NOTES'
          Signed and notarized macOS build. Universal (Apple Silicon + Intel).

          ### Install
          1. Download the DMG
          2. Drag GoogleDriveSync to Applications
          3. Launch — macOS verifies notarization automatically
          NOTES
          gh release create "$TAG" \
            "dist/GoogleDriveSync-v$VERSION.dmg" \
            "dist/appcast/appcast.xml" \
            --title "GoogleDriveSync $TAG" \
            --notes-file "$RUNNER_TEMP/notes.md" \
            --target main \
            --repo "$GITHUB_REPOSITORY"

      - name: Cleanup keychain
        if: always()
        run: security delete-keychain "$RUNNER_TEMP/build.keychain" || true
```

- [ ] **Step 4: Validate the workflow YAML**

Run: `ruby -e "require 'yaml'; YAML.load_file('.github/workflows/release.yml'); puts 'ok'"`
Expected: `ok`.

- [ ] **Step 5: Commit and push (CI, not release)**

```bash
git add .github/scripts/version.sh .github/workflows/release.yml
git commit -m "Add tag-derived release workflow with signing, notarization, and appcast"
git push
gh run watch --branch sync-reliability-release
```

Expected: the branch's CI run passes; the release workflow does not run because the push is not to `main`.

---

### Task 13: Provision the remaining secrets and dry-run the release

- [ ] **Step 1: Ask the user before writing secrets**

Confirm with the user that the five certificate/Apple secrets and the Sparkle secret may be written to `dhdtech/GoogleDriveSync`. Secrets are write-only; a mistake requires regenerating values.

- [ ] **Step 2: Export and store the Developer ID certificate**

```bash
REPO=dhdtech/GoogleDriveSync
P12_PASS=$(openssl rand -base64 24)
security export -k ~/Library/Keychains/login.keychain-db -t identities -f pkcs12 \
  -P "$P12_PASS" -o /tmp/developer_id.p12
base64 -i /tmp/developer_id.p12 | gh secret set APPLE_CERTIFICATE_P12 -R "$REPO"
printf '%s' "$P12_PASS" | gh secret set APPLE_CERTIFICATE_PASSWORD -R "$REPO"
printf '%s' "M8UU6956SQ" | gh secret set APPLE_TEAM_ID -R "$REPO"
printf '%s' "diogo.hudson@gmail.com" | gh secret set APPLE_ID -R "$REPO"
rm -f /tmp/developer_id.p12
```

Expected: Keychain may prompt once; approve it. No secret value is printed.

- [ ] **Step 3: Have the user set the app-specific password**

The user runs, in their own terminal (hidden prompt):

```bash
gh secret set APPLE_APP_PASSWORD -R dhdtech/GoogleDriveSync
```

- [ ] **Step 4: Verify all six secrets exist**

Run: `gh secret list -R dhdtech/GoogleDriveSync`
Expected: `APPLE_APP_PASSWORD`, `APPLE_CERTIFICATE_P12`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_ID`, `APPLE_TEAM_ID`, `SPARKLE_EDDSA_PRIVATE_KEY`.

- [ ] **Step 5: Dry-run the release on the branch**

```bash
gh workflow run release.yml --ref sync-reliability-release -f dry_run=true
gh run list --workflow release.yml --limit 1
gh run watch
```

Expected: the run builds, signs, notarizes, staples, and generates the appcast, then skips `Create GitHub Release`. Fix any signing or notarization failure before merging.

- [ ] **Step 6: Merge to main to trigger the first release**

Only after the user approves the merge:

```bash
git checkout main
git merge --no-ff sync-reliability-release -m "Merge sync reliability and release pipeline"
git push origin main
gh run list --workflow release.yml --limit 3
```

Expected: `v1.2.1` release with the DMG and `appcast.xml`.

---

### Task 14: Documentation

**Files:**
- Modify: `README.md`
- Modify: `CHANGELOG.md`

- [ ] **Step 1: Fix the release and update links**

In `README.md`, replace the installation release URL with this repository's releases page. Replace the "Auto Updates" bullet with "Self-updating: signed, notarized builds update themselves via Sparkle." Document the new intervals and Sync History in the features list.

- [ ] **Step 2: Add the CHANGELOG entry**

Prepend to `CHANGELOG.md`:

```markdown
## [1.2.1] - 2026-12-09

### Added
- **Sync History**: every run, every transferred/deleted file, and the exact rclone error per failed file, with All/Failed/Changes filters, Retry, Copy Error, and Open Log.
- **Faster syncs**: 10 parallel file transfers, 16 parallel checks, and a 32 MB Drive chunk size.
- **Automatic retries**: 3 retries after a failure (10 s, 30 s, 60 s), except for expired Google credentials.
- **Fast intervals**: every 30 seconds, every minute, and every 5 minutes.
- **Change check**: a dry-run preview of pending uploads/deletes with Apply Now.
- **Red menu bar icon** when a sync is failing or an account needs reconnecting.
- **Signed, notarized releases** with automatic version bumps on `main`, and Sparkle self-updates.

### Changed
- Replaced the GitHub release check with Sparkle automatic updates.
```

- [ ] **Step 3: Commit**

```bash
git add README.md CHANGELOG.md
git commit -m "Document sync history, fast intervals, and self-updating releases"
git push
```

---

### Task 15: Release verification (v1.2.1 → v1.2.2)

- [ ] **Step 1: Verify the v1.2.1 artifacts**

```bash
gh release view v1.2.1 -R dhdtech/GoogleDriveSync --json assets --jq '.assets[].name'
```

Expected: `GoogleDriveSync-v1.2.1.dmg` and `appcast.xml`.

```bash
curl -sL https://github.com/dhdtech/GoogleDriveSync/releases/latest/download/appcast.xml | head -20
```

Expected: an XML feed containing `sparkle:version` and `sparkle:edSignature`.

- [ ] **Step 2: Install v1.2.1 manually and verify Gatekeeper**

```bash
mkdir -p /tmp/gds-release && gh release download v1.2.1 \
  --pattern 'GoogleDriveSync-v1.2.1.dmg' --dir /tmp/gds-release \
  -R dhdtech/GoogleDriveSync
hdiutil attach /tmp/gds-release/GoogleDriveSync-v1.2.1.dmg
cp -R "/Volumes/GoogleDriveSync/GoogleDriveSync.app" /Applications/
codesign --verify --deep --strict --verbose=2 /Applications/GoogleDriveSync.app
spctl -a -vvv -t exec /Applications/GoogleDriveSync.app
xcrun stapler validate /tmp/gds-release/GoogleDriveSync-v1.2.1.dmg
hdiutil detach "/Volumes/GoogleDriveSync"
```

Expected: signature valid; Gatekeeper accepts; staple validates.

- [ ] **Step 3: Trigger v1.2.2**

Make a trivial documentation commit to `main` (for example a CHANGELOG line), push, wait for the release, then confirm the installed app offers and installs it:

```bash
gh release list -R dhdtech/GoogleDriveSync --limit 3
```

Expected: `v1.2.2` above `v1.2.1`; after relaunch, the installed app reports 1.2.2 in Settings → General.

- [ ] **Step 4: Measure the transfer tuning**

On the same folder the app syncs, run both variants from a terminal and record elapsed time in the PR description:

```bash
SRC=/path/to/a/real/local/folder
DST=gdrive:/path/that/matches

time rclone sync "$SRC" "$DST" --progress --stats-one-line \
  --transfers 4 --checkers 8
time rclone sync "$SRC" "$DST" --progress --stats-one-line \
  --transfers 10 --checkers 16
```

Expected: both complete. The second run may be faster; do not claim a multiplier unless the numbers show one. If the second run is not faster, record that too — the pacer may be the bottleneck.

- [ ] **Step 5: Final commit**

```bash
git status --short
```

Expected: clean. If anything is uncommitted, commit it with a message describing the change.

---

## Self-Review Notes

- Spec coverage: history (Tasks 1-2, 6, 8), logging (1, 5), speed (3, 5), retry/red icon (3, 6, 7), intervals (3), change check (1, 9), release/version (10, 12), Sparkle (11), secrets (11, 13), docs (14), verification (15).
- Type consistency: `Attempt.attemptNumber` is declared in Task 6 Step 2 and used by `record`; `BisyncMode` is defined once in `RcloneArguments.swift` and removed from `RcloneWrapper.swift` in Task 5; `SyncFileEvent` has no `id` because `Table` does not require one.
- Verification limits: tasks 1-3 run locally with `swift test`; app builds from Task 4 onward are verified by the CI workflow because this Mac lacks Xcode. Release verification is Task 15.
