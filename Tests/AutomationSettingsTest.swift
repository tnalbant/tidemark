import XCTest
@testable import Latest

final class AutomationSettingsTest: XCTestCase {
	func testDueCheckRespectsIntervalAndDisabledSetting() {
		let now = Date(timeIntervalSince1970: 100_000)
		let hour: TimeInterval = 3600
		XCTAssertTrue(AutomationSettings.isCheckDue(enabled: true, lastCheck: nil, interval: hour, now: now))
		XCTAssertFalse(AutomationSettings.isCheckDue(enabled: false, lastCheck: nil, interval: hour, now: now))
		XCTAssertFalse(AutomationSettings.isCheckDue(enabled: true, lastCheck: now.addingTimeInterval(-3599), interval: hour, now: now))
		XCTAssertTrue(AutomationSettings.isCheckDue(enabled: true, lastCheck: now.addingTimeInterval(-3600), interval: hour, now: now))
		XCTAssertFalse(AutomationSettings.isCheckDue(enabled: true, lastCheck: now.addingTimeInterval(10), interval: hour, now: now))
	}
}
