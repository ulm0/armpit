import XCTest
@testable import Armpit

// Restored session (queue persisted, nothing loaded this launch): play/pause reloads the saved
// track. A double tap — or a remote "play" racing the tap — started a second load.
@MainActor final class ColdStartToggleTests: XCTestCase {
    func testDoubleTapStartsOneLoad() async throws {
        let m = AppModel.shared
        let saved = (m.queue, m.queueIndex, m.playing)
        defer { m.queue = saved.0; m.queueIndex = saved.1; m.playing = saved.2 }
        m.queue = [QTrack(id: "t1", title: "t1", artist: "", sec: 60, dur: "1:00", color: "#000000", coverArt: nil,
                          star: false, albumId: nil, artistId: nil, fmt: nil, bitRate: nil, sampleRate: nil, rgDb: nil)]
        m.queueIndex = 0; m.playing = false

        let p = Playback() // own instance: no tokens from the host app's session
        p.toggle(); p.toggle()
        XCTAssertEqual(p.loadToken, 1, "first tap marks its load in flight synchronously")
        XCTAssertEqual(p.playedToken, 0)

        // the load lands (here: no server → fails fast) — exactly one loadIndex ran
        for _ in 0..<200 where p.playedToken != p.loadToken { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(p.loadToken, 2)
        XCTAssertEqual(p.playedToken, p.loadToken, "tokens settle — later toggles are not blocked")
    }
}
