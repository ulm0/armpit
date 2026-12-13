import XCTest
@testable import Armpit

// transferUserInfo delivers whenever the phone is reachable again — a queued play/pause must
// expire like every other command, or it plays/pauses with no one touching anything.
final class WatchFreshnessTests: XCTestCase {
    func testOnlyRecentCommandsApply() {
        XCTAssertTrue(WatchBridge.isFresh(1000, now: 1005))
        XCTAssertFalse(WatchBridge.isFresh(1000, now: 1000 + 3600))
        XCTAssertFalse(WatchBridge.isFresh(nil, now: 1000)) // no stamp: can't tell its age
    }
}
