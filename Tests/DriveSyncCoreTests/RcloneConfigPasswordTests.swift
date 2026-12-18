import XCTest
import DriveSyncCore
@testable import DriveSyncUtilities

final class RcloneConfigPasswordTests: XCTestCase {
    func testEnvironmentSetsPassword() {
        let env = RcloneConfigPassword.environment(
            base: ["HOME": "/Users/tester"],
            password: "s3cret"
        )
        XCTAssertEqual(env["RCLONE_CONFIG_PASS"], "s3cret")
        XCTAssertEqual(env["HOME"], "/Users/tester")
    }

    func testEnvironmentLeavesUnsetWithoutPassword() {
        let base = ["HOME": "/Users/tester"]
        XCTAssertNil(RcloneConfigPassword.environment(base: base, password: nil)["RCLONE_CONFIG_PASS"])
        XCTAssertNil(RcloneConfigPassword.environment(base: base, password: "")["RCLONE_CONFIG_PASS"])
    }

    func testEnvironmentAppliesOverridesBeforePassword() {
        let env = RcloneConfigPassword.environment(
            base: ["RCLONE_CONFIG_PASS": "from-parent", "A": "1"],
            overrides: ["A": "2", "RCLONE_CONFIG_PASS": "from-override"],
            password: "from-keychain"
        )
        XCTAssertEqual(env["A"], "2")
        XCTAssertEqual(env["RCLONE_CONFIG_PASS"], "from-keychain")
    }

    func testRunInjectsPasswordIntoChildProcess() async throws {
        let runner = ProcessRunner(configPasswordProvider: { "test-config-password" })
        let result = try await runner.run(
            "/bin/sh",
            arguments: ["-c", "printf '%s' \"$RCLONE_CONFIG_PASS\""]
        )
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(result.stdout, "test-config-password")
    }

    func testRunWithProgressInjectsPasswordIntoChildProcess() async throws {
        let runner = ProcessRunner(configPasswordProvider: { "test-config-password" })
        let result = try await runner.runWithProgress(
            "/bin/sh",
            arguments: ["-c", "test \"$RCLONE_CONFIG_PASS\" = \"test-config-password\""]
        ) { _ in }
        XCTAssertTrue(result.isSuccess)
    }

    func testRunStreamingInjectsPasswordIntoChildProcess() async throws {
        let runner = ProcessRunner(configPasswordProvider: { "test-config-password" })
        let result = try await runner.runStreaming(
            "/bin/sh",
            arguments: ["-c", "printf '%s' \"$RCLONE_CONFIG_PASS\""]
        )
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(result.stdout, "test-config-password")
    }

    func testPasswordIsNotPassedInArguments() async throws {
        let runner = ProcessRunner(configPasswordProvider: { "test-config-password" })
        let result = try await runner.run(
            "/bin/sh",
            arguments: ["-c", "printf '%s' \"$*\""]
        )
        XCTAssertTrue(result.isSuccess)
        XCTAssertFalse(result.stdout.contains("test-config-password"))
    }
}
