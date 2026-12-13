import XCTest
@testable import Armpit

@MainActor final class StorageTests: XCTestCase {
    func testOldQueueRecordWithoutNewerFieldsStillDecodes() throws {
        // a pre-rating/artists/explicit build wrote only these keys
        let old = ##"{"id":"s1","title":"Luz","artist":"RUBIO","sec":200,"dur":"3:20","color":"#000000","star":false}"##
        let t = try JSONDecoder().decode(QTrack.self, from: Data(old.utf8))
        XCTAssertEqual(t.id, "s1"); XCTAssertEqual(t.rating, 0); XCTAssertEqual(t.artists.count, 0); XCTAssertFalse(t.explicit)
    }

    func testOneBadDownloadRecordDoesNotWipeTheIndex() throws {
        let json = #"{"offline":{"good":{"id":"good","path":"/x/good.flac","title":"G"},"bad":{"title":"no id or path"}},"queue":[{"id":"q1"},{"nope":1}]}"#
        let p = try JSONDecoder().decode(PersistedState.self, from: Data(json.utf8))
        XCTAssertEqual(p.offline?.keys.sorted(), ["good"])
        XCTAssertEqual(p.queue?.map(\.id), ["q1"])
    }

    func testEvictionRemovesOldestUntilUnderCapAndReportsWhat() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("evict-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (i, name) in ["a", "b", "c"].enumerated() {
            let f = dir.appendingPathComponent("\(name).img")
            try Data(count: 100).write(to: f)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1000 + i))], ofItemAtPath: f.path)
        }
        XCTAssertEqual(dirBytes(dir), 300)
        let r = fifoEvict(dir, cap: 150)
        XCTAssertEqual(r.removed, ["a", "b"]); XCTAssertEqual(r.total, 100)
    }

    func testCacheDirMovesOutOfDocumentsOnce() throws {
        let sub = "armpit-test-\(UUID().uuidString)"
        let old = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(sub)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data([1]).write(to: old.appendingPathComponent("x.img"))
        let new = cachesDir(sub)
        defer { try? FileManager.default.removeItem(at: new); try? FileManager.default.removeItem(at: old) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.appendingPathComponent("x.img").path))
        XCTAssertTrue(new.path.contains("/Library/Caches/"))
    }
}

// Downloads are excluded from backup: a restored device brings the index back without the files.
@MainActor final class RestoredDownloadsTests: XCTestCase {
    func testRecordsWithoutTheirFileArePrunedAtLaunch() async {
        let m = AppModel.shared
        let saved = m.offline
        defer { m.offline = saved }
        let ghost = "restored-\(UUID().uuidString)"
        m.offline[ghost] = OfflineItem(id: ghost, title: "t", artist: "a", sec: 1, coverArt: nil, color: "#000000",
                                       path: "/old/container/offline/\(ghost).flac", size: 1, fmt: "flac",
                                       bitRate: nil, sampleRate: nil, rgDb: nil, serverId: nil)
        XCTAssertNil(Downloads.offlinePath(ghost), "no file: stream instead of failing")
        await Downloads.hydrate().value // the scan runs off main; the prune lands when it's done
        XCTAssertNil(m.offline[ghost], "no file: not 'downloaded' anymore — and downloadTrack fetches it again")
    }
}

// A cache cleared while an eviction scan runs must not get the old scan's total written back.
@MainActor final class CacheBudgetTests: XCTestCase {
    func testClearDuringEvictionKeepsTheClearedTotal() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("budget-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let b = CacheBudget(dir, cap: 50)
        let f = dir.appendingPathComponent("a.img"); try Data(count: 100).write(to: f)
        var removed: [String] = []
        b.added(f) { removed.append($0) } // over cap: eviction starts
        b.cleared()                         // server switch wipes the cache meanwhile
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(b.bytes, 0)
        XCTAssertTrue(removed.isEmpty)
    }
}
