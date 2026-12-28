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
    private let criticalLine = #"{"time":"2026-12-09T10:11:39.000000-03:00","level":"critical","msg":"Bisync critical error: cannot find bisync state data","source":"cmd/bisync/bisync.go:1"}"#
    private let abortedLine = #"{"time":"2026-12-09T10:11:39.100000-03:00","level":"error","msg":"Bisync aborted. Must run --resync to recover.","source":"cmd/bisync/bisync.go:1"}"#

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

    func testCriticalErrorWithoutObjectSetsSummary() {
        let parsed = RcloneLogParser.parse(criticalLine + "\n" + abortedLine)
        XCTAssertEqual(
            parsed.errorSummary,
            "Bisync critical error: cannot find bisync state data"
        )
        XCTAssertTrue(parsed.events.isEmpty)
    }

    func testErrorWithoutObjectSetsSummary() {
        let parsed = RcloneLogParser.parse(abortedLine)
        XCTAssertEqual(
            parsed.errorSummary,
            "Bisync aborted. Must run --resync to recover."
        )
        XCTAssertTrue(parsed.events.isEmpty)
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
