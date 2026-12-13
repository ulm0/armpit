import XCTest
@testable import Armpit

// CarPlay's Up Next is a snapshot: autoplay appends / Up Next edits shift the live queue under it.
@MainActor final class JumpToTests: XCTestCase {
    private func q(_ ids: String...) -> [QTrack] {
        ids.map { QTrack(id: $0, title: $0, artist: "", sec: 1, dur: "0:01", color: "#000000", coverArt: nil, star: false,
                         albumId: nil, artistId: nil, fmt: nil, bitRate: nil, sampleRate: nil, rgDb: nil) }
    }

    func testIndexStillHoldsTheSong() {
        XCTAssertEqual(Playback.resolveJump(2, id: "c", in: q("a", "b", "c")), 2)
    }
    func testShiftedQueueFollowsTheSong() {
        // "b" removed after the snapshot: index 2 now holds "d"
        XCTAssertEqual(Playback.resolveJump(2, id: "c", in: q("a", "c", "d")), 1)
    }
    func testDuplicatePicksTheCopyNearestTheSnapshotIndex() {
        XCTAssertEqual(Playback.resolveJump(4, id: "x", in: q("x", "a", "b", "c", "d", "x")), 5)
    }
    func testGoneSongOrStaleIndexDoesNothing() {
        XCTAssertNil(Playback.resolveJump(1, id: "z", in: q("a", "b")))
        XCTAssertNil(Playback.resolveJump(5, id: nil, in: q("a", "b")))
        XCTAssertEqual(Playback.resolveJump(1, id: nil, in: q("a", "b")), 1)
    }
}
