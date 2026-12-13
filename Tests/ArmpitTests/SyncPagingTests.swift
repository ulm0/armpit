import XCTest
@testable import Armpit

@MainActor final class SyncPagingTests: XCTestCase {
    private func albums(_ ids: Range<Int>) throws -> [AlbumDTO] {
        try ids.map { try JSONDecoder().decode(AlbumDTO.self, from: Data(#"{"id":"a\#($0)","name":"n"}"#.utf8)) }
    }

    func testPagesAdvanceByWhatTheServerReturned() async throws {
        // server caps pages at 200 although 500 were asked: a short page is NOT the end
        let lib = try albums(0..<450)
        var offsets: [Int] = []
        let out = try await DataStore.pageAll { off in offsets.append(off); return Array(lib[min(off, lib.count)..<min(off + 200, lib.count)]) }
        XCTAssertEqual(out.count, 450)
        XCTAssertEqual(offsets, [0, 200, 400, 450])
    }

    func testBeyondFiveThousandAlbumsNothingIsDropped() async throws {
        let lib = try albums(0..<6200)
        let out = try await DataStore.pageAll { off in Array(lib[min(off, lib.count)..<min(off + 500, lib.count)]) }
        XCTAssertEqual(out.count, 6200)
    }

    func testServerIgnoringOffsetDoesNotLoopForever() async throws {
        let page = try albums(0..<500)
        let out = try await DataStore.pageAll { _ in page }
        XCTAssertEqual(out.count, 500)
    }

    func testSyncedRecordKeepsThisDevicesOfflineMode() {
        var p = PersistedState()
        p.toggles = Toggles(scrobble: false, offline: true, gapless: true, replaygain: true)
        let merged = ICloud.keepingLocalOffline(p, false)
        XCTAssertEqual(merged.toggles?.offline, false)
        XCTAssertEqual(merged.toggles?.scrobble, false, "the other toggles still sync")
    }
}
