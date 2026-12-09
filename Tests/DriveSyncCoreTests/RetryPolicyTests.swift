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
