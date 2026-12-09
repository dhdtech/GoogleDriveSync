import XCTest
@testable import DriveSyncCore

final class LargeFolderGuardTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LargeFolderGuardTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func writeFile(_ relativePath: String) throws {
        let url = directory.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try "x".write(to: url, atomically: true, encoding: .utf8)
    }

    func testMissingPathIsClean() {
        let missing = directory.appendingPathComponent("does-not-exist").path
        XCTAssertFalse(LargeFolderGuard.scan(path: missing).requiresApproval)
    }

    func testSmallFolderIsClean() throws {
        try writeFile("a.txt")
        try writeFile("b.txt")

        let scan = LargeFolderGuard.scan(path: directory.path, threshold: 10)

        XCTAssertFalse(scan.requiresApproval)
        XCTAssertEqual(scan.fileCount, 2)
    }

    func testThresholdTriggersApproval() throws {
        for index in 0..<10 {
            try writeFile("file\(index).txt")
        }

        let scan = LargeFolderGuard.scan(path: directory.path, threshold: 10)

        XCTAssertTrue(scan.exceededThreshold)
        XCTAssertTrue(scan.requiresApproval)
    }

    func testIgnoredDirectoryIsNotCounted() throws {
        try writeFile("a.txt")
        try writeFile("b.txt")
        for index in 0..<20 {
            try writeFile("node_modules/file\(index).txt")
        }

        let scan = LargeFolderGuard.scan(
            path: directory.path,
            ignoring: ["node_modules"],
            threshold: 10
        )

        XCTAssertFalse(scan.requiresApproval)
        XCTAssertEqual(scan.fileCount, 2)
    }

    func testHeavyDirectoryIsReported() throws {
        try writeFile("node_modules/a.txt")

        let scan = LargeFolderGuard.scan(path: directory.path, threshold: 100)

        XCTAssertEqual(scan.heavyDirectories, ["node_modules"])
        XCTAssertFalse(scan.requiresApproval)
    }
}
