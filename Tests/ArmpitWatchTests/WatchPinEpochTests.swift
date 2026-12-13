import XCTest
@testable import Armpit

// The phone bumps a server's pin epoch when the user successfully re-saves it; the Watch resets that
// server's pins once per CHANGE — never on first sight (watch update/reset), a re-push, or nil.
@MainActor final class WatchPinEpochTests: XCTestCase {
    private var store: UserDefaults!
    override func setUp() { super.setUp(); store = UserDefaults(suiteName: "watch-pin-epoch")!; store.removePersistentDomain(forName: "watch-pin-epoch") }

    func testFirstSightOnlyRecords() {
        XCTAssertFalse(WatchCreds.epochMoved(7, serverId: "a", store: store), "watch updated/reset: no re-pin window")
        XCTAssertFalse(WatchCreds.epochMoved(7, serverId: "a", store: store), "same epoch re-pushed every state tick")
        XCTAssertTrue(WatchCreds.epochMoved(8, serverId: "a", store: store), "user re-saved the server on the phone")
    }
    func testNilNeverAndLowerCounts() {
        XCTAssertFalse(WatchCreds.epochMoved(nil, serverId: "a", store: store))
        _ = WatchCreds.epochMoved(5, serverId: "a", store: store)
        XCTAssertTrue(WatchCreds.epochMoved(1, serverId: "a", store: store), "phone reinstalled: counter restarted = a re-save")
    }
    func testEpochsArePerServer() {
        _ = WatchCreds.epochMoved(3, serverId: "a", store: store)
        XCTAssertFalse(WatchCreds.epochMoved(9, serverId: "b", store: store), "another server's first sight")
        XCTAssertFalse(WatchCreds.epochMoved(3, serverId: "a", store: store), "switching back is not a re-accept")
    }
}
