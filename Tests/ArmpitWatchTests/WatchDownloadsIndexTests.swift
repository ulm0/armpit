import XCTest
@testable import Armpit

// The download library's index repair, run on a scratch directory (never the app's offline dir).
@MainActor final class WatchDownloadsIndexTests: XCTestCase {
    private var dir: URL!
    private let fm = FileManager.default

    override func setUp() {
        super.setUp()
        dir = fm.temporaryDirectory.appendingPathComponent("dl-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: dir); super.tearDown() }

    private func touch(_ name: String) { fm.createFile(atPath: dir.appendingPathComponent(name).path, contents: Data("x".utf8)) }
    private func exists(_ name: String) -> Bool { fm.fileExists(atPath: dir.appendingPathComponent(name).path) }

    func testMissingIndexIsEmptyAndReadable() {
        let r = WatchDownloads.loadIndex(dir: dir)
        XCTAssertTrue(r.index.isEmpty); XCTAssertFalse(r.unreadable)
    }

    // an index that won't decode keeps every file (as a bare entry) and is backed up once
    func testUnreadableIndexKeepsFilesAndBacksUp() throws {
        try Data("not json".utf8).write(to: dir.appendingPathComponent("index.json"))
        touch("a.mp3"); touch("b.mp3")
        let r = WatchDownloads.loadIndex(dir: dir)
        XCTAssertTrue(r.unreadable)
        XCTAssertTrue(exists("index.unreadable.json"))
        let fixed = WatchDownloads.reconcileFiles(dir: dir, index: r.index, unreadable: r.unreadable)
        XCTAssertEqual(Set(fixed.map(\.id)), ["a", "b"])
        XCTAssertTrue(exists("a.mp3") && exists("b.mp3"))
    }

    func testOlderBackupIsNeverOverwritten() throws {
        try Data("original".utf8).write(to: dir.appendingPathComponent("index.unreadable.json"))
        try Data("garbage".utf8).write(to: dir.appendingPathComponent("index.json"))
        _ = WatchDownloads.loadIndex(dir: dir)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("index.unreadable.json"), encoding: .utf8), "original")
    }

    // next readable launch: bare entries get their metadata back, then the backup goes
    func testBackupRestoresBareEntries() throws {
        let full = WatchTrack(id: "a", title: "Song A", artist: "Artist", sec: 200)
        try JSONEncoder().encode([full]).write(to: dir.appendingPathComponent("index.unreadable.json"))
        WatchDownloads.writeIndex([WatchTrack(id: "a", title: "a"), WatchTrack(id: "b", title: "Kept")], dir: dir)
        let r = WatchDownloads.loadIndex(dir: dir)
        XCTAssertFalse(r.unreadable)
        XCTAssertEqual(r.index.first { $0.id == "a" }?.title, "Song A")
        XCTAssertEqual(r.index.first { $0.id == "b" }?.title, "Kept")
        XCTAssertFalse(exists("index.unreadable.json"))
        // persisted before the backup was dropped
        let disk = try JSONDecoder().decode([WatchTrack].self, from: Data(contentsOf: dir.appendingPathComponent("index.json")))
        XCTAssertEqual(disk.first { $0.id == "a" }?.artist, "Artist")
    }

    func testUndecodableBackupIsDropped() throws {
        try Data("junk".utf8).write(to: dir.appendingPathComponent("index.unreadable.json"))
        WatchDownloads.writeIndex([], dir: dir)
        _ = WatchDownloads.loadIndex(dir: dir)
        XCTAssertFalse(exists("index.unreadable.json"))
    }

    // a file saved under its raw id (pre-fsSafe) belongs to its entry: renamed, never deleted
    func testLegacyRawNameIsRenamed() {
        let id = "a b"
        XCTAssertNotEqual(fsSafe(id), id)
        touch("\(id).mp3")
        let fixed = WatchDownloads.reconcileFiles(dir: dir, index: [WatchTrack(id: id, title: "T")], unreadable: false)
        XCTAssertEqual(fixed.map(\.id), [id])
        XCTAssertTrue(exists("\(fsSafe(id)).mp3"))
        XCTAssertFalse(exists("\(id).mp3"))
    }

    func testRawLeftoverNextToSafeCopyIsRemoved() {
        let id = "a b"
        touch("\(id).mp3"); touch("\(fsSafe(id)).mp3")
        _ = WatchDownloads.reconcileFiles(dir: dir, index: [WatchTrack(id: id, title: "T")], unreadable: false)
        XCTAssertTrue(exists("\(fsSafe(id)).mp3"))
        XCTAssertFalse(exists("\(id).mp3"))
    }

    // readable index: unindexed files are orphans, entries without a file are dropped
    func testOrphansAndMissingFilesAreDropped() {
        touch("keep.mp3"); touch("orphan.mp3")
        let fixed = WatchDownloads.reconcileFiles(dir: dir, index: [WatchTrack(id: "keep", title: "K"), WatchTrack(id: "gone", title: "G")],
                                                  unreadable: false)
        XCTAssertEqual(fixed.map(\.id), ["keep"])
        XCTAssertFalse(exists("orphan.mp3"))
    }
}
