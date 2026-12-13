import XCTest
@testable import Armpit

// The engine's entry bookkeeping, driven the way AudioStreaming's callbacks arrive: the outgoing
// entry's finish is dispatched first, then the next entry's start.
@MainActor final class GaplessDisarmTests: XCTestCase {
    private let cur = URL(fileURLWithPath: "/c/cur.flac"), nxt = URL(fileURLWithPath: "/c/next.flac"),
                other = URL(fileURLWithPath: "/c/other.flac")
    private func tag(_ u: URL, _ g: Int) -> URL { AudioEngine.tagged(u, g) }
    private func playing(_ u: URL, _ g: Int) -> EntryIds {
        var ids = EntryIds(); ids.play(tag(u, g)); _ = ids.started(tag(u, g).absoluteString); return ids
    }

    func testNormalGaplessTakeover() {
        var ids = playing(cur, 1)
        _ = ids.arm(tag(nxt, 2))
        XCTAssertEqual(ids.finished(tag(cur, 1).absoluteString), .missedCheck(current: tag(cur, 1), next: tag(nxt, 2)))
        XCTAssertEqual(ids.started(tag(nxt, 2).absoluteString), .takeover)
        XCTAssertEqual(ids.current, tag(nxt, 2)); XCTAssertNil(ids.next)
    }

    func testClearedNextThatGetsPromotedIsStopped() {
        // clearUpNext / sleep end-of-track / repeat-one: disarm after the library buffered it
        var ids = playing(cur, 1)
        _ = ids.arm(tag(nxt, 2))
        XCTAssertEqual(ids.arm(nil), tag(nxt, 2))
        XCTAssertEqual(ids.finished(tag(cur, 1).absoluteString), .naturalEnd) // Playback's onEnded decides
        XCTAssertEqual(ids.started(tag(nxt, 2).absoluteString), .stopGhost)
    }

    func testQueueEditThatKeepsTheNextSongAdoptsThePromotedCopy() {
        // queueEdited: setNext(nil) then re-arm the SAME song → no gap, no restart
        var ids = playing(cur, 1)
        _ = ids.arm(tag(nxt, 2)); _ = ids.arm(nil); _ = ids.arm(tag(nxt, 3))
        XCTAssertEqual(ids.finished(tag(cur, 1).absoluteString), .missedCheck(current: tag(cur, 1), next: tag(nxt, 3)))
        XCTAssertEqual(ids.started(tag(nxt, 2).absoluteString), .adopt(duplicate: tag(nxt, 3)))
        XCTAssertEqual(ids.current, tag(nxt, 2)); XCTAssertNil(ids.next) // the deferred missed-check sees a takeover
    }

    func testQueueEditThatChangesTheNextSongStopsTheGhost() {
        var ids = playing(cur, 1)
        _ = ids.arm(tag(nxt, 2)); _ = ids.arm(nil); _ = ids.arm(tag(other, 3))
        XCTAssertEqual(ids.started(tag(nxt, 2).absoluteString), .stopGhost)
        XCTAssertEqual(ids.next, tag(other, 3)) // the missed-takeover path then plays the new next
    }

    func testStaleGhostStartAfterANewPlayIsLeftAlone() {
        var ids = playing(cur, 1)
        _ = ids.arm(tag(nxt, 2)); _ = ids.arm(nil)
        ids.play(tag(other, 3)) // user tapped another song before the ghost's start hop ran
        XCTAssertEqual(ids.started(tag(nxt, 2).absoluteString), .unknown)
        XCTAssertEqual(ids.started(tag(other, 3).absoluteString), .current)
    }

    // engine-entry-id: replaying the SAME song must not let the replaced entry's finish advance
    func testReplacedEntryOfTheSameSongIsStale() {
        var ids = playing(cur, 1)
        ids.play(tag(cur, 2)) // tap the playing row / prev on track 1 / repeat-all on one track
        XCTAssertEqual(ids.finished(tag(cur, 1).absoluteString), .stale)
        XCTAssertEqual(ids.started(tag(cur, 2).absoluteString), .current)
        XCTAssertEqual(ids.finished(tag(cur, 2).absoluteString), .naturalEnd)
    }
}
