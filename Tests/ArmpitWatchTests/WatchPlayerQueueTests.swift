import XCTest
@testable import Armpit

// WatchPlayer: which item ends may advance the queue, and where the queue goes on an end.
@MainActor final class WatchPlayerQueueTests: XCTestCase {
    func testOnlyOwnedItemsClaimOnce() {
        var owned = OwnedItems()
        let a = NSObject(), b = NSObject(), stranger = NSObject()
        owned.add(a); owned.add(b)
        XCTAssertFalse(owned.claim(stranger)) // the replaced song's late end
        XCTAssertTrue(owned.claim(a))
        XCTAssertFalse(owned.claim(a))        // one end per item
        owned.reset()                         // a new start: the old preload is no longer ours
        XCTAssertFalse(owned.claim(b))
    }

    func testPreloadNextOrWrap() {
        XCTAssertEqual(WatchPlayer.preloadIndex(after: 0, count: 3, repeat: .off), 1)
        XCTAssertNil(WatchPlayer.preloadIndex(after: 2, count: 3, repeat: .off))
        XCTAssertEqual(WatchPlayer.preloadIndex(after: 2, count: 3, repeat: .all), 0) // repeat-all arming
        XCTAssertNil(WatchPlayer.preloadIndex(after: 0, count: 1, repeat: .all))      // lone track replays instead
        XCTAssertNil(WatchPlayer.preloadIndex(after: 0, count: 3, repeat: .one))      // never past the current
        XCTAssertNil(WatchPlayer.preloadIndex(after: 0, count: 0, repeat: .all))
        XCTAssertNil(WatchPlayer.preloadIndex(after: 5, count: 3, repeat: .all))      // stale index: no wrap
    }

    func testIndexAfterEnd() {
        XCTAssertEqual(WatchPlayer.indexAfterEnd(1, count: 3, repeat: .one), 1)
        XCTAssertEqual(WatchPlayer.indexAfterEnd(1, count: 3, repeat: .off), 2)
        XCTAssertNil(WatchPlayer.indexAfterEnd(2, count: 3, repeat: .off))     // exhausted: autoplay / end
        XCTAssertEqual(WatchPlayer.indexAfterEnd(2, count: 3, repeat: .all), 0)
        XCTAssertEqual(WatchPlayer.indexAfterEnd(0, count: 1, repeat: .all), 0) // lone track loops
        XCTAssertNil(WatchPlayer.indexAfterEnd(0, count: 0, repeat: .all))
    }
}
