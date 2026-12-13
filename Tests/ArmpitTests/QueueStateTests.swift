import XCTest
@testable import Armpit

// Constitution IV: runnable checks for the non-trivial state logic (pure parts, no audio).
final class QueueStateTests: XCTestCase {
    // hermetic: AppModel() hydrates from Persistence and touch() debounce-saves back — point that
    // at a scratch suite so tests neither read nor clobber the host app's real UserDefaults
    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            let name = "armpit-tests"
            let suite = UserDefaults(suiteName: name)!
            suite.removePersistentDomain(forName: name)
            Persistence.defaults = suite
            // saveCreateList syncs to the server through the GLOBAL client and AppModel.shared's
            // server (Navidrome) — on a signed-in simulator every run created a real playlist.
            // Not restored: the sync Task runs after tearDown and would pick the real client back up.
            activeClient = nil
            AppModel.shared.server = nil
        }
    }

    // radio/episodes override now-playing: star/rating/menu/lyrics must not reach the hidden queue track
    @MainActor func testNpTrackIsNilUnderOverride() {
        let m = AppModel()
        m.queue = [QTrack(id: "a", title: "A", artist: "", sec: 1, dur: "", color: "", coverArt: nil, star: false,
                          albumId: nil, artistId: nil, fmt: nil, bitRate: nil, sampleRate: nil, rgDb: nil)]
        m.queueIndex = 0
        XCTAssertEqual(m.npTrack?.id, "a")
        m.npOverride = NPOverride(title: "Radio", artist: "")
        XCTAssertNil(m.npTrack)
    }

    // Esc on desktop closes the sheet that is SHOWING (SheetsView's precedence), one per press
    @MainActor func testCloseTopSheetFollowsSheetsViewOrder() {
        let m = AppModel()
        XCTAssertFalse(m.closeTopSheet())
        m.showTrackMenu = true; m.showSignal = true
        XCTAssertTrue(m.closeTopSheet()); XCTAssertFalse(m.showSignal); XCTAssertTrue(m.showTrackMenu)
        XCTAssertTrue(m.closeTopSheet()); XCTAssertFalse(m.showTrackMenu)
        XCTAssertFalse(m.closeTopSheet())
        // add-songs closes through stopAddSongs: the target playlist must not linger
        m.startAddSongs("p1", "List")
        XCTAssertTrue(m.closeTopSheet()); XCTAssertFalse(m.showAddSongs); XCTAssertNil(m.addingToPlaylist)
    }

    @MainActor func testRepeatCycles() {
        let m = AppModel()
        XCTAssertEqual(m.repeatMode, .off)
        m.cycleRepeat(); XCTAssertEqual(m.repeatMode, .all)
        m.cycleRepeat(); XCTAssertEqual(m.repeatMode, .one)
        m.cycleRepeat(); XCTAssertEqual(m.repeatMode, .off)
    }

    @MainActor func testRatingToggles() {
        let m = AppModel()
        m.setRating(4); XCTAssertEqual(m.rating, 4)
        m.setRating(4); XCTAssertEqual(m.rating, 0) // tapping same clears
        m.setRating(2); XCTAssertEqual(m.rating, 2)
    }

    @MainActor func testSleepValueSemantics() {
        let m = AppModel()
        m.setSleep(15); XCTAssertEqual(m.sleepMin, 15)
        m.setSleep(-1); XCTAssertEqual(m.sleepMin, -1) // end-of-track sentinel
        m.setSleep(0); XCTAssertEqual(m.sleepMin, 0)
    }

    @MainActor func testStreamFmtForcesRate() {
        let m = AppModel()
        m.setStreamFmt(\.cellular, .original)
        XCTAssertEqual(m.stream.cellular.rate, "nolimit")
        m.setStreamFmt(\.cellular, .mp3)
        XCTAssertEqual(m.stream.cellular.rate, "320") // leaving original bumps nolimit→320
    }

    @MainActor func testSaveSmartListMaterializesRule() {
        let m = AppModel()
        m.openCreateList()
        m.newListType = "smart"; m.newSmartRule = "favorites"
        m.saveCreateList()
        guard case .smart(let s)? = m.createdLists.first else { return XCTFail("no smart list") }
        XCTAssertEqual(s.kind, .starred)
        XCTAssertEqual(s.rule, "favorites only")
    }

    @MainActor func testFmt() {
        XCTAssertEqual(fmt(0), "0:00")
        XCTAssertEqual(fmt(65), "1:05")
        XCTAssertEqual(fmt(600), "10:00")
    }
}
