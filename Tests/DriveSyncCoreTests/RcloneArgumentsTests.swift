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
        XCTAssertTrue(args.contains("--resync"))
        XCTAssertTrue(args.containsPair("--resync-mode", "newer"))
    }

    func testBisyncResyncIncludesResyncFlags() {
        let args = RcloneArguments.build(
            operation: .bisync(mode: .resync, dryRun: false),
            source: "/local",
            destination: "gdrive:backup",
            ignoredPatterns: [],
            logFile: nil,
            supportsJSONLog: false,
            isDrive: false
        )

        XCTAssertTrue(args.contains("--resync"))
        XCTAssertTrue(args.containsPair("--resync-mode", "newer"))
    }

    func testBisyncNormalHasNoResyncFlags() {
        let args = RcloneArguments.build(
            operation: .bisync(mode: .normal, dryRun: true),
            source: "/local",
            destination: "gdrive:backup",
            ignoredPatterns: [],
            logFile: nil,
            supportsJSONLog: false,
            isDrive: false
        )

        XCTAssertFalse(args.contains("--resync"))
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

    func testBandwidthAndDeleteLimits() {
        let args = RcloneArguments.build(
            operation: .sync(dryRun: false),
            source: "/local",
            destination: "gdrive:backup",
            ignoredPatterns: [],
            logFile: nil,
            supportsJSONLog: false,
            isDrive: false,
            bandwidthLimit: "10M",
            maxDeletes: 100
        )

        XCTAssertTrue(args.containsPair("--bwlimit", "10M"))
        XCTAssertTrue(args.containsPair("--max-delete", "100"))
    }

    func testNoLimitsByDefault() {
        let args = RcloneArguments.build(
            operation: .sync(dryRun: false),
            source: "/local",
            destination: "gdrive:backup",
            ignoredPatterns: [],
            logFile: nil,
            supportsJSONLog: false,
            isDrive: false
        )

        XCTAssertFalse(args.contains("--bwlimit"))
        XCTAssertFalse(args.contains("--max-delete"))
    }

    func testDryRunOmitsMaxDeletes() {
        let args = RcloneArguments.build(
            operation: .sync(dryRun: true),
            source: "/local",
            destination: "gdrive:backup",
            ignoredPatterns: [],
            logFile: nil,
            supportsJSONLog: false,
            isDrive: false,
            maxDeletes: 100
        )

        XCTAssertFalse(args.contains("--max-delete"))
    }
}

private extension Array where Element == String {
    func containsPair(_ flag: String, _ value: String?) -> Bool {
        guard let value else { return contains(flag) }
        for index in indices where self[index] == flag {
            if index + 1 < count && self[index + 1] == value {
                return true
            }
        }
        return false
    }
}
