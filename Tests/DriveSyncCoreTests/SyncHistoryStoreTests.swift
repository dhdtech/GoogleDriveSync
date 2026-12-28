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
        let store = SyncHistoryStore(baseDirectory: directory, configuration: configuration, now: { self.fixedNow })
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

    func testFailedRunWithNoEventsRetainsLog() async throws {
        let store = SyncHistoryStore(baseDirectory: directory, now: { self.fixedNow })
        let run = summary(date: fixedNow, outcome: .failed)
        let logText = "{\"level\":\"critical\",\"msg\":\"Bisync critical error\"}"
        try await store.record(run, events: [], rawLogText: logText)

        let detailsURL = directory.appendingPathComponent("History/details/\(run.id.uuidString).json")
        let logURL = directory.appendingPathComponent("Logs/\(run.id.uuidString).log")
        XCTAssertFalse(FileManager.default.fileExists(atPath: detailsURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: logURL.path))
        XCTAssertEqual(try String(contentsOf: logURL, encoding: .utf8), logText)
    }
}
