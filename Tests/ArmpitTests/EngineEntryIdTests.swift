import XCTest
@testable import Armpit

// Wrong-song-on-tap: AudioStreaming ids entries by url.absoluteString, so replaying the same URL
// let the replaced entry's finish callback hit the new one and advance the queue. Every URL the
// engine hands the player is tagged per call — these pin the properties that fix relies on.
final class EngineEntryIdTests: XCTestCase {
    func testReplayedURLGetsDistinctEntryIds() {
        let u = URL(string: "https://music.example/rest/stream?id=abc&u=x&t=y&s=z&f=json")!
        let a = AudioEngine.tagged(u, 1), b = AudioEngine.tagged(u, 2)
        XCTAssertNotEqual(a.absoluteString, b.absoluteString)
        XCTAssertEqual(AudioEngine.tagged(a, nil), u) // strip round-trips to the caller's url
        XCTAssertEqual(AudioEngine.tagged(a, 3), AudioEngine.tagged(b, 3)) // re-tag replaces, never stacks
    }

    func testTagIsInvisibleToTheNetworkRequest() {
        let u = URL(string: "https://music.example/rest/stream?id=abc&u=x")!
        let req = URLRequest(url: AudioEngine.tagged(u, 7))
        XCTAssertEqual(req.url?.query, u.query)
        XCTAssertEqual(req.url?.path, u.path)
    }

    func testTaggedFileURLStillReadsTheSameFile() throws {
        // a space and a non-ASCII char: cache/download names come from server-supplied ids
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("entry id ñ")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appendingPathComponent("song 1.flac")
        try Data([1, 2, 3, 4]).write(to: f)
        defer { try? FileManager.default.removeItem(at: dir) }

        let t = AudioEngine.tagged(f, 42)
        XCTAssertTrue(t.isFileURL)
        XCTAssertEqual(t.path, f.path)               // FileAudioSource: attributesOfItem(atPath:)
        XCTAssertEqual(t.pathExtension, "flac")      // codec is derived from the extension
        let s = try XCTUnwrap(InputStream(url: t))   // FileAudioSource: InputStream(url:)
        s.open(); defer { s.close() }
        var buf = [UInt8](repeating: 0, count: 8)
        XCTAssertEqual(s.read(&buf, maxLength: 8), 4)
    }
}
