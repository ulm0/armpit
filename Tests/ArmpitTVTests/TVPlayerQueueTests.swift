import XCTest
@testable import Armpit

// TVPlayer's gapless queue arithmetic (armNext / advanced) and TVCloudSync's dirty-field diff.
@MainActor final class TVPlayerQueueTests: XCTestCase {
    func testArmIndexNextTrack() {
        XCTAssertEqual(TVPlayer.armIndex(after: 0, count: 3, repeat: .off), 1)
        XCTAssertEqual(TVPlayer.armIndex(after: 1, count: 3, repeat: .all), 2)
    }

    func testArmIndexLastTrack() {
        XCTAssertNil(TVPlayer.armIndex(after: 2, count: 3, repeat: .off))      // queue ends (autoplay decides)
        XCTAssertEqual(TVPlayer.armIndex(after: 2, count: 3, repeat: .all), 0) // repeat all wraps gaplessly
        XCTAssertNil(TVPlayer.armIndex(after: 0, count: 1, repeat: .all))      // lone track: replays, never arms itself
        XCTAssertNil(TVPlayer.armIndex(after: 0, count: 0, repeat: .all))
    }

    func testTakeoverAdvancesOrWraps() {
        XCTAssertEqual(TVPlayer.indexAfterTakeover(0, count: 3), 1)
        XCTAssertEqual(TVPlayer.indexAfterTakeover(2, count: 3), 0) // the armed queue[0] took over
    }
}

@MainActor final class TVCloudSyncDiffTests: XCTestCase {
    private let cur: [[String]: Any] = [["theme"]: "dark", ["autoplay"]: true,
                                        ["sections", "radio"]: false, ["playlistSort", "p1"]: "title"]

    func testOnlyChangedFieldsAreWritten() {
        var synced = cur
        synced[["theme"]] = "light"
        let changed = TVCloudSync.changedFields(cur, since: synced, full: false)
        XCTAssertEqual(Set(changed.keys), [["theme"]])
    }

    func testFieldMissingFromSnapshotCountsAsChanged() {
        var synced = cur
        synced[["playlistSort", "p1"]] = nil
        XCTAssertEqual(Set(TVCloudSync.changedFields(cur, since: synced, full: false).keys), [["playlistSort", "p1"]])
    }

    func testInSyncWritesNothingUnlessFull() {
        XCTAssertTrue(TVCloudSync.changedFields(cur, since: cur, full: false).isEmpty)
        XCTAssertEqual(TVCloudSync.changedFields(cur, since: cur, full: true).count, cur.count)
    }

    // the snapshot survives a relaunch through UserDefaults' flat plist form
    func testSnapshotRoundTripsThroughPlist() {
        let flat = TVCloudSync.encodeSnapshot(cur)
        XCTAssertTrue(PropertyListSerialization.propertyList(flat, isValidFor: .binary))
        let back = TVCloudSync.decodeSnapshot(flat)
        XCTAssertTrue(TVCloudSync.changedFields(cur, since: back, full: false).isEmpty)
        XCTAssertEqual(back[["sections", "radio"]] as? Bool, false)
    }
}

// TV app and Top Shelf run in separate processes: pins live in the shared app group when the build
// is entitled to it — and must still PIN (store and reject) when it isn't.
@MainActor final class TVPinStoreTests: XCTestCase {
    func testPinsPersistAndRejectAnotherCert() {
        let host = "pin-\(UUID().uuidString.lowercased()).lan" // pin keys are lowercased
        defer { NetDelegate.resetPins(["https://\(host)"]) }
        XCTAssertTrue(NetDelegate.pinAccepts("aa", host: host, port: 443))
        XCTAssertFalse(NetDelegate.pinAccepts("bb", host: host, port: 443), "a dropped write would accept any cert")
        let group = UserDefaults(suiteName: "group.com.ulm0.armpit.tv")!
        if group.bool(forKey: "armpit-pin-probe") { XCTAssertEqual(group.string(forKey: "armpit-pin:\(host):443"), "aa") }
    }
}
