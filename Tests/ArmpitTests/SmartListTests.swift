import XCTest
@testable import Armpit

// A smart list's result is mirrored into the server playlist (replacePlaylist). A swallowed
// album-fetch failure used to shrink it — and with it, the server's copy.
@MainActor final class SmartListTests: XCTestCase {

    func testAlbumSongsKeepAlbumOrderWhenFetchedInParallel() async throws {
        let out = try await DataStore.albumSongs(["a", "b", "c"]) { id in
            if id == "a" { try await Task.sleep(nanoseconds: 30_000_000) } // finishes last
            return try await MainActor.run { [try JSONDecoder().decode(SongDTO.self, from: Data(#"{"id":"\#(id)1","title":"t"}"#.utf8))] }
        }
        XCTAssertEqual(out.map(\.id), ["a1", "b1", "c1"])
    }

    func testOneFailedAlbumFailsTheWholeList() async {
        do {
            _ = try await DataStore.albumSongs(["a", "b"]) { id in
                if id == "b" { throw URLError(.timedOut) }
                return []
            }
            XCTFail("a partial list must not come back as a result")
        } catch {}
    }

    func testRulesNoSubsonicQueryCanEvaluateAreNativeOnly() {
        XCTAssertEqual(Set(SMART_RULES.filter(\.nativeOnly).map(\.id)), ["top-rated", "never-played"])
    }
}
