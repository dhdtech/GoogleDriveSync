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
